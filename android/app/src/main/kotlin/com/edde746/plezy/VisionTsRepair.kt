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
    private const val CHUNK=P*11155 // 2 MiB, packet aligned
    private const val LOOK=P*8192
    private val busy=java.util.concurrent.atomic.AtomicBoolean(false)
    private val cancelled=java.util.concurrent.atomic.AtomicBoolean(false)
    @Volatile private var status:Map<String,Any> = mapOf("phase" to "idle")
    fun progress():Map<String,Any> = status
    @Volatile private var automaticKey:String?=null
    fun isBusy()=busy.get()
    fun cancel(){if(busy.get()&&automaticKey==null)cancelled.set(true)}
    fun cancelAutomatic(key:String){if(automaticKey==key)cancelled.set(true)}
    private var yieldForCapture:(()->Boolean)?=null
    private var onProgress:((Long,Long)->Unit)?=null
    private fun yieldToCapture(){
        while(yieldForCapture?.invoke()==true){
            checkCancelled()
            Thread.sleep(500)
        }
    }
    // Read-only detector on successfully written aligned packets.
    class Detector {
        private var pid=-1
        private var last=-1L
        var jumps=0
            private set
        fun observe(b:ByteArray,count:Int){
            var i=0
            while(i+P<=count){
                if(u(b,i)==0x47&&(u(b,i+1) and 128)==0){
                    val afc=(u(b,i+3) shr 4) and 3
                    if((afc==2||afc==3)&&u(b,i+4) in 7..183&&(u(b,i+5) and 16)!=0){
                        val p=pid(b,i)
                        if(pid<0)pid=p
                        if(p==pid){
                            val t=pcr(b,i+6)
                            if(last>=0){
                                val d=delta(last,t)
                                if(d< -HZ||d>5*HZ)jumps++
                            }
                            last=t
                        }
                    }
                }
                i+=P
            }
        }
    }
    private fun checkCancelled(){if(cancelled.get())throw IOException("Cancelado")}
    private fun progress(bytes:Long,size:Long,start:Long){
        val elapsed=(android.os.SystemClock.elapsedRealtime()-start).coerceAtLeast(1)
        status=mapOf("phase" to "copy","bytes" to bytes,"total" to size,"mbps" to bytes.toDouble()*1000/elapsed/1000000)
        onProgress?.invoke(bytes,size)
    }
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
    private fun adaptation(b:ByteArray,i:Int):Int{
        val afc=(u(b,i+3) shr 4) and 3
        require(afc!=0){"Paquete TS inválido"}
        if(afc==1)return 0
        val len=u(b,i+4)
        require(len<=183){"Campo de adaptación inválido"}
        return len
    }
    private fun pid(b:ByteArray,i:Int)=((u(b,i+1) and 31) shl 8) or u(b,i+2)
    private fun rewrite(size:Long,read:(Long,ByteArray,Int)->Int,write:(Long,ByteArray,Int)->Unit):String{
        require(size>=P*3&&size%P==0L){"TS no alineado a 188 bytes"}
        val start=android.os.SystemClock.elapsedRealtime()
        val epochs=java.util.ArrayDeque<Epoch>()
        var clockPid=-1
        var last=-1L;var corrected=0L;var first=-1L;var step=HZ/25
        var active=Epoch(0,0,0,0)
        var previous:Epoch?=null
        var jumps=0
        var pcrCount=0L;var ptsCount=0L;var dtsCount=0L
        fun shiftFor(t:Long,pos:Long):Long{
            val next=epochs.peekFirst()
            if(next!=null&&next.pos-pos in 0L..LOOK.toLong()){
                val previousRaw=norm(next.corrected-active.shift)
                if(abs(delta(next.raw,t))+HZ<abs(delta(previousRaw,t)))return next.shift
            }
            val prev=previous
            if(prev!=null&&pos-active.pos in 0L..LOOK.toLong()){
                val previousRaw=norm(active.corrected-prev.shift)
                if(abs(delta(previousRaw,t))+HZ<abs(delta(active.raw,t)))return prev.shift
            }
            return active.shift
        }
        fun rewritePacket(pos:Long,b:ByteArray,i:Int){
            while(epochs.isNotEmpty()&&epochs.peekFirst().pos<=pos){
                previous=active
                active=epochs.removeFirst()
            }
            val len=adaptation(b,i)
            val afc=(u(b,i+3) shr 4) and 3
            if(len>=1){
                val flags=u(b,i+5)
                var k=i+6
                if((flags and 16)!=0){
                    require(len>=7&&pid(b,i)==clockPid)
                    setPcr(b,k,norm(pcr(b,k)+active.shift));pcrCount++;k+=6
                }
                if((flags and 8)!=0){
                    require(k+6<=i+5+len)
                    setPcr(b,k,norm(pcr(b,k)+active.shift))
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
        }
        // Keep a rolling look-ahead so timestamps immediately preceding a new
        // PCR can be assigned to the new epoch, including across chunk boundaries.
        val buffer=ByteArray(CHUNK+LOOK)
        var readOffset=0L
        var written=0L
        var held=0
        progress(0,size,start)
        while(readOffset<size){
            checkCancelled()
            yieldToCapture()
            val want=minOf(CHUNK.toLong(),size-readOffset).toInt()
            // The existing SMB adapter takes a destination buffer offset of zero.
            val incoming=ByteArray(want)
            var filled=0
            while(filled<want){
                checkCancelled()
                val remaining=want-filled
                val chunk=if(filled==0)incoming else ByteArray(remaining)
                val n=read(readOffset+filled,chunk,remaining)
                if(n<=0||n>remaining)throw IOException("Lectura TS incompleta")
                if(filled!=0)System.arraycopy(chunk,0,incoming,filled,n)
                filled+=n
            }
            System.arraycopy(incoming,0,buffer,held,want)
            val length=held+want
            var i=held
            while(i<length){
                require(u(buffer,i)==0x47){"Sincronía TS inválida"}
                require((u(buffer,i+1) and 128)==0){"Error de transporte"}
                val len=adaptation(buffer,i)
                if(len>=7&&(u(buffer,i+5) and 16)!=0){
                    val p=pid(buffer,i)
                    require(clockPid<0||clockPid==p){"Varios relojes PCR: reparación no compatible"}
                    clockPid=p
                    val raw=pcr(buffer,i+6)
                    if(last<0){
                        first=raw;corrected=raw
                        epochs.add(Epoch(written+i,raw,corrected,0))
                    }else{
                        val d=delta(last,raw)
                        if(d< -HZ||d>5*HZ){
                            corrected+=step.coerceIn(1L,HZ)
                            epochs.add(Epoch(written+i,raw,corrected,norm(corrected-raw)))
                            jumps++
                            require(jumps<=10000){"Demasiadas discontinuidades"}
                        }else{
                            corrected+=d
                            if(d>0&&d<=HZ)step=d
                        }
                    }
                    last=raw
                }
                i+=P
            }
            readOffset+=want
            val flush=if(readOffset==size)length else (length-LOOK).coerceAtLeast(0)
            i=0
            while(i<flush){rewritePacket(written+i,buffer,i);i+=P}
            checkCancelled()
            yieldToCapture()
            if(flush>0)write(written,buffer,flush)
            written+=flush
            held=length-flush
            if(held>0)System.arraycopy(buffer,flush,buffer,0,held)
            progress(written,size,start)
        }
        require(clockPid>=0){"No se encontró PCR"}
        require(jumps>0){"No se detectaron saltos PCR superiores al umbral"}
        checkCancelled()
        return "Saltos corregidos: $jumps\nPCR: $pcrCount · PTS: $ptsCount · DTS: $dtsCount\nDuración PCR estimada: "+((corrected-first)/HZ)+" s\nBytes conservados: $size"
    }
    fun repair(c:Context,j:JSONObject,key:String?=null,shouldYield:(()->Boolean)?=null,progressCallback:((Long,Long)->Unit)?=null):String{
        require(busy.compareAndSet(false,true)){"Ya hay una reparación en curso"}
        cancelled.set(false)
        automaticKey=key
        yieldForCapture=shouldYield
        onProgress=progressCallback
        status=mapOf("phase" to "opening")
        try{return repairCopy(c,j)}finally{
            onProgress=null;yieldForCapture=null;automaticKey=null
            status=mapOf("phase" to "idle");busy.set(false)
        }
    }
    private fun repairCopy(c:Context,j:JSONObject):String{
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
                    checkCancelled()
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
            checkCancelled()
            require(!dest.exists()&&temp.renameTo(dest)){"No se pudo publicar la copia"}
            return report+"\nCopia: "+dest.name
        }finally{temp.delete()}
    }
}
