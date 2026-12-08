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

/** Experimental copy-only repair for single-program, packet-aligned, clear MPEG-TS. */
internal object VisionTsRepair {
    private const val P=188
    private const val WRAP=8589934592L
    private const val HZ=90000L
    private const val CHUNK=P*320
    private fun u(b:ByteArray,i:Int)=b[i].toInt() and 255
    private fun norm(x:Long)=((x%WRAP)+WRAP)%WRAP
    private fun delta(a:Long,b:Long):Long{
        val d=b-a
        return when{d>WRAP/2->d-WRAP;d< -WRAP/2->d+WRAP;else->d}
    }
    private fun pcr(b:ByteArray,i:Int)= (u(b,i).toLong() shl 25) or (u(b,i+1).toLong() shl 17) or (u(b,i+2).toLong() shl 9) or (u(b,i+3).toLong() shl 1) or (u(b,i+4).toLong() shr 7)
    private fun setPcr(b:ByteArray,i:Int,t:Long){
        b[i]=(t shr 25).toByte();b[i+1]=(t shr 17).toByte();b[i+2]=(t shr 9).toByte();b[i+3]=(t shr 1).toByte()
        b[i+4]=(((t and 1) shl 7).toInt() or (u(b,i+4) and 127)).toByte()
    }
    private fun pes(b:ByteArray,i:Int):Long{
        require((u(b,i) and 1)==1&&(u(b,i+2) and 1)==1&&(u(b,i+4) and 1)==1){"PTS/DTS inválido"}
        return ((u(b,i).toLong() and 14) shl 29) or (u(b,i+1).toLong() shl 22) or ((u(b,i+2).toLong() and 254) shl 14) or (u(b,i+3).toLong() shl 7) or (u(b,i+4).toLong() shr 1)
    }
    private fun setPes(b:ByteArray,i:Int,t:Long){
        b[i]=((u(b,i) and 241) or ((t shr 29).toInt() and 14)).toByte()
        b[i+1]=(t shr 22).toByte();b[i+2]=(((t shr 14).toInt() and 254) or 1).toByte()
        b[i+3]=(t shr 7).toByte();b[i+4]=(((t shl 1).toInt() and 254) or 1).toByte()
    }
    private data class Epoch(val pos:Long,val raw:Long,val corrected:Long,val shift:Long)
    private data class Plan(val pid:Int,val epochs:List<Epoch>,val span:Long)
    private fun walk(size:Long,read:(Long,ByteArray,Int)->Int,visit:(Long,ByteArray,Int)->Unit,write:((Long,ByteArray,Int)->Unit)?=null){
        require(size>=P*3&&size%P==0L){"TS no alineado a 188 bytes"}
        val b=ByteArray(CHUNK)
        var off=0L
        while(off<size){
            val want=minOf(CHUNK.toLong(),size-off).toInt()
            val n=read(off,b,want)
            if(n<=0||n%P!=0)throw IOException("Lectura TS incompleta")
            var i=0
            while(i<n){
                require(u(b,i)==0x47){"Sincronía TS inválida"}
                require((u(b,i+1) and 128)==0){"Error de transporte"}
                visit(off+i,b,i)
                i+=P
            }
            write?.invoke(off,b,n)
            off+=n
        }
    }
    private fun adaptation(b:ByteArray,i:Int):Int{
        val afc=(u(b,i+3) shr 4) and 3
        require(afc!=0){"Paquete TS inválido"}
        if(afc==1)return 0
        val len=u(b,i+4)
        require(len<=183){"Campo de adaptación inválido"}
        return len
    }
    private fun pid(b:ByteArray,i:Int)=((u(b,i+1) and 31) shl 8) or u(b,i+2)
    private fun plan(size:Long,read:(Long,ByteArray,Int)->Int):Plan{
        var clockPid=-1
        var last=-1L;var corrected=0L;var first=-1L;var step=HZ/25
        val epochs=mutableListOf<Epoch>()
        walk(size,read,{pos,b,i->
            val len=adaptation(b,i)
            if(len>=7&&(u(b,i+5) and 16)!=0){
                val p=pid(b,i)
                require(clockPid<0||clockPid==p){"Varios relojes PCR: reparación no compatible"}
                clockPid=p
                val raw=pcr(b,i+6)
                if(last<0){
                    first=raw;corrected=raw
                    epochs.add(Epoch(pos,raw,corrected,0))
                }else{
                    val d=delta(last,raw)
                    if(d< -HZ||d>5*HZ){
                        corrected+=step.coerceIn(1L,HZ)
                        epochs.add(Epoch(pos,raw,corrected,norm(corrected-raw)))
                        require(epochs.size<=10000){"Demasiadas discontinuidades"}
                    }else{
                        corrected+=d
                        if(d>0&&d<=HZ)step=d
                    }
                }
                last=raw
            }
        })
        require(clockPid>=0&&last>=0){"No se encontró PCR"}
        return Plan(clockPid,epochs,corrected-first)
    }
    private fun rewrite(size:Long,read:(Long,ByteArray,Int)->Int,write:(Long,ByteArray,Int)->Unit):String{
        val plan=plan(size,read)
        require(plan.epochs.size>1){"No se detectaron saltos PCR superiores al umbral"}
        var index=0
        var pcrCount=0L;var ptsCount=0L;var dtsCount=0L
        fun shiftFor(t:Long,pos:Long):Long{
            // At a splice PES can precede its first new PCR. Select the nearer
            // clock domain close to the observed boundary, preserving A/V lead.
            val current=plan.epochs[index]
            val next=plan.epochs.getOrNull(index+1)
            if(next!=null&&next.pos-pos in 0L..(P*8192L)){
                val previousRaw=norm(next.corrected-current.shift)
                if(abs(delta(next.raw,t))+HZ<abs(delta(previousRaw,t)))return next.shift
            }
            val prev=plan.epochs.getOrNull(index-1)
            if(prev!=null&&pos-current.pos in 0L..(P*8192L)){
                val previousRaw=norm(current.corrected-prev.shift)
                if(abs(delta(previousRaw,t))+HZ<abs(delta(current.raw,t)))return prev.shift
            }
            return current.shift
        }
        walk(size,read,{pos,b,i->
            while(index+1<plan.epochs.size&&pos>=plan.epochs[index+1].pos)index++
            val len=adaptation(b,i)
            val afc=(u(b,i+3) shr 4) and 3
            if(len>=1){
                val flags=u(b,i+5)
                var k=i+6
                if((flags and 16)!=0){
                    require(len>=7&&pid(b,i)==plan.pid)
                    setPcr(b,k,norm(pcr(b,k)+plan.epochs[index].shift));pcrCount++;k+=6
                }
                if((flags and 8)!=0){
                    require(k+6<=i+5+len)
                    setPcr(b,k,norm(pcr(b,k)+plan.epochs[index].shift))
                }
            }
            val q=if(afc==1)i+4 else i+5+len
            if((afc==1||afc==3)&&(u(b,i+1) and 64)!=0&&q+3<=i+P&&u(b,q)==0&&u(b,q+1)==0&&u(b,q+2)==1){
                require((u(b,i+3) and 192)==0){"PES cifrado no compatible"}
                require(q+9<=i+P){"Cabecera PES dividida no compatible"}
                if((u(b,q+6) and 192)==128){
                    val f=(u(b,q+7) shr 6) and 3
                    if(f==2||f==3){
                        require(q+14<=i+P&&u(b,q+8)>=5){"PTS dividido no compatible"}
                        val t=pes(b,q+9);val shift=shiftFor(t,pos)
                        setPes(b,q+9,norm(t+shift));ptsCount++
                        if(f==3){
                            require(q+19<=i+P&&u(b,q+8)>=10){"DTS dividido no compatible"}
                            setPes(b,q+14,norm(pes(b,q+14)+shift));dtsCount++
                        }
                    }
                }
            }
        },write)
        return "Saltos corregidos: "+(plan.epochs.size-1)+"\nPCR: $pcrCount · PTS: $ptsCount · DTS: $dtsCount\nDuración PCR estimada: "+(plan.span/HZ)+" s\nBytes conservados: $size"
    }
    fun repair(c:Context,j:JSONObject):String{
        require(j.optString("state") !in listOf("recording","stopping","scheduled"))
        if(j.optString("storage")=="smb"){
            val name=j.optString("smbFile")
            require(name.endsWith(".ts"))
            val targetJson=j.getJSONObject("smbTarget")
            val target=targetJson.keys().asSequence().associateWith{targetJson.getString(it)}
            val output=name.removeSuffix(".ts")+"-reparado.ts"
            return VisionSmbChannel.withRecordingShare(c,target){disk,dir->
                val source=VisionSmbChannel.recordingPath(dir,name)
                val dest=VisionSmbChannel.recordingPath(dir,output)
                val temp=VisionSmbChannel.recordingPath(dir,"repair-"+java.util.UUID.randomUUID()+".ts.part")
                require(!disk.fileExists(dest)){"Ya existe una copia reparada"}
                var created=false
                try{
                    val report=disk.openFile(source,EnumSet.of(AccessMask.GENERIC_READ),null,EnumSet.of(SMB2ShareAccess.FILE_SHARE_READ),SMB2CreateDisposition.FILE_OPEN,null).use{input->
                        val size=input.getFileInformation().standardInformation.endOfFile
                        require(disk.shareInformation.freeSpace>size){"Espacio insuficiente"}
                        disk.openFile(temp,EnumSet.of(AccessMask.GENERIC_WRITE),null,SMB2ShareAccess.ALL,SMB2CreateDisposition.FILE_CREATE,null).use{out->
                            created=true
                            rewrite(size,{off,b,n->input.read(b,off,0,n)},{off,b,n->
                                if(out.write(b,off,0,n)!=n.toLong())throw IOException("Escritura SMB incompleta")
                            })
                        }
                    }
                    disk.openFile(temp,EnumSet.of(AccessMask.DELETE),null,SMB2ShareAccess.ALL,SMB2CreateDisposition.FILE_OPEN,null).use{it.rename(dest,false)}
                    report+"\nCopia: $output"
                }finally{if(created&&disk.fileExists(temp))disk.rm(temp)}
            }
        }
        val source=File(j.optString("path")).canonicalFile
        require(source.parentFile==VisionRecordingStore.directory(c).canonicalFile&&source.name.endsWith(".ts"))
        val dest=File(source.parentFile,source.name.removeSuffix(".ts")+"-reparado.ts")
        require(!dest.exists()){"Ya existe una copia reparada"}
        require(source.usableSpace>source.length()){"Espacio insuficiente"}
        val temp=File.createTempFile("repair-",".tmp",source.parentFile)
        try{
            val report=RandomAccessFile(source,"r").use{input->RandomAccessFile(temp,"rw").use{out->
                rewrite(input.length(),{off,b,n->input.seek(off);input.read(b,0,n)},{off,b,n->out.seek(off);out.write(b,0,n)})
            }}
            require(!dest.exists()&&temp.renameTo(dest)){"No se pudo publicar la copia"}
            return report+"\nCopia: "+dest.name
        }finally{temp.delete()}
    }
}
