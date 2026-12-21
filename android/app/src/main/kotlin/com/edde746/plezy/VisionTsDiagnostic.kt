package com.edde746.plezy

import android.content.Context
import org.json.JSONObject
import java.io.File
import java.io.RandomAccessFile
import java.io.IOException
import java.util.EnumSet
import com.hierynomus.msdtyp.AccessMask
import com.hierynomus.mssmb2.SMB2CreateDisposition
import com.hierynomus.mssmb2.SMB2ShareAccess
import kotlin.math.abs

/** Read-only, bounded sampling of MPEG-TS timestamps. Never rewrites recordings. */
internal object VisionTsDiagnostic {
    private const val PACKET = 188
    private const val WRAP = 8589934592L
    private const val HZ = 90000L
    private const val WINDOW = PACKET * 8192
    private const val CHUNK = PACKET * 320
    private const val WINDOWS = 40
    private fun u(b:ByteArray,i:Int) = b[i].toInt() and 255
    private fun seconds(t:Long) = String.format(java.util.Locale.US,"%.3f s",t.toDouble()/HZ)
    private fun delta(a:Long,b:Long):Long {
        val d=b-a
        return when { d>WRAP/2 -> d-WRAP; d< -WRAP/2 -> d+WRAP; else -> d }
    }
    private class Clock(val kind:String,val pid:Int) {
        var first=-1L; var last=-1L; var window=-1; var samples=0L
        var span=0L; var wraps=0; var jumps=0; var backwards=0; var between=0
        var maxJump=0L
        val events=mutableListOf<String>()
        fun add(t:Long,w:Int,offset:Long) {
            if(first<0)first=t
            if(last>=0){
                val raw=t-last
                val d=delta(last,t)
                val same=window==w
                if(same){
                    if(abs(raw)>WRAP/2 && abs(d)<10*HZ){
                        wraps++
                        if(events.size<8)events.add("Vuelta de contador @ "+offset+" bytes")
                    }
                    val threshold=if(kind=="PTS") 5*HZ else 2*HZ
                    if(abs(d)>threshold){
                        jumps++;maxJump=maxOf(maxJump,abs(d))
                        if(events.size<8)events.add("Salto "+seconds(d)+" @ "+offset+" bytes")
                    }
                    if(d< -HZ)backwards++
                }else if(d< -HZ || abs(raw)>WRAP/2){
                    between++
                    if(events.size<8)events.add("Cambio entre muestras "+seconds(d)+" @ "+offset+" bytes (no confirmado)")
                }
                span+=d
            }
            last=t;window=w;samples++
        }
        fun report():String {
            val raw=last-first
            val wrapped=if(raw<0)raw+WRAP else raw
            return "$kind PID $pid · $samples marcas\n"+
                "Inicio: "+seconds(first)+" · Final: "+seconds(last)+"\n"+
                "Diferencia directa: "+seconds(raw)+"\n"+
                "Diferencia módulo 33 bits: "+seconds(wrapped)+"\n"+
                "Suma de diferencias muestreadas: "+seconds(span)+" (orientativa)\n"+
                "Vueltas observadas: $wraps · Saltos: $jumps · Retrocesos >1 s: $backwards\n"+
                "Cambios entre ventanas: $between · Mayor salto: "+seconds(maxJump)+
                (if(events.isEmpty()) "" else "\n"+events.joinToString("\n"))
        }
    }
    fun analyze(c:Context,j:JSONObject):String {
        require(j.optString("state") !in listOf("recording","stopping","scheduled"))
        val remote=j.optString("storage")=="smb"
        if(remote){
            val name=j.optString("smbFile").ifEmpty{j.optString("smbPartial")}
            require(name.endsWith(".ts")||name.endsWith(".ts.part"))
            val targetJson=j.getJSONObject("smbTarget")
            val target=targetJson.keys().asSequence().associateWith{targetJson.getString(it)}
            return VisionSmbChannel.withRecordingShare(c,target){disk,dir->
                val path=VisionSmbChannel.recordingPath(dir,name)
                disk.openFile(path,EnumSet.of(AccessMask.GENERIC_READ),null,EnumSet.of(SMB2ShareAccess.FILE_SHARE_READ),SMB2CreateDisposition.FILE_OPEN,null).use{file->
                    val size=file.getFileInformation().standardInformation.endOfFile
                    scan(j,size){offset,buf,count->file.read(buf,offset,0,count)}
                }
            }
        }
        val name=j.optString("path").ifEmpty{j.optString("partial")}
        val f=File(name).canonicalFile
        require(f.parentFile==VisionRecordingStore.directory(c).canonicalFile && (f.name.endsWith(".ts")||f.name.endsWith(".ts.part")))
        return RandomAccessFile(f,"r").use{file->scan(j,file.length()){offset,buf,count->file.seek(offset);file.read(buf,0,count)}}
    }
    private fun scan(j:JSONObject,size:Long,read:(Long,ByteArray,Int)->Int):String {
        require(size>=PACKET*3)
        val buf=ByteArray(CHUNK)
        val pcr=linkedMapOf<Int,Clock>();val pts=linkedMapOf<Int,Clock>();val dts=linkedMapOf<Int,Clock>()
        val discontinuities=linkedMapOf<Int,Int>()
        var packets=0L;var bad=0L;var tei=0L;var examined=0L;var windows=0
        val aligned=size/PACKET*PACKET
        val windowSize=minOf(aligned,WINDOW.toLong())
        val count=minOf(WINDOWS.toLong(),maxOf(1L,aligned/windowSize)).toInt()
        fun clock(map:MutableMap<Int,Clock>,kind:String,pid:Int,t:Long,w:Int,offset:Long){
            val existing=map[pid]
            if(existing!=null)existing.add(t,w,offset)
            else if(map.size<64)Clock(kind,pid).also{map[pid]=it;it.add(t,w,offset)}
        }
        fun pesTime(i:Int):Long?{
            if((u(buf,i) and 1)!=1||(u(buf,i+2) and 1)!=1||(u(buf,i+4) and 1)!=1)return null
            return ((u(buf,i).toLong() and 14) shl 29) or (u(buf,i+1).toLong() shl 22) or
                ((u(buf,i+2).toLong() and 254) shl 14) or (u(buf,i+3).toLong() shl 7) or (u(buf,i+4).toLong() shr 1)
        }
        for(w in 0 until count){
            val start=if(count==1)0L else ((aligned-windowSize)*w/(count-1)/PACKET)*PACKET
            val end=minOf(aligned,start+windowSize)
            var offset=start
            windows++
            while(offset<end){
                val want=minOf(CHUNK.toLong(),end-offset).toInt()
                // SMB reads may return fewer bytes than requested.
                var n=read(offset,buf,want)
                if(n<=0)throw IOException("Lectura incompleta")
                n=n/PACKET*PACKET
                if(n==0)throw IOException("Paquete incompleto")
                examined+=n
                var i=0
                while(i<n){
                    val packetOffset=offset+i
                    val limit=i+PACKET
                    if(u(buf,i)!=0x47){bad++;i+=PACKET;continue}
                    packets++
                    val pid=((u(buf,i+1) and 31) shl 8) or u(buf,i+2)
                    if((u(buf,i+1) and 128)!=0){tei++;i+=PACKET;continue}
                    val afc=(u(buf,i+3) shr 4) and 3
                    var payload=i+4
                    if(afc==2||afc==3){
                        val len=u(buf,i+4)
                        payload=i+5+len
                        if(payload>limit){bad++;i+=PACKET;continue}
                        if(len>=1){
                            val flags=u(buf,i+5)
                            if((flags and 128)!=0)discontinuities[pid]=(discontinuities[pid]?:0)+1
                            if(len>=7&&(flags and 16)!=0){
                                val k=i+6
                                val t=(u(buf,k).toLong() shl 25) or (u(buf,k+1).toLong() shl 17) or
                                    (u(buf,k+2).toLong() shl 9) or (u(buf,k+3).toLong() shl 1) or (u(buf,k+4).toLong() shr 7)
                                clock(pcr,"PCR",pid,t,w,packetOffset)
                            }
                        }
                    }
                    if((afc==1||afc==3)&&(u(buf,i+1) and 64)!=0&&(u(buf,i+3) and 192)==0&&payload+14<=limit){
                        if(u(buf,payload)==0&&u(buf,payload+1)==0&&u(buf,payload+2)==1&&(u(buf,payload+6) and 192)==128){
                            val flags=(u(buf,payload+7) shr 6) and 3
                            val header=u(buf,payload+8)
                            if((flags==2||flags==3)&&header>=5)pesTime(payload+9)?.let{clock(pts,"PTS",pid,it,w,packetOffset)}
                            if(flags==3&&header>=10&&payload+19<=limit)pesTime(payload+14)?.let{clock(dts,"DTS",pid,it,w,packetOffset)}
                        }
                    }
                    i+=PACKET
                }
                offset+=n
            }
        }
        val captureStart=j.optLong("captureStart",0);val captureEnd=j.optLong("captureEnd",0)
        val elapsed=if(captureStart>0&&captureEnd>captureStart)seconds((captureEnd-captureStart)*90) else "Desconocido"
        return buildString{
            append("DIAGNÓSTICO MPEG-TS (solo lectura)\n")
            append("Archivo: $size bytes · Tiempo de captura: $elapsed\n")
            append("Muestreo: $windows ventanas, $examined bytes de $size · Paquetes válidos: $packets\n")
            append("Paquetes sin sincronía / inválidos: $bad · Error de transporte: $tei\n")
            append("Indicadores de discontinuidad: "+discontinuities.entries.sortedByDescending{it.value}.take(12).joinToString{ "PID "+it.key+": "+it.value }+"\n")
            append("Los saltos entre ventanas no prueban una discontinuidad. La suma temporal es orientativa; el muestreo no mide la duración reproducible exacta.\n")
            for(map in listOf(pcr,pts,dts)){
                for(item in map.values.sortedByDescending{it.samples}.take(8)){append("\n");append(item.report());append("\n")}
            }
            if(pcr.isEmpty()&&pts.isEmpty())append("\nNo se detectaron relojes válidos en las muestras.\n")
        }
    }
}
