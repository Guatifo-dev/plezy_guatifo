package com.edde746.plezy

import android.content.Context
import android.os.Handler
import android.os.Looper
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.Base64
import android.util.Log
import com.hierynomus.smbj.SMBClient
import com.hierynomus.smbj.SmbConfig
import com.hierynomus.smbj.auth.AuthenticationContext
import com.hierynomus.smbj.auth.NtlmAuthenticator
import com.hierynomus.smbj.share.DiskShare
import com.hierynomus.smbj.session.Session
import com.rapid7.client.dcerpc.mssrvs.ServerService
import com.rapid7.client.dcerpc.transport.SMBTransportFactories
import com.hierynomus.msdtyp.AccessMask
import com.hierynomus.mssmb2.SMB2CreateDisposition
import com.hierynomus.mssmb2.SMB2ShareAccess
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.security.KeyStore
import java.util.EnumSet
import java.util.UUID
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec
import java.io.ByteArrayOutputStream
import org.json.JSONObject
import java.util.concurrent.ConcurrentHashMap

object VisionSmbChannel {
  private val worker = Executors.newSingleThreadExecutor()
  private val videoWorker = Executors.newSingleThreadExecutor()
  private val readers = ConcurrentHashMap<String, RemoteReader>()
  private val tsWorker=Executors.newSingleThreadExecutor()
  private var timeshift:TsSession?=null
  private class TsSession(val id:String,val client:SMBClient,val connection:com.hierynomus.smbj.connection.Connection,val disk:DiskShare,val dir:String){
    fun release(){try{disk.close()}finally{try{connection.close()}finally{client.close()}}}
  }
  private fun cleanupTs(disk:DiskShare,dir:String){
    if(!disk.folderExists(dir))return
    for(entry in disk.list(dir)){
      val name=entry.fileName
      if(name.matches(Regex("segment_[0-9]+\\.ts")))disk.rm(join(dir,name))
    }
    // Never recursively delete unknown files or other devices' folders.
    disk.rmdir(dir,false)
  }
  private fun closeTs(){
    val t=timeshift?:return;timeshift=null
    try{
      cleanupTs(t.disk,t.dir)
      val parent=t.dir.substringBeforeLast('\\')
      try{t.disk.rmdir(parent,false)}catch(e:Exception){Log.w(TAG,"Timeshift parent retained: "+e.javaClass.simpleName)}
    }finally{t.release()}
  }
  private fun openTs(context:Context):String{
    closeTs()
    val p=context.getSharedPreferences("vision_smb",Context.MODE_PRIVATE)
    val host=p.getString("host","").orEmpty()
    val share=p.getString("timeshiftShare",p.getString("share","")).orEmpty()
    require(host.isNotBlank()&&share.isNotBlank()&&share.none{it in "/\\"})
    val root=path(p.getString("timeshift","Timeshift").orEmpty())
    val device=p.getString("tsDevice",null)?:UUID.randomUUID().toString().also{p.edit().putString("tsDevice",it).commit()}
    val own=join(root,"vision_ts_"+device)
    val password=decrypt(p.getString("password","").orEmpty()).toCharArray()
    val config=SmbConfig.builder().withAuthenticators(NtlmAuthenticator.Factory()).withTimeout(15,TimeUnit.SECONDS).withSoTimeout(0,TimeUnit.SECONDS).withSigningRequired(true).build()
    val client=SMBClient(config)
    var connection:com.hierynomus.smbj.connection.Connection?=null
    var disk:DiskShare?=null
    try{
      val conn=client.connect(host);connection=conn
      val session=conn.authenticate(AuthenticationContext(p.getString("user","").orEmpty(),password,p.getString("domain","").orEmpty()))
      val shared=session.connectShare(share) as DiskShare;disk=shared
      ensureDirectory(shared,own)
      // Previous crashed sessions belonging only to this installation.
      for(entry in shared.list(own)){
        val name=entry.fileName
        if(name.matches(Regex("session_[a-f0-9-]{36}"))){
          try{cleanupTs(shared,join(own,name))}catch(e:Exception){Log.w(TAG,"Stale timeshift cleanup: "+e.javaClass.simpleName)}
        }
      }
      check(shared.shareInformation.freeSpace>532L*1024*1024){"Insufficient space"}
      val id=UUID.randomUUID().toString()
      val dir=join(own,"session_"+id);shared.mkdir(dir)
      timeshift=TsSession(id,client,conn,shared,dir)
      return id
    }catch(e:Throwable){
      try{disk?.close()}catch(_:Exception){}
      try{connection?.close()}catch(_:Exception){}
      try{client.close()}catch(_:Exception){}
      throw e
    }finally{password.fill('\u0000')}
  }
  private val main = Handler(Looper.getMainLooper())
  private const val alias = "vision_smb_password_v1"
  private const val maxBytes = 10 * 1024 * 1024
  private const val TAG = "VisionSMB"
  // All operations run on the same single-thread executor.
  private var stage = "idle"
  private fun trace(value: String) {
    stage = value
    Log.i(TAG, value)
  }
  // Do not log arguments, credentials, URLs, or arbitrary exception messages.
  // Preserve safe stack frames and cause types; report known protocol statuses.
  private fun diagnostic(e: Throwable): String {
    val seen = mutableSetOf<Throwable>()
    val causes = mutableListOf<String>()
    var current: Throwable? = e
    while (current != null && seen.add(current) && causes.size < 8) {
      val type = current.javaClass.name
      val status = if (current is com.hierynomus.mssmb2.SMBApiException) {
        " NTSTATUS=0x" + java.lang.Long.toHexString(current.statusCode)
      } else ""
      // Only allow known provider/algorithm names, numeric protocol status,
      // and fixed diagnostic phrases from the message, never arbitrary values.
      val msg = current.message.orEmpty()
      val hints = listOf("MD4", "MD5", "HmacMD5", "HMAC-MD5", "AES", "BouncyCastle", "BC", "NoSuchAlgorithm", "NoSuchProvider", "Unsupported", "Access denied", "Connection refused", "Connection reset", "timed out", "STATUS_LOGON_FAILURE", "STATUS_ACCESS_DENIED", "STATUS_BAD_NETWORK_NAME", "STATUS_NOT_SUPPORTED", "KeyStore", "InvalidKey", "InvalidAlgorithmParameter", "SRVSVC", "IPC$", "Signature", "signing").filter { msg.contains(it,ignoreCase=true) }
      val detail = type + status + if (hints.isEmpty()) "" else " hints=" + hints.joinToString(",")
      causes.add(detail)
      Log.e(TAG, "Cause: " + detail)
      for (frame in current.stackTrace.take(24)) Log.e(TAG, "  at " + frame.toString())
      current = current.cause
    }
    return stage + ": " + causes.joinToString(" <- ").take(500)
  }

  private fun secretKey(): SecretKey {
    val store = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
    (store.getKey(alias, null) as? SecretKey)?.let { return it }
    return KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore").apply {
      init(KeyGenParameterSpec.Builder(alias, KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
        .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
        .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE).build())
    }.generateKey()
  }
  private fun encrypt(text: String): String {
    val cipher = Cipher.getInstance("AES/GCM/NoPadding")
    cipher.init(Cipher.ENCRYPT_MODE, secretKey())
    return Base64.encodeToString(cipher.iv + cipher.doFinal(text.toByteArray(Charsets.UTF_8)), Base64.NO_WRAP)
  }
  private fun decrypt(text: String): String {
    if (text.isEmpty()) return ""
    val bytes = Base64.decode(text, Base64.NO_WRAP)
    val cipher = Cipher.getInstance("AES/GCM/NoPadding")
    cipher.init(Cipher.DECRYPT_MODE, secretKey(), GCMParameterSpec(128, bytes.copyOfRange(0,12)))
    return String(cipher.doFinal(bytes.copyOfRange(12,bytes.size)), Charsets.UTF_8)
  }
  private fun path(value: String): String {
    val parts = value.replace('/', '\\').split('\\').filter { it.isNotBlank() }
    require(parts.none { it == "." || it == ".." || it.any { c -> c in ":*?\"<>|" || c.code < 32 } })
    return parts.joinToString("\\")
  }
  private fun <T> withSession(context: Context, expected: Map<String,String>? = null, action: (Session) -> T): T {
    val prefs = context.getSharedPreferences("vision_smb", Context.MODE_PRIVATE)
    val host = prefs.getString("host","").orEmpty()
    require(host.isNotBlank())
    val user = prefs.getString("user","").orEmpty()
    val domain = prefs.getString("domain","").orEmpty()
    if(expected!=null)require(host==expected["host"]&&user==expected["user"]&&domain==expected["domain"]){"Ha cambiado el servidor o usuario SMB"}
    trace("Decrypt stored credential")
    val password = decrypt(prefs.getString("password","").orEmpty()).toCharArray()
    trace("Build SMB2/SMB3 configuration")
    val config = SmbConfig.builder().withAuthenticators(NtlmAuthenticator.Factory()).withTimeout(15,TimeUnit.SECONDS).withSoTimeout(15,TimeUnit.SECONDS).withSigningRequired(true).build()
    try {
      trace("Initialize SMB client")
      SMBClient(config).use { client ->
        trace("TCP 445 and SMB negotiation")
        client.connect(host).use { connection ->
          trace("SMB negotiation OK; authenticate NTLM")
          val session = connection.authenticate(AuthenticationContext(user,password,domain))
          trace("SMB authentication OK")
          return action(session)
        }
      }
    } finally { password.fill('\u0000') }
  }
  internal fun recordingTarget(context: Context): Map<String,String> {
    val p=context.getSharedPreferences("vision_smb",Context.MODE_PRIVATE)
    val host=p.getString("host","").orEmpty()
    val share=p.getString("recShare",p.getString("share","")).orEmpty()
    require(host.isNotBlank()&&share.isNotBlank()&&share.none{it in "/\\"}){"Configura la carpeta de grabaciones SMB"}
    return mapOf("host" to host,"share" to share,"dir" to path(p.getString("rec","REC").orEmpty()),
      "user" to p.getString("user","").orEmpty(),"domain" to p.getString("domain","").orEmpty())
  }
  internal fun <T> withRecordingShare(context:Context,target:Map<String,String>,action:(DiskShare,String)->T):T {
    val share=target["share"].orEmpty()
    require(share.isNotBlank()&&share.none{it in "/\\"})
    return withSession(context,target){session->
      (session.connectShare(share) as DiskShare).use{disk->action(disk,path(target["dir"].orEmpty()))}
    }
  }
  internal fun recordingPath(dir:String,name:String):String{
    require(name.matches(Regex("[A-Za-z0-9 _-]{1,200}\\.ts(?:\\.part)?")))
    return join(dir,name)
  }
  internal fun prepareRecordingFolder(disk:DiskShare,dir:String){ensureDirectory(disk,dir)}
  private fun sidecar(dir:String,name:String):String{
    recordingPath(dir,name)
    require(name.endsWith(".ts"))
    return join(dir,name+".vision.json")
  }
  internal fun publishRecording(disk:DiskShare,dir:String,name:String,job:JSONObject){
    val metadata=JSONObject().put("version",1).put("smbFile",name)
    for(k in listOf("title","name","poster","logo","displayLogo","coloredTitle","subtitle","description","year","sourceLabel","start","stop","programmeStart","programmeStop","captureStart","captureEnd","reason","bytes","state")){
      if(job.has(k))metadata.put(k,job.get(k))
    }
    val target=sidecar(dir,name)
    val temp=join(dir,".vision-rec-"+UUID.randomUUID()+".tmp")
    try{
      write(disk,temp,metadata.toString().toByteArray(Charsets.UTF_8))
      disk.openFile(temp,EnumSet.of(AccessMask.DELETE),null,SMB2ShareAccess.ALL,SMB2CreateDisposition.FILE_OPEN,null).use{it.rename(target,false)}
    }finally{if(disk.fileExists(temp))disk.rm(temp)}
  }
  private fun targetFrom(context:Context,raw:String?):Map<String,String>{
    if(raw==null)return recordingTarget(context)
    val j=JSONObject(raw)
    return listOf("host","share","dir","user","domain").associateWith{j.getString(it)}
  }
  private fun catalog(context:Context):String{
    val target=recordingTarget(context)
    return withRecordingShare(context,target){disk,dir->
      val result=JSONObject()
      if(dir.isNotEmpty()&&!disk.folderExists(dir))return@withRecordingShare result.toString()
      for(item in disk.list(dir)){
        val side=item.fileName
        if(!side.endsWith(".ts.vision.json")||item.endOfFile>1024*1024)continue
        val name=side.removeSuffix(".vision.json")
        try{
          val file=recordingPath(dir,name)
          if(!disk.fileExists(file))continue
          val meta=JSONObject(String(read(disk,sidecar(dir,name)),Charsets.UTF_8))
          if(meta.optInt("version")!=1||meta.optString("smbFile")!=name)continue
          // Construct a strict allowlist; do not import scheduler state.
          val row=JSONObject()
          for(k in listOf("title","name","poster","logo","displayLogo","coloredTitle","subtitle","description","year","sourceLabel","start","stop","programmeStart","programmeStop","captureStart","captureEnd","reason")){
            if(meta.has(k))row.put(k,meta.get(k))
          }
          row.put("title",meta.optString("title",name)).put("name",meta.optString("name","SMB"))
            .put("start",meta.optLong("start",0)).put("stop",meta.optLong("stop",0))
            .put("url","").put("state",if(meta.optString("state") in listOf("stopped","interrupted","failed"))meta.optString("state") else "completed")
            .put("storage","smb").put("smbFile",name).put("smbTarget",JSONObject(target))
            .put("bytes",disk.getFileInformation(file).standardInformation.endOfFile)
          result.put("smb:"+name,row)
        }catch(e:Exception){Log.w(TAG,"Skipping invalid recording metadata: "+e.javaClass.simpleName)}
      }
      result.toString()
    }
  }
  internal fun deleteRecording(context:Context,target:Map<String,String>,name:String){
    require(name.endsWith(".ts") || name.endsWith(".ts.part"))
    withRecordingShare(context,target){disk,dir->
      val video=recordingPath(dir,name)
      if(disk.fileExists(video))disk.rm(video)
      if(name.endsWith(".ts")){
        val metadata=sidecar(dir,name)
        if(disk.fileExists(metadata))disk.rm(metadata)
      }
    }
  }
  private fun storageRefs(context:Context,target:Map<String,String>,name:String):List<Pair<String,JSONObject>> =
    VisionRecordingStore.entries(VisionRecordingStore.read(context)).filter { (_,j)->
      val t=j.optJSONObject("smbTarget")
      t!=null && listOf("host","share","dir").all{t.optString(it)==target[it]} &&
        (j.optString("smbFile")==name||j.optString("smbPartial")==name)
    }
  private fun recordingStorage(context:Context):String{
    val target=recordingTarget(context)
    return withRecordingShare(context,target){disk,dir->
      val files=org.json.JSONArray()
      var bytes=0L
      if(dir.isEmpty()||disk.folderExists(dir)){
        for(item in disk.list(dir)){
          val name=item.fileName
          if((item.fileAttributes and 16L)!=0L||!name.matches(Regex("[A-Za-z0-9 _-]{1,200}\\.ts(?:\\.part)?")))continue
          val refs=storageRefs(context,target,name)
          val hasMeta=name.endsWith(".ts")&&disk.fileExists(sidecar(dir,name))
          val meta=if(hasMeta)try{JSONObject(String(read(disk,sidecar(dir,name)),Charsets.UTF_8))}catch(_:Exception){null}else null
          val active=refs.any{VisionRecordingStore.owned.contains(it.first)||it.second.optString("state") in listOf("scheduled","recording","stopping")}
          bytes+=item.endOfFile
          files.put(JSONObject().put("name",name).put("bytes",item.endOfFile).put("active",active)
            .put("orphan",refs.isEmpty()&&meta==null).put("title",refs.firstOrNull()?.second?.optString("title")?:meta?.optString("title",name)?:name))
        }
      }
      val info=disk.shareInformation
      JSONObject().put("total",info.totalSpace).put("free",info.freeSpace).put("recordings",bytes).put("files",files).toString()
    }
  }
  private fun manageRecordingStorage(context:Context,name:String,recover:Boolean){
    val target=recordingTarget(context)
    withRecordingShare(context,target){disk,dir->
      val path=recordingPath(dir,name)
      val refs=storageRefs(context,target,name)
      require(refs.none{VisionRecordingStore.owned.contains(it.first)||it.second.optString("state") in listOf("scheduled","recording","stopping")}){"Grabación en curso"}
      // Exclusive handle also protects captures and playback on another device.
      val access=if(recover)EnumSet.of(AccessMask.GENERIC_READ,AccessMask.DELETE) else EnumSet.of(AccessMask.DELETE)
      val finalName=name.removeSuffix(".part")
      disk.openFile(path,access,null,EnumSet.noneOf(SMB2ShareAccess::class.java),SMB2CreateDisposition.FILE_OPEN,null).use{file->
        if(recover){
          val probe=ByteArray(377)
          require(file.read(probe,0L,0,probe.size)==probe.size&&listOf(0,188,376).all{(probe[it].toInt() and 255)==0x47}){"No es un archivo MPEG-TS válido"}
          if(name!=finalName)file.rename(recordingPath(dir,finalName),false)
        }else{
          file.deleteOnClose()
        }
      }
      if(recover){
        val size=disk.getFileInformation(recordingPath(dir,finalName)).standardInformation.endOfFile
        val now=System.currentTimeMillis()
        val meta=refs.firstOrNull()?.second?:JSONObject().put("title",finalName).put("name","Recuperada").put("start",now).put("stop",now)
        meta.put("bytes",size).put("state","stopped")
        if(!disk.fileExists(sidecar(dir,finalName)))publishRecording(disk,dir,finalName,meta)
        for((key,_) in refs)VisionRecordingStore.patch(context,key){it.put("smbFile",finalName);it.remove("smbPartial");it.put("bytes",size);it.put("state","stopped");it.put("writing",false)}
      }else{
        if(name.endsWith(".ts")&&disk.fileExists(sidecar(dir,name)))disk.rm(sidecar(dir,name))
        VisionRecordingStore.forgetRemovedSmb(context,refs.map{it.first})
      }
    }
  }
  private class RemoteReader(val client:SMBClient,val connection:com.hierynomus.smbj.connection.Connection,
    val disk:DiskShare,val file:com.hierynomus.smbj.share.File,val size:Long,val growing:Boolean){
    fun length():Long=if(growing)file.getFileInformation().standardInformation.endOfFile else size
    fun close(){try{file.close()}finally{try{disk.close()}finally{try{connection.close()}finally{client.close()}}}}
  }
  private fun openReader(context:Context,target:Map<String,String>,name:String,growing:Boolean=false):Map<String,Any>{
    require(name.endsWith(".ts")||(!growing&&name.endsWith(".mkv"))||name.endsWith(".ts.part"))
    val prefs=context.getSharedPreferences("vision_smb",Context.MODE_PRIVATE)
    val host=prefs.getString("host","").orEmpty()
    val user=prefs.getString("user","").orEmpty()
    val domain=prefs.getString("domain","").orEmpty()
    require(host.isNotBlank()&&host==target["host"]&&user==target["user"]&&domain==target["domain"])
    val share=target["share"].orEmpty()
    require(share.isNotBlank()&&share.none{it in "/\\"})
    val dir=path(target["dir"].orEmpty())
    val remote=if(!growing&&name.endsWith(".mkv")){
      require(name.matches(Regex("[A-Za-z0-9 _-]{1,200}\\.mkv")))
      join(dir,name)
    }else recordingPath(dir,name)
    val password=decrypt(prefs.getString("password","").orEmpty()).toCharArray()
    val config=SmbConfig.builder().withAuthenticators(NtlmAuthenticator.Factory()).withTimeout(15,TimeUnit.SECONDS).withSoTimeout(0,TimeUnit.SECONDS).withSigningRequired(true).build()
    val client=SMBClient(config)
    var connection:com.hierynomus.smbj.connection.Connection?=null
    var disk:DiskShare?=null
    var file:com.hierynomus.smbj.share.File?=null
    try{
      val conn=client.connect(host);connection=conn
      val session=conn.authenticate(AuthenticationContext(user,password,domain))
      val shared=session.connectShare(share) as DiskShare;disk=shared
      val actual=if(name.endsWith(".part")&&!shared.fileExists(remote))remote.removeSuffix(".part") else remote
      val sharing=if(!growing&&actual.endsWith(".part"))EnumSet.of(SMB2ShareAccess.FILE_SHARE_READ) else SMB2ShareAccess.ALL
      val opened=shared.openFile(actual,EnumSet.of(AccessMask.GENERIC_READ),null,sharing,SMB2CreateDisposition.FILE_OPEN,null);file=opened
      val size=opened.getFileInformation().standardInformation.endOfFile
      require(size>0||growing)
      val id=UUID.randomUUID().toString()
      readers[id]=RemoteReader(client,conn,shared,opened,size,growing)
      return mapOf("id" to id,"size" to size)
    }catch(e:Throwable){
      try{file?.close()}catch(_:Exception){}
      try{disk?.close()}catch(_:Exception){}
      try{connection?.close()}catch(_:Exception){}
      try{client.close()}catch(_:Exception){}
      throw e
    }finally{password.fill('\u0000')}
  }
  private fun <T> withShare(context: Context, action: (DiskShare, String) -> T): T {
    val prefs = context.getSharedPreferences("vision_smb", Context.MODE_PRIVATE)
    val share = prefs.getString("backupShare",prefs.getString("share","")).orEmpty()
    require(share.isNotBlank())
    return withSession(context) { session ->
      (session.connectShare(share) as DiskShare).use { disk ->
        action(disk,path(prefs.getString("backup","Backup").orEmpty()))
      }
    }
  }
  private fun ensureDirectory(disk: DiskShare, dir: String) {
    var current = ""
    for (part in dir.split('\\').filter { it.isNotEmpty() }) {
      current = if (current.isEmpty()) part else current + "\\" + part
      if (!disk.folderExists(current)) disk.mkdir(current)
    }
  }
  private fun join(dir: String, name: String): String = if (dir.isEmpty()) name else dir + "\\" + name
  private fun filename(name: String): String {
    require(name.matches(Regex("[A-Za-z0-9_-]{1,80}\\.json")))
    return name
  }
  private fun write(disk: DiskShare, target: String, data: ByteArray) {
    disk.openFile(target, EnumSet.of(AccessMask.GENERIC_WRITE), null, SMB2ShareAccess.ALL,
      SMB2CreateDisposition.FILE_CREATE, null).use { file -> file.outputStream.use { it.write(data) } }
  }
  private fun read(disk: DiskShare, target: String): ByteArray {
    return disk.openFile(target, EnumSet.of(AccessMask.GENERIC_READ), null, SMB2ShareAccess.ALL,
      SMB2CreateDisposition.FILE_OPEN, null).use { file ->
      file.inputStream.use { input ->
        val output = ByteArrayOutputStream()
        val buffer = ByteArray(32768)
        while (true) {
          val count = input.read(buffer)
          if (count < 0) break
          require(output.size() + count <= maxBytes)
          output.write(buffer,0,count)
        }
        output.toByteArray()
      }
    }
  }
  fun register(context: Context, messenger: BinaryMessenger) {
    val app = context.applicationContext
    MethodChannel(messenger,"plezy/vision_smb").setMethodCallHandler { call,result ->
      if(call.method in listOf("tsOpen","tsWrite","tsRead","tsFree","tsClose")){
        tsWorker.execute{
          try{
            val answer:Any?=if(call.method=="tsOpen")openTs(app) else {
              val t=timeshift?:error("Timeshift cerrado")
              require(t.id==call.argument<String>("id"))
              when(call.method){
                "tsClose"->{closeTs();null}
                "tsFree"->t.disk.shareInformation.freeSpace
                "tsWrite"->{
                  val index=call.argument<Int>("index")!!;require(index>=0)
                  val data=call.argument<ByteArray>("data")!!;require(data.size in 1..13*1024*1024)
                  check(t.disk.shareInformation.freeSpace>500L*1024*1024+data.size)
                  write(t.disk,join(t.dir,"segment_"+index+".ts"),data);true
                }
                else->{
                  val index=call.argument<Int>("index")!!;require(index>=0)
                  val offset=call.argument<Number>("offset")!!.toLong();val count=call.argument<Int>("count")!!
                  require(offset>=0&&count in 1..524288)
                  t.disk.openFile(join(t.dir,"segment_"+index+".ts"),EnumSet.of(AccessMask.GENERIC_READ),null,SMB2ShareAccess.ALL,SMB2CreateDisposition.FILE_OPEN,null).use{file->
                    val data=ByteArray(count);val got=file.read(data,offset,0,count)
                    if(got<=0)ByteArray(0)else if(got==count)data else data.copyOf(got)
                  }
                }
              }
            }
            main.post{result.success(answer)}
          }catch(e:Throwable){Log.w(TAG,"Timeshift SMB: "+e.javaClass.simpleName);main.post{result.error("SMB_TS","Error de almacenamiento Timeshift SMB",null)}}
        }
        return@setMethodCallHandler
      }
      if(call.method in listOf("recordingOpen","recordingRead","recordingLength","recordingClose")){
        videoWorker.execute{
          try{
            val answer:Any?=when(call.method){
              "recordingOpen"->openReader(app,targetFrom(app,call.argument<String>("target")),call.argument<String>("name")!!,call.argument<Boolean>("growing")==true)
              "recordingLength"->(readers[call.argument<String>("id")!!]?:error("Sesión SMB cerrada")).length()
              "recordingRead"->{
                val reader=readers[call.argument<String>("id")!!]?:error("Sesión SMB cerrada")
                val offset=call.argument<Number>("offset")!!.toLong()
                val count=call.argument<Int>("count")!!
                require(offset>=0&&count in 1..524288)
                val size=if(reader.growing)count else minOf(count.toLong(),(reader.size-offset).coerceAtLeast(0)).toInt()
                if(size==0)ByteArray(0)else{
                  val bytes=ByteArray(size)
                  val got=reader.file.read(bytes,offset,0,size)
                  if(got<=0)ByteArray(0)else if(got==size)bytes else bytes.copyOf(got)
                }
              }
              else->{readers.remove(call.argument<String>("id")!!)?.close();null}
            }
            main.post{result.success(answer)}
          }catch(e:Throwable){val chain=generateSequence(e){it.cause?.takeUnless{cause->cause===it}}.take(8).joinToString(" <- "){cause->
              cause.javaClass.simpleName+if(cause is com.hierynomus.mssmb2.SMBApiException)" NTSTATUS=0x"+java.lang.Long.toHexString(cause.statusCode) else ""
            }
            Log.w(TAG,"Recording ${call.method}: "+chain)
            main.post{result.error("SMB_READ","No se pudo leer la grabación SMB",null)}}
        }
        return@setMethodCallHandler
      }
      worker.execute {
        try {
          trace("Operation " + call.method)
          val prefs = app.getSharedPreferences("vision_smb", Context.MODE_PRIVATE)
          val answer: Any? = when(call.method) {
            "config" -> mapOf("name" to prefs.getString("name",""), "backupShare" to prefs.getString("backupShare",prefs.getString("share","")), "recShare" to prefs.getString("recShare",prefs.getString("share","")), "timeshiftShare" to prefs.getString("timeshiftShare",prefs.getString("share","")), "host" to prefs.getString("host",""), "share" to prefs.getString("share",""),
              "user" to prefs.getString("user",""), "domain" to prefs.getString("domain",""),
              "backup" to prefs.getString("backup","Backup"), "rec" to prefs.getString("rec","REC"),
              "timeshift" to prefs.getString("timeshift","Timeshift"), "hasPassword" to prefs.contains("password"))
            "backupConfig" -> {
              val keys = listOf("name","host","user","domain","share","backupShare","recShare","timeshiftShare","backup","rec","timeshift")
              keys.associateWith { key ->
                val fallback = when(key) {
                  "backup" -> "Backup"; "rec" -> "REC"; "timeshift" -> "Timeshift"
                  "backupShare","recShare","timeshiftShare" -> prefs.getString("share","").orEmpty()
                  else -> ""
                }
                prefs.getString(key,fallback).orEmpty()
              } +
                mapOf("password" to decrypt(prefs.getString("password","").orEmpty()))
            }
            "restoreBackupConfig" -> {
              val keys = listOf("name","host","user","domain","share","backupShare","recShare","timeshiftShare","backup","rec","timeshift")
              val values = call.arguments as? Map<*,*> ?: error("Configuración SMB no válida")
              val host = values["host"] as? String ?: ""
              require(host.none { it in "/\\\\:@ " })
              for (key in listOf("share","backupShare","recShare","timeshiftShare")) {
                require((values[key] as? String ?: "").none { it in "/\\\\" })
              }
              val editor = prefs.edit().clear()
              for (key in keys) {
                val value = values[key] as? String ?: ""
                editor.putString(key, if (key in listOf("backup","rec","timeshift")) path(value) else value)
              }
              val pwd = values["password"] as? String ?: ""
              if (pwd.isNotEmpty()) editor.putString("password",encrypt(pwd))
              check(editor.commit())
              true
            }
            "saveConfig" -> {
              val host = call.argument<String>("host").orEmpty().trim()
              require(host.isNotEmpty() && host.none { it in "/\\:@ " })
              val editor = prefs.edit()
              for (key in listOf("user","domain","name")) editor.putString(key,call.argument<String>(key).orEmpty())
              if (host != prefs.getString("host","")) for (key in listOf("share","backupShare","recShare","timeshiftShare","backup","rec","timeshift")) editor.remove(key)
              editor.putString("host",host)
              call.argument<String>("password")?.let {
                trace("Encrypt credential with Android Keystore")
                editor.putString("password",encrypt(it))
              }
              trace("Save SMB configuration")
              check(editor.commit())
              true
            }
            "shares" -> withSession(app) { session ->
              trace("Open SRVSVC RPC transport")
              val service = ServerService(SMBTransportFactories.SRVSVC.getTransport(session))
              trace("Enumerate SMB shares")
              val shares = service.shares1.filter { (it.type and 0xFFFF) == 0 && !it.netName.endsWith("$") }.map { it.netName }.sorted()
              trace("Share enumeration OK; count=" + shares.size)
              shares
            }
            "folders" -> withSession(app) { session ->
              val share = call.argument<String>("share").orEmpty()
              val dir = path(call.argument<String>("path").orEmpty())
              require(share.isNotBlank() && share.none { it in "/\\" })
              (session.connectShare(share) as DiskShare).use { disk ->
                disk.list(dir).filter { it.fileName != "." && it.fileName != ".." && (it.fileAttributes and 16L) != 0L }.map { it.fileName }.sorted()
              }
            }
            "mkdir" -> withSession(app) { session ->
              val share = call.argument<String>("share").orEmpty()
              val dir = path(call.argument<String>("path").orEmpty())
              require(share.isNotBlank() && dir.isNotBlank())
              (session.connectShare(share) as DiskShare).use { disk -> disk.mkdir(dir) }
              true
            }
            "setFolder" -> {
              val kind = call.argument<String>("kind").orEmpty()
              val share = call.argument<String>("share").orEmpty()
              val dir = path(call.argument<String>("path").orEmpty())
              require(kind in listOf("backup","rec","timeshift") && share.isNotBlank() && share.none { it in "/\\" })
              check(prefs.edit().putString(kind+"Share",share).putString(kind,dir).commit())
              true
            }
            "recordingStorage" -> recordingStorage(app)
            "recordingManageStorage" -> {manageRecordingStorage(app,call.argument<String>("name")!!,call.argument<Boolean>("recover")==true);true}
            "recordingCatalog" -> catalog(app)
            "recordingDelete" -> {deleteRecording(app,targetFrom(app,call.argument<String>("target")),call.argument<String>("name")!!);true}
            "testRecording" -> withRecordingShare(app,recordingTarget(app)){disk,dir->
              ensureDirectory(disk,dir)
              require(disk.shareInformation.freeSpace>500L*1024*1024){"Espacio insuficiente en SMB"}
              val probe=join(dir,".vision-rec-test-"+UUID.randomUUID())
              try{
                val data=byteArrayOf(86,82,69,67)
                write(disk,probe,data)
                check(read(disk,probe).contentEquals(data))
              }finally{if(disk.fileExists(probe))disk.rm(probe)}
              true
            }
            "test" -> withShare(app) { disk,dir ->
              ensureDirectory(disk,dir)
              val probe = join(dir,".vision-test-" + UUID.randomUUID())
              try {
                val bytes = byteArrayOf(86,83,77,66)
                write(disk,probe,bytes)
                check(read(disk,probe).contentEquals(bytes))
              } finally { if (disk.fileExists(probe)) disk.rm(probe) }
              true
            }
            "list" -> withShare(app) { disk,dir ->
              if (dir.isNotEmpty() && !disk.folderExists(dir)) emptyList<String>()
              else disk.list(dir).map { it.fileName }.filter { it.matches(Regex("[A-Za-z0-9_-]{1,80}\\.json")) }.sorted()
            }
            "backupListNewest" -> withShare(app) { disk,dir ->
              if (dir.isNotEmpty() && !disk.folderExists(dir)) emptyList<String>()
              else disk.list(dir)
                .filter { (it.fileAttributes and 16L) == 0L && it.fileName.matches(Regex("[A-Za-z0-9_-]{1,80}\\.json")) }
                .sortedWith(compareByDescending<com.hierynomus.msfscc.fileinformation.FileIdBothDirectoryInformation> { it.lastWriteTime.toEpochMillis() }.thenByDescending { it.fileName })
                .map { it.fileName }
            }
            "deleteBackup" -> withShare(app) { disk,dir ->
              val target=join(dir,filename(call.argument<String>("name").orEmpty()))
              require(disk.fileExists(target)) { "La copia ya no existe" }
              disk.rm(target)
              true
            }
            "exists" -> withShare(app) { disk,dir -> disk.fileExists(join(dir,filename(call.argument<String>("name").orEmpty()))) }
            "read" -> withShare(app) { disk,dir -> read(disk,join(dir,filename(call.argument<String>("name").orEmpty()))) }
            "write" -> withShare(app) { disk,dir ->
              val name = filename(call.argument<String>("name").orEmpty())
              val data = call.argument<ByteArray>("data") ?: error("Sin datos")
              require(data.size <= maxBytes)
              ensureDirectory(disk,dir)
              val target = join(dir,name)
              val temp = join(dir,".vision-" + UUID.randomUUID() + ".tmp")
              try {
                write(disk,temp,data)
                disk.openFile(temp,EnumSet.of(AccessMask.DELETE),null,SMB2ShareAccess.ALL,
                  SMB2CreateDisposition.FILE_OPEN,null).use { it.rename(target,call.argument<Boolean>("overwrite") == true) }
              } finally { if (disk.fileExists(temp)) disk.rm(temp) }
              true
            }
            else -> { main.post { result.notImplemented() }; return@execute }
          }
          trace("Operation " + call.method + " OK")
          main.post { result.success(answer) }
        } catch (e: Exception) {
          val detail = diagnostic(e)
          main.post { result.error("SMB_ERROR",detail,null) }
        } catch (e: LinkageError) {
          val detail = diagnostic(e)
          main.post { result.error("SMB_ERROR",detail,null) }
        }
      }
    }
  }
}
