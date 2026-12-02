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

object VisionSmbChannel {
  private val worker = Executors.newSingleThreadExecutor()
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
      worker.execute {
        try {
          trace("Operation " + call.method)
          val prefs = app.getSharedPreferences("vision_smb", Context.MODE_PRIVATE)
          val answer: Any? = when(call.method) {
            "config" -> mapOf("name" to prefs.getString("name",""), "backupShare" to prefs.getString("backupShare",prefs.getString("share","")), "recShare" to prefs.getString("recShare",prefs.getString("share","")), "timeshiftShare" to prefs.getString("timeshiftShare",prefs.getString("share","")), "host" to prefs.getString("host",""), "share" to prefs.getString("share",""),
              "user" to prefs.getString("user",""), "domain" to prefs.getString("domain",""),
              "backup" to prefs.getString("backup","Backup"), "rec" to prefs.getString("rec","REC"),
              "timeshift" to prefs.getString("timeshift","Timeshift"), "hasPassword" to prefs.contains("password"))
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
