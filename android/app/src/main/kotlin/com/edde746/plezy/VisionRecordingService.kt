package com.edde746.plezy

import android.app.AlarmManager
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.PowerManager
import android.provider.Settings
import android.util.Log
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import org.json.JSONObject
import org.json.JSONArray
import java.io.RandomAccessFile
import java.util.concurrent.atomic.AtomicBoolean
import java.io.File
import java.io.FileOutputStream
import java.io.IOException
import java.net.HttpURLConnection
import java.net.URL
import java.util.UUID
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit
import com.hierynomus.msdtyp.AccessMask
import com.hierynomus.mssmb2.SMB2CreateDisposition
import com.hierynomus.mssmb2.SMB2ShareAccess
import java.util.EnumSet

/** Native scheduler is the sole owner of Android recording state and files. */
internal object VisionRecordingStore {
    private const val TAG = "VisionREC"
    private const val PREFS = "vision_native_recordings"
    const val RESERVE = 500L * 1024 * 1024
    val owned = ConcurrentHashMap.newKeySet<String>()
    @Volatile var running = false
    @Volatile var lastAlarm = 0L
    @Synchronized fun event(c:Context,message:String) {
        Log.i(TAG,message)
        try {
            val file=File(c.filesDir,"vision_recording_diagnostics.log")
            if(file.length()>1024*1024){val tail=file.readLines().takeLast(3000);file.writeText(tail.joinToString("\n")+"\n")}
            file.appendText(java.text.SimpleDateFormat("yyyy-MM-dd HH:mm:ss.SSS",java.util.Locale.US).format(java.util.Date())+" "+message+"\n")
        }catch(_:Exception){}
    }
    fun diagnostic(c:Context):String=try{File(c.filesDir,"vision_recording_diagnostics.log").readLines().takeLast(500).joinToString("\n")}catch(_:Exception){"Sin registros"}
    private fun prefs(c: Context) = c.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
    fun autoRepair(c:Context)=prefs(c).getBoolean("autoRepairTs",false)
    fun setAutoRepair(c:Context,value:Boolean){prefs(c).edit().putBoolean("autoRepairTs",value).apply()}
    @Synchronized fun read(c: Context): JSONObject = JSONObject(prefs(c).getString("jobs", "{}") ?: "{}")
    @Synchronized private fun write(c: Context, jobs: JSONObject) {
        check(prefs(c).edit().putString("jobs", jobs.toString()).commit()) { "Cannot persist recordings" }
    }
    fun entries(j: JSONObject): List<Pair<String, JSONObject>> = j.keys().asSequence().mapNotNull { k -> j.optJSONObject(k)?.let { k to it } }.toList()
    @Synchronized fun migrate(c: Context, raw: String, directory: String, total: Int, provider: Int) {
        if (!prefs(c).getBoolean("migrated", false)) {
            val existing = read(c)
            for ((key, job) in entries(JSONObject(raw))) {
                if (existing.has(key)) continue
                if (job.optString("state") in listOf("recording", "stopping")) job.put("state", "interrupted")
                if (!job.has("programmeId")) job.put("programmeId", key)
                existing.put(key, job)
            }
            write(c, existing)
            check(prefs(c).edit().putBoolean("migrated", true).commit())
        }
        check(prefs(c).edit().putString("directory", directory).putInt("total", total.coerceIn(1,4)).putInt("provider", provider.coerceIn(1,4)).commit())
        reconcile(c)
        arm(c)
    }
    @Synchronized fun backupSettings(c: Context): Map<String,Any> {
        val scheduled = JSONObject()
        for ((key, job) in entries(read(c))) {
            if (job.optString("state") == "scheduled") scheduled.put(key, job)
        }
        return mapOf("jobs" to scheduled.toString(), "autoRepairTs" to autoRepair(c),
            "providerLimits" to prefs(c).getString("providerLimits","{}").orEmpty())
    }
    @Synchronized fun restoreBackupSettings(c: Context, data: Map<*,*>) {
        val current = read(c)
        require(owned.isEmpty() && entries(current).none { it.second.optString("state") in listOf("recording","stopping") }) {
            "Hay grabaciones activas"
        }
        val incoming = JSONObject(data["jobs"] as? String ?: "{}")
        val merged = JSONObject()
        for ((key, job) in entries(current)) {
            if (job.optString("state") != "scheduled") merged.put(key,job)
        }
        for ((key, job) in entries(incoming)) {
            if (job.optString("state") == "scheduled" && job.optLong("stop") > System.currentTimeMillis() && !merged.has(key)) {
                if (job.optString("storage") == "smb") job.put("smbTarget",JSONObject(VisionSmbChannel.recordingTarget(c)))
                merged.put(key,job)
            }
        }
        val flutter = c.getSharedPreferences("FlutterSharedPreferences",Context.MODE_PRIVATE)
        val providerLimits = JSONObject(data["providerLimits"] as? String ?: "{}").toString()
        check(prefs(c).edit().putString("jobs",merged.toString()).putBoolean("migrated",true)
            .putString("directory",File(c.applicationInfo.dataDir,"app_flutter/Recordings").absolutePath)
            .putBoolean("autoRepairTs",data["autoRepairTs"] == true)
            .putString("providerLimits",providerLimits)
            .putInt("total",flutter.getLong("flutter.vision_rec_max_total",2L).toInt().coerceIn(1,4))
            .putInt("provider",flutter.getLong("flutter.vision_rec_max_provider",1L).toInt().coerceIn(1,4)).commit())
        arm(c)
    }
    fun directory(c: Context) = File(prefs(c).getString("directory", File(c.filesDir, "Recordings").absolutePath)!!)
    fun total(c: Context) = prefs(c).getInt("total", 2)
    fun providerLimit(c: Context, job: JSONObject): Int {
        val limits = try { JSONObject(prefs(c).getString("providerLimits", "{}") ?: "{}") } catch (_: Exception) { JSONObject() }
        val source = job.optString("sourceId")
        val fallback = limits.optInt(provider(job), prefs(c).getInt("provider", 1))
        return (if (source.isNotEmpty()) limits.optInt("list:$source", fallback) else fallback).coerceAtLeast(1)
    }
    fun provider(job: JSONObject) = Uri.parse(job.optString("url")).host?.lowercase() ?: ""
    @Synchronized fun limits(c: Context, total: Int, provider: Int, providerLimits: String? = null) {
        val edit = prefs(c).edit().putInt("total",total.coerceIn(1,4)).putInt("provider",provider.coerceIn(1,4))
        if (providerLimits != null) edit.putString("providerLimits", providerLimits)
        check(edit.commit())
        arm(c)
    }
    fun preferredCandidates(c:Context,job:JSONObject):List<JSONObject>{
        val array=job.optJSONArray("captureCandidates")?:return listOf(job)
        val candidates=(0 until array.length()).mapNotNull{array.optJSONObject(it)}
        if(candidates.isEmpty())return listOf(job)
        val custom=try{JSONObject(c.getSharedPreferences("FlutterSharedPreferences",Context.MODE_PRIVATE).getString("flutter.vision_iptv_custom_multi_v1","{}")?:"{}")}catch(_:Exception){JSONObject()}
        val last=custom.optJSONObject("lastWorkingSources")
        val id=try{JSONArray(job.optString("programmeId")).getString(0)}catch(_:Exception){""}
        val remembered=last?.optString(id).orEmpty()
        return candidates.sortedBy{if(it.optString("id")==remembered)0 else 1}.map{source->
            JSONObject(job.toString()).put("url",source.getString("url")).put("sourceId",source.optString("sourceId")).put("sourceLabel",source.optString("sourceLabel"))
        }
    }
    @Synchronized fun schedule(c: Context, key: String, job: JSONObject) {
        val all = read(c)
        require(!all.has(key))
        require(entries(all).none { (_,j) -> j.optString("programmeId")==job.optString("programmeId") && j.optString("state") in listOf("scheduled","recording","stopping") }) {"Grabación ya programada"}
        require(job.optLong("stop") > System.currentTimeMillis())
        if(job.optString("storage")=="smb"){
            job.put("smbTarget",JSONObject(VisionSmbChannel.recordingTarget(c)))
        }else{
            job.put("storage","local")
            require(directory(c).let{(if(it.exists())it else c.filesDir).usableSpace}>RESERVE){"Espacio insuficiente para grabar"}
        }
        val from = maxOf(System.currentTimeMillis(),job.optLong("start"))
        val end = job.optLong("stop")
        val overlaps = entries(all).map { it.second }.filter {
            it.optString("state") in listOf("scheduled","recording") && it.optLong("stop") > from && it.optLong("start") < end
        }
        for (at in (listOf(from) + overlaps.map { maxOf(from,it.optLong("start")) }).distinct()) {
            val concurrent = overlaps.filter { it.optLong("start") <= at && it.optLong("stop") > at }
            require(concurrent.size < total(c) && concurrent.filter { provider(it) == provider(job) }.map { it.optString("url") }.filter { it != job.optString("url") }.distinct().size < providerLimit(c, job)) { "Conflicto de grabaciones" }
        }
        all.put(key,job)
        write(c,all)
        arm(c)
    }
    @Synchronized fun cancel(c: Context, key: String) {
        val all=read(c)
        val job=all.optJSONObject(key) ?: return
        when (job.optString("state")) {
            "scheduled" -> all.remove(key)
            "recording" -> job.put("state","stopping")
            else -> return
        }
        write(c,all)
        arm(c)
    }
    @Synchronized fun delete(c: Context,key: String) {
        val all=read(c)
        val job=all.optJSONObject(key) ?: return
        require(job.optString("state") !in listOf("scheduled","recording","stopping"))
        // SMB file removal is performed by the SMB worker before forgetting the local record.
        for(path in listOf(job.optString("path"),job.optString("partial")).filter{it.isNotEmpty()}.distinct()){
            val file=safeFile(c,path) ?: throw IllegalArgumentException("Invalid recording path")
            if(file.exists()) check(file.delete())
        }
        all.remove(key);write(c,all)
    }
    @Synchronized fun patch(c: Context,key: String, edit: (JSONObject)->Unit) {
        val all=read(c);val job=all.optJSONObject(key) ?: return
        edit(job);write(c,all)
    }
    private fun safeFile(c:Context,path:String):File?=try {
        File(path).canonicalFile.takeIf{it.parentFile==directory(c).canonicalFile && (it.name.endsWith(".ts")||it.name.endsWith(".ts.part"))}
    }catch(_:Exception){null}
    private fun validTs(f:File):Boolean=try{if(f.length()<377)false else RandomAccessFile(f,"r").use{r->listOf(0L,188L,376L).all{r.seek(it);r.read()==0x47}}}catch(_:Exception){false}
    @Synchronized fun reconcile(c:Context):JSONObject {
        val all=read(c);var changed=false;val now=System.currentTimeMillis()
        for((key,j) in entries(all)){
            val state=j.optString("state")
            if(state=="scheduled"&&j.optLong("stop")<=now){
                j.put("state","missed");j.put("writing",false);j.put("reason","La hora de finalización ya pasó");changed=true
                event(c,"Expired schedule")
            }else if(state=="recording"&&!owned.contains(key)&&j.optLong("stop")>now){
                j.put("state","scheduled");j.put("writing",false);j.put("hadGap",true);changed=true
                event(c,"Resuming orphan recording job="+key.hashCode())
            }else if(state in listOf("recording","stopping")&&!owned.contains(key)){
                val f=safeFile(c,j.optString("partial"))
                val existing=safeFile(c,j.optString("path"))
                val target=if(f!=null)File(f.path.removeSuffix(".part")) else existing
                val recovered=when{
                    target!=null&&target.exists()&&validTs(target)->target
                    f!=null&&f.exists()&&validTs(f)&&target!=null&&f.renameTo(target)->target
                    else->null
                }
                if(recovered!=null){j.put("path",recovered.path);j.put("bytes",recovered.length());j.remove("partial")}
                j.put("state","interrupted");j.put("writing",false);j.put("captureEnd",now);j.put("reason","Servicio interrumpido");changed=true
                event(c,"Recovered orphan; bytes="+(recovered?.length()?:0))
            }else if(state !in listOf("recording","stopping")&&j.optBoolean("writing")){j.put("writing",false);changed=true}
        }
        if(changed)write(c,all)
        return all
    }
    @Synchronized fun storage(c:Context):String {
        val all=reconcile(c);val dir=directory(c);val files=JSONArray()
        val known=entries(all)
        val items=dir.listFiles()?.filter{it.isFile&&(it.name.endsWith(".ts")||it.name.endsWith(".ts.part"))}?.sortedByDescending{it.lastModified()}?:emptyList()
        for(f in items){
            val refs=known.filter{(_,j)->j.optString("path")==f.path||j.optString("partial")==f.path}
            files.put(JSONObject().put("name",f.name).put("bytes",f.length()).put("active",refs.any{owned.contains(it.first)}).put("orphan",refs.isEmpty()).put("title",refs.firstOrNull()?.second?.optString("title")?:f.name))
        }
        val disk=if(dir.exists())dir else c.filesDir
        return JSONObject().put("total",disk.totalSpace).put("free",disk.usableSpace).put("recordings",items.sumOf{it.length()}).put("files",files).put("service",running).put("nextAlarm",lastAlarm).toString()
    }
    @Synchronized fun removeFile(c:Context,name:String){
        val all=reconcile(c);val f=safeFile(c,File(directory(c),name).path)?:throw IOException("Archivo no válido")
        require(f.name==name)
        val refs=entries(all).filter{(_,j)->j.optString("path")==f.path||j.optString("partial")==f.path}
        require(refs.none{owned.contains(it.first)||it.second.optString("state") in listOf("scheduled","recording","stopping")}){"Grabación en curso"}
        if(f.exists())check(f.delete()){"No se pudo eliminar"}
        for((key,_) in refs)all.remove(key)
        write(c,all);event(c,"Recording file deleted")
    }
    @Synchronized fun forgetRemovedSmb(c:Context,keys:List<String>){
        val all=read(c)
        for(key in keys){
            val j=all.optJSONObject(key)?:continue
            if(!owned.contains(key)&&j.optString("storage")=="smb"&&j.optString("state") !in listOf("scheduled","recording","stopping"))all.remove(key)
        }
        write(c,all)
    }
    @Synchronized fun purgeEmpty(c:Context,remote:Boolean){
        val all=reconcile(c)
        val target=if(remote)VisionSmbChannel.recordingTarget(c) else emptyMap<String,String>()
        for((key,j) in entries(all)){
            if(owned.contains(key)||j.optString("state") in listOf("scheduled","recording","stopping")||(j.optString("storage")=="smb")!=remote)continue
            if(remote){
                val t=j.optJSONObject("smbTarget")?:continue
                if(!listOf("host","share","dir").all{t.optString(it)==target[it]})continue
                if(j.optString("smbFile").isNotEmpty()||j.optString("smbPartial").isNotEmpty())continue
            }else if(listOf("path","partial").any{field->j.optString(field).isNotEmpty()&&safeFile(c,j.optString(field))?.exists()!=false})continue
            all.remove(key)
        }
        write(c,all)
    }
    @Synchronized fun recoverFile(c:Context,name:String){
        val all=reconcile(c);val f=safeFile(c,File(directory(c),name).path)?:throw IOException("Archivo no válido")
        require(f.name==name&&f.exists()&&validTs(f)){"No es un archivo MPEG-TS válido"}
        val refs=entries(all).filter{(_,j)->j.optString("path")==f.path||j.optString("partial")==f.path}
        require(refs.none{owned.contains(it.first)}){"Grabación en curso"}
        val target=if(f.name.endsWith(".part"))File(f.path.removeSuffix(".part"))else f
        if(target!=f){require(!target.exists());check(f.renameTo(target))}
        val now=System.currentTimeMillis()
        val j=refs.firstOrNull()?.second?:JSONObject().put("title",f.name).put("name","Recuperada").put("start",f.lastModified()).put("stop",now)
        j.put("path",target.path);j.put("bytes",target.length());j.put("state","interrupted");j.put("writing",false);j.remove("partial");j.put("reason","Archivo recuperado")
        all.put(refs.firstOrNull()?.first?:"recovered-"+UUID.randomUUID(),j);write(c,all)
        event(c,"Recovered file; bytes="+target.length())
    }
    fun exact(c: Context): Boolean = Build.VERSION.SDK_INT < 31 || (c.getSystemService(Context.ALARM_SERVICE) as AlarmManager).canScheduleExactAlarms()
    private fun pending(c: Context) = PendingIntent.getBroadcast(c, 4317,
        Intent(c,VisionRecordingAlarm::class.java).setAction("com.guatifo.plezy.RECORD_ALARM"), PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
    @Synchronized fun arm(c: Context) {
        val am=c.getSystemService(Context.ALARM_SERVICE) as AlarmManager
        val pi=pending(c)
        am.cancel(pi);lastAlarm=0
        val next=entries(reconcile(c)).map { it.second }.filter { it.optString("state")=="scheduled" }.minOfOrNull { it.optLong("start") } ?: return
        val whenAt=maxOf(next,System.currentTimeMillis()+1000)
        try {
            if(exact(c)) am.setExactAndAllowWhileIdle(AlarmManager.RTC_WAKEUP,whenAt,pi)
            else am.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP,whenAt,pi)
            lastAlarm=whenAt
            event(c,"Alarm armed epoch=$whenAt exact="+exact(c))
        } catch(e: Exception){ event(c,"Alarm error: "+e.javaClass.simpleName) }
    }
    fun start(c: Context) {
        val now=System.currentTimeMillis()
        if(entries(reconcile(c)).none{(_,j)->j.optString("state")=="scheduled"&&j.optLong("start")<=now&&j.optLong("stop")>now}){arm(c);return}
        try {
            event(c,"Request foreground service")
            val intent=Intent(c,VisionRecordingService::class.java)
            if(Build.VERSION.SDK_INT>=26)c.startForegroundService(intent) else c.startService(intent)
        } catch(e: Exception){event(c,"Service start denied: "+e.javaClass.simpleName);arm(c)}
    }
}

class VisionRecordingAlarm : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        VisionRecordingStore.event(context,"Receiver: "+intent.action)
        if(intent.action=="com.guatifo.plezy.RECORD_ALARM") VisionRecordingStore.start(context)
        else VisionRecordingStore.arm(context)
    }
}

@androidx.media3.common.util.UnstableApi
internal object VisionRecordingChannel {
    // Read-only capability probe. No keys, channel URLs or license requests.
    @androidx.media3.common.util.UnstableApi
    private fun drmCapabilities(): String {
        val lines=mutableListOf("Android API: "+Build.VERSION.SDK_INT)
        val schemes=listOf("ClearKey" to UUID.fromString("e2719d58-a985-b3c9-781a-b030af78d30e"),"Widevine" to UUID.fromString("edef8ba9-79d6-4ace-a3c8-27dcd51d21ed"))
        for((name,uuid) in schemes){
            var drm:android.media.MediaDrm?=null
            try{
                val supported=android.media.MediaDrm.isCryptoSchemeSupported(uuid)
                lines.add("$name: "+if(supported)"compatible" else "no compatible")
                if(!supported)continue
                val instance=android.media.MediaDrm(uuid)
                drm=instance
                lines.add("$name versión: "+runCatching{instance.getPropertyString("version")}.getOrDefault("desconocida"))
                if(Build.VERSION.SDK_INT>=29){
                    try{
                        instance.offlineLicenseKeySetIds
                        lines.add("$name: consulta de licencias offline disponible")
                    }catch(e:Exception){lines.add("$name offline: "+e.javaClass.simpleName)}
                }else lines.add("$name: consulta offline no disponible en esta API")
            }catch(e:Exception){lines.add("$name: "+e.javaClass.simpleName)}
            finally{try{drm?.release()}catch(_:Exception){}}
        }
        for((name,uuid) in schemes){
            var framework:androidx.media3.exoplayer.drm.FrameworkMediaDrm?=null
            var session:ByteArray?=null
            try{
                val instance=androidx.media3.exoplayer.drm.FrameworkMediaDrm.newInstance(uuid)
                framework=instance
                lines.add("$name Media3: módulo inicializado")
                session=instance.openSession()
                lines.add("$name Media3: sesión DRM abierta")
                lines.add("$name Media3: licencia persistente no comprobada")
            }catch(e:Exception){
                lines.add("$name Media3: "+e.javaClass.simpleName+(e.cause?.let{" / "+it.javaClass.simpleName}?:""))
            }finally{
                try{session?.let{framework?.closeSession(it)}}catch(_:Exception){}
                try{framework?.release()}catch(_:Exception){}
            }
        }
        lines.add("No verifica permiso de grabación ni adquisición de licencia")
        for(line in lines)Log.i("VisionDRM",line)
        return lines.joinToString("\n")
    }
    @androidx.media3.common.util.UnstableApi
    private fun offlineProbe(manifestUrl:String,licenseUrl:String,scheme:String):String {
        val lines=mutableListOf<String>()
        fun report(message:String){lines.add(message);Log.i("VisionDRM",message)}
        val uuid=if(scheme=="clearkey") androidx.media3.common.C.CLEARKEY_UUID else androidx.media3.common.C.WIDEVINE_UUID
        var helper:androidx.media3.exoplayer.drm.OfflineLicenseHelper?=null
        var keySet:ByteArray?=null
        var stage="Validación"
        try{
            require(Uri.parse(manifestUrl).scheme=="https" && Uri.parse(licenseUrl).scheme=="https")
            require(scheme=="clearkey" || scheme=="widevine")
            val factory=androidx.media3.datasource.DefaultHttpDataSource.Factory().setConnectTimeoutMs(10000).setReadTimeoutMs(15000)
            stage="Manifiesto DASH"
            val manifest=androidx.media3.exoplayer.dash.DashUtil.loadManifest(factory.createDataSource(),Uri.parse(manifestUrl))
            require(!manifest.dynamic){"Use un recurso de ensayo VOD"}
            val format=androidx.media3.exoplayer.dash.DashUtil.loadFormatWithDrmInitData(factory.createDataSource(),manifest.getPeriod(0))
                ?: throw IllegalStateException("Sin formato DRM")
            require(format.drmInitData!=null)
            report("DASH: datos de inicialización DRM disponibles")
            stage="Adquisición offline"
            val manager=androidx.media3.exoplayer.drm.DefaultDrmSessionManager.Builder()
                .setUuidAndExoMediaDrmProvider(uuid,androidx.media3.exoplayer.drm.FrameworkMediaDrm.DEFAULT_PROVIDER)
                .build(androidx.media3.exoplayer.drm.HttpMediaDrmCallback(licenseUrl,true,factory))
            val instance=androidx.media3.exoplayer.drm.OfflineLicenseHelper(manager,androidx.media3.exoplayer.drm.DrmSessionEventListener.EventDispatcher())
            helper=instance
            val acquired=instance.downloadLicense(format)
            require(acquired.isNotEmpty())
            keySet=acquired
            report("Licencia offline: identificador válido recibido")
            stage="Restauración"
            val drm=androidx.media3.exoplayer.drm.FrameworkMediaDrm.newInstance(uuid)
            try{
                val session=drm.openSession()
                try{drm.restoreKeys(session,acquired);report("Licencia offline: restaurada en nueva sesión")}
                finally{drm.closeSession(session)}
            }finally{drm.release()}
        }catch(e:Exception){report("$stage: "+e.javaClass.simpleName+(e.cause?.let{" / "+it.javaClass.simpleName}?:""))}
        finally{
            try{keySet?.let{helper?.releaseLicense(it);report("Licencia de ensayo liberada")}}
            catch(e:Exception){report("Liberación: "+e.javaClass.simpleName)}
            finally{try{helper?.release()}catch(_:Exception){}}
        }
        report("Prueba de licencia; reproducción y grabación no comprobadas")
        return lines.joinToString("\n")
    }
    @androidx.media3.common.util.UnstableApi
    private fun channelDrmProbe(manifestUrl:String,licenseUrl:String?):String {
        val lines=mutableListOf<String>()
        fun report(message:String){lines.add(message);Log.i("VisionDRM",message)}
        var stage="Manifiesto"
        try{
            val uri=Uri.parse(manifestUrl)
            require(uri.scheme=="https" || uri.scheme=="http")
            val factory=androidx.media3.datasource.DefaultHttpDataSource.Factory().setConnectTimeoutMs(10000).setReadTimeoutMs(15000)
            val manifest=androidx.media3.exoplayer.dash.DashUtil.loadManifest(factory.createDataSource(),uri)
            report(if(manifest.dynamic)"DASH: emisión en directo" else "DASH: VOD")
            stage="Inicialización DRM"
            val format=androidx.media3.exoplayer.dash.DashUtil.loadFormatWithDrmInitData(factory.createDataSource(),manifest.getPeriod(manifest.periodCount-1))
            val init=format?.drmInitData ?: throw IllegalStateException("Sin datos DRM")
            val uuid=androidx.media3.common.C.CLEARKEY_UUID
            val data=(0 until init.schemeDataCount).map{init[it]}.filter{it.hasData() && (it.matches(uuid)||it.matches(androidx.media3.common.C.COMMON_PSSH_UUID))}
            require(data.isNotEmpty())
            report("ClearKey: inicialización disponible")
            stage="Solicitud offline"
            val drm=androidx.media3.exoplayer.drm.FrameworkMediaDrm.newInstance(uuid)
            try{
                val session=drm.openSession()
                try{
                    val request=drm.getKeyRequest(session,data,android.media.MediaDrm.KEY_TYPE_OFFLINE,HashMap<String,String>())
                    report(if(request.data.isNotEmpty())"ClearKey: solicitud offline generada" else "ClearKey: solicitud offline vacía")
                }finally{drm.closeSession(session)}
            }finally{drm.release()}
            if(licenseUrl==null){
                report("Lista: licencia local; no consta autorización persistente")
                report("No se convierte una licencia temporal en persistente")
            }else{
                report("Lista: servidor de licencias configurado")
                if(manifest.dynamic)report("Adquisición offline para directo no comprobada")
                else report(offlineProbe(manifestUrl,licenseUrl,"clearkey"))
            }
        }catch(e:Exception){report("$stage: "+e.javaClass.simpleName+(e.cause?.let{" / "+it.javaClass.simpleName}?:""))}
        report("No se ha grabado ni descifrado contenido")
        return lines.joinToString("\n")
    }
    fun register(context: Context, messenger: BinaryMessenger) {
        val c=context.applicationContext
        MethodChannel(messenger,"plezy/vision_recording").setMethodCallHandler { call,result ->
            try {
                when(call.method) {
                    "initialize" -> {
                        VisionRecordingStore.migrate(c,call.argument<String>("jobs") ?: "{}",call.argument<String>("directory")!!,call.argument<Int>("total") ?: 2,call.argument<Int>("provider") ?: 1)
                        result.success(VisionRecordingStore.read(c).toString())
                        if(VisionRecordingStore.entries(VisionRecordingStore.read(c)).any { it.second.optString("state")=="scheduled" && it.second.optLong("start")<=System.currentTimeMillis() }) VisionRecordingStore.start(c)
                    }
                    "splitUrl" -> result.success(VisionStreamHub.urlFor(call.argument<String>("url")!!))
                    "snapshot" -> result.success(VisionRecordingStore.reconcile(c).toString())
                    "storage" -> result.success(VisionRecordingStore.storage(c))
                    "removeFile" -> {VisionRecordingStore.removeFile(c,call.argument<String>("name")!!);result.success(VisionRecordingStore.reconcile(c).toString())}
                    "purgeEmpty" -> {VisionRecordingStore.purgeEmpty(c,call.argument<Boolean>("remote")==true);result.success(VisionRecordingStore.read(c).toString())}
                    "recoverFile" -> {VisionRecordingStore.recoverFile(c,call.argument<String>("name")!!);result.success(VisionRecordingStore.reconcile(c).toString())}
                    "diagnostics" -> result.success(VisionRecordingStore.diagnostic(c))
                    "analyzeTs" -> {
                        val job=JSONObject(call.argument<String>("job")!!)
                        Thread {
                            try{
                                val report=VisionTsDiagnostic.analyze(c,job)
                                Handler(Looper.getMainLooper()).post{result.success(report)}
                            }catch(e:Exception){
                                Handler(Looper.getMainLooper()).post{result.error("TS_ANALYSIS","No se pudo analizar el archivo: "+e.javaClass.simpleName,null)}
                            }
                        }.start()
                    }
                    "autoRepairTs" -> {
                        call.argument<Boolean>("enabled")?.let{VisionRecordingStore.setAutoRepair(c,it)}
                        result.success(VisionRecordingStore.autoRepair(c))
                    }
                    "cancelAutoRepairTs" -> {
                        val key=call.argument<String>("key")!!
                        VisionRecordingStore.patch(c,key){if(it.optString("tsRepairState") in listOf("queued","running"))it.put("tsRepairState","cancelled")}
                        VisionTsRepair.cancelAutomatic(key)
                        result.success(null)
                    }
                    "repairTsProgress" -> result.success(VisionTsRepair.progress())
                    "repairTsCancel" -> {VisionTsRepair.cancel();result.success(null)}
                    "repairTs" -> {
                        val job=JSONObject(call.argument<String>("job")!!)
                        Thread {
                            try{
                                val report=VisionTsRepair.repair(c,job)
                                Handler(Looper.getMainLooper()).post{result.success(report)}
                            }catch(e:Exception){
                                val message=if(e is IllegalArgumentException)e.message?:"TS incompatible" else e.javaClass.simpleName
                                Handler(Looper.getMainLooper()).post{result.error("TS_REPAIR",message,null)}
                            }
                        }.start()
                    }
                    "drmCapabilities" -> result.success(drmCapabilities())
                    "drmChannelProbe" -> {
                        val manifest=call.argument<String>("manifest") ?: ""
                        val license=call.argument<String>("licenseUrl")
                        Thread {
                            val report=channelDrmProbe(manifest,license)
                            Handler(Looper.getMainLooper()).post{result.success(report)}
                        }.start()
                    }
                    "drmOfflineProbe" -> {
                        val manifest=call.argument<String>("manifest") ?: ""
                        val license=call.argument<String>("license") ?: ""
                        val scheme=call.argument<String>("scheme") ?: ""
                        Thread {
                            val report=offlineProbe(manifest,license,scheme)
                            Handler(Looper.getMainLooper()).post{result.success(report)}
                        }.start()
                    }
                    "schedule" -> {
                        val job=JSONObject(call.argument<String>("job")!!)
                        VisionRecordingStore.schedule(c,call.argument<String>("key")!!,job)
                        if(job.optLong("start")<=System.currentTimeMillis()) VisionRecordingStore.start(c)
                        result.success(VisionRecordingStore.read(c).toString())
                    }
                    "cancel" -> {VisionRecordingStore.cancel(c,call.argument<String>("key")!!);result.success(VisionRecordingStore.read(c).toString())}
                    "delete" -> {VisionRecordingStore.delete(c,call.argument<String>("key")!!);result.success(VisionRecordingStore.read(c).toString())}
                    "limits" -> {VisionRecordingStore.limits(c,call.argument<Int>("total") ?: 2,call.argument<Int>("provider") ?: 1,call.argument<String>("providerLimits"));result.success(null)}
                    "exact" -> {VisionRecordingStore.arm(c);result.success(VisionRecordingStore.exact(c))}
                    "alarmSettings" -> {
                        if(Build.VERSION.SDK_INT>=31&&!VisionRecordingStore.exact(c)) context.startActivity(Intent(Settings.ACTION_REQUEST_SCHEDULE_EXACT_ALARM, Uri.parse("package:"+c.packageName)))
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            } catch(e:Exception){result.error("REC",e.message ?: "Recording operation failed",null)}
        }
    }
}

class VisionRecordingService : Service() {
    private val handler=Handler(Looper.getMainLooper())
    private val workers=Executors.newFixedThreadPool(4)
    private val repairWorker=Executors.newSingleThreadExecutor()
    @Volatile private var repairingKey:String?=null
    private fun queueRepair(key:String,job:JSONObject){
        if(repairingKey!=null||VisionTsRepair.isBusy())return
        repairingKey=key
        repairWorker.execute{
            android.os.Process.setThreadPriority(android.os.Process.THREAD_PRIORITY_BACKGROUND)
            var lastUpdate=0L
            try{
                if(VisionRecordingStore.read(this).optJSONObject(key)?.optString("tsRepairState")!="queued")return@execute
                VisionRecordingStore.patch(this,key){it.put("tsRepairState","running");it.put("tsRepairPercent",0)}
                val report=VisionTsRepair.repair(this,job,key,{active.isNotEmpty()&&!destroyed}){bytes,total->
                    if(destroyed||VisionRecordingStore.read(this).optJSONObject(key)?.optString("tsRepairState")=="cancelled")VisionTsRepair.cancelAutomatic(key)
                    val now=android.os.SystemClock.elapsedRealtime()
                    if(now-lastUpdate>=3000){
                        lastUpdate=now
                        VisionRecordingStore.patch(this,key){if(it.optString("tsRepairState")=="running")it.put("tsRepairPercent",(bytes*100/total).toInt())}
                    }
                }
                VisionRecordingStore.patch(this,key){if(it.optString("tsRepairState")=="running"){it.put("tsRepairState","ready");it.put("tsRepairPercent",100)}}
                VisionRecordingStore.event(this,"Automatic TS repair finished job="+key.hashCode()+" "+report.substringBefore("\n"))
                try{
                    val nm=getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
                    val channel="vision_ts_repair"
                    if(Build.VERSION.SDK_INT>=26)nm.createNotificationChannel(NotificationChannel(channel,"Reparación de grabaciones",NotificationManager.IMPORTANCE_LOW))
                    val builder=if(Build.VERSION.SDK_INT>=26)Notification.Builder(this,channel) else Notification.Builder(this)
                    nm.notify(4318,builder.setSmallIcon(android.R.drawable.ic_media_play).setContentTitle("Plezy Vision").setContentText("Índice temporal reparado").setAutoCancel(true).build())
                }catch(_:Exception){}
            }catch(e:Exception){
                VisionRecordingStore.patch(this,key){if(it.optString("tsRepairState")=="running")it.put("tsRepairState",if(destroyed)"queued" else "error")}
                VisionRecordingStore.event(this,"Automatic TS repair not completed job="+key.hashCode()+" "+e.javaClass.simpleName)
            }finally{repairingKey=null}
        }
    }
    private val deadlines=Executors.newScheduledThreadPool(1)
    private val active=ConcurrentHashMap<String,Capture>()
    private var wake:PowerManager.WakeLock?=null
    @Volatile private var destroyed=false
    private val closers=Executors.newCachedThreadPool()
    private val ioLock=Any()
    private val sourceLock=Any()
    private var lastHeartbeat=0L
    private class Capture(val job:JSONObject) {
        @Volatile var connection:HttpURLConnection?=null
        @Volatile var stopped=false
        @Volatile var completed=false
        val closing=AtomicBoolean(false)
        @Volatile var stopAt=0L
        @Volatile var bytesWritten=0L
        @Volatile var phase="starting"
        @Volatile var gap=false
        val tsDetector=VisionTsRepair.Detector()
        fun stop(end:Boolean,closers:java.util.concurrent.ExecutorService){if(end)completed=true else stopped=true;if(closing.compareAndSet(false,true)){stopAt=System.currentTimeMillis();try{closers.execute{try{connection?.disconnect()}catch(_:Exception){}}}catch(_:Exception){}}}
    }
    override fun onBind(intent:Intent?):IBinder?=null
    override fun onCreate(){
        super.onCreate()
        VisionRecordingStore.running=true
        VisionRecordingStore.reconcile(this)
        for((key,j) in VisionRecordingStore.entries(VisionRecordingStore.read(this)))if(j.optString("tsRepairState")=="running")VisionRecordingStore.patch(this,key){it.put("tsRepairState","queued")}
        VisionRecordingStore.event(this,"Service created")
    }
    private fun notification():Notification {
        val nm=getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        val id="vision_rec"
        if(Build.VERSION.SDK_INT>=26) nm.createNotificationChannel(NotificationChannel(id,"Grabaciones IPTV",NotificationManager.IMPORTANCE_LOW))
        val builder=if(Build.VERSION.SDK_INT>=26)Notification.Builder(this,id) else Notification.Builder(this)
        return builder.setSmallIcon(android.R.drawable.ic_media_play).setContentTitle("Plezy Vision").setContentText("Grabación IPTV en segundo plano").setOngoing(true).setOnlyAlertOnce(true).build()
    }
    override fun onStartCommand(intent:Intent?,flags:Int,startId:Int):Int{
        startForeground(4317,notification())
        VisionRecordingStore.event(this,"Service foreground")
        if(wake?.isHeld!=true) {
            wake=(getSystemService(Context.POWER_SERVICE) as PowerManager).newWakeLock(PowerManager.PARTIAL_WAKE_LOCK,"PlezyVision:Recording").apply { setReferenceCounted(false);acquire() }
        }
        handler.removeCallbacks(tick);handler.post(tick)
        return START_STICKY
    }
    private val tick=object:Runnable {
        override fun run(){
            if(destroyed)return
            try {
                val now=System.currentTimeMillis()
                val all=VisionRecordingStore.entries(VisionRecordingStore.reconcile(this@VisionRecordingService))
                if(active.isNotEmpty()&&now-lastHeartbeat>=60000){
                    lastHeartbeat=now
                    val pm=getSystemService(Context.POWER_SERVICE) as PowerManager
                    for((id,c) in active)VisionRecordingStore.event(this@VisionRecordingService,"Heartbeat job="+id.hashCode()+" bytes="+c.bytesWritten+" phase="+c.phase+" wake="+(wake?.isHeld==true)+" interactive="+pm.isInteractive+" idle="+(Build.VERSION.SDK_INT>=23&&pm.isDeviceIdleMode))
                }
                for((key,job) in all){
                    val state=job.optString("state")
                    val running=active[key]
                    if(running!=null){
                        if(state=="stopping")running.stop(false,closers)
                        else if(now>=job.optLong("stop"))running.stop(true,closers)
                        if(running.stopAt>0&&now-running.stopAt>45000){VisionRecordingStore.event(this@VisionRecordingService,"Capture stop timeout; waiting for worker");running.stopAt=now}
                        continue
                    }
                    if(state!="scheduled")continue
                    if(now>=job.optLong("stop")){VisionRecordingStore.patch(this@VisionRecordingService,key){it.put("state","missed")};continue}
                    if(now<job.optLong("start"))continue
                    if(active.size>=VisionRecordingStore.total(this@VisionRecordingService))continue
                    val chosen=synchronized(sourceLock){VisionRecordingStore.preferredCandidates(this@VisionRecordingService,job).firstOrNull{candidate->sourceAvailable(candidate,null)}}?:continue
                    for(field in listOf("url","sourceId","sourceLabel"))job.put(field,chosen.optString(field))
                    val disk=VisionRecordingStore.directory(this@VisionRecordingService).let{if(it.exists())it else filesDir}
                    if(job.optString("storage")!="smb"&&disk.usableSpace<=VisionRecordingStore.RESERVE){VisionRecordingStore.patch(this@VisionRecordingService,key){it.put("state","failed");it.put("reason","Espacio insuficiente (reserva 500 MB)")};VisionRecordingStore.event(this@VisionRecordingService,"Low storage before capture");continue}
                    val capture=Capture(job)
                    VisionRecordingStore.owned.add(key)
                    synchronized(sourceLock){active[key]=capture}
                    VisionRecordingStore.patch(this@VisionRecordingService,key){it.put("state","recording");if(!it.has("captureStart"))it.put("captureStart",now);it.put("writing",false);for(field in listOf("url","sourceId","sourceLabel"))it.put(field,job.optString(field))}
                    VisionRecordingStore.event(this@VisionRecordingService,"Capture scheduled to worker job="+key.hashCode()+" storage="+job.optString("storage")+" end="+job.optLong("stop"))
                    workers.execute{record(key,capture)}
                }
                if(active.isEmpty()&&repairingKey==null&&VisionRecordingStore.autoRepair(this@VisionRecordingService)){
                    val next=VisionRecordingStore.entries(VisionRecordingStore.read(this@VisionRecordingService)).firstOrNull{(_,j)->j.optString("tsRepairState")=="queued"&&j.optString("state") !in listOf("scheduled","recording","stopping")}
                    if(next!=null){
                        queueRepair(next.first,next.second)
                        handler.postDelayed(this,1000)
                        return
                    }
                }
                if(active.isEmpty()&&repairingKey==null){
                    VisionRecordingStore.event(this@VisionRecordingService,"Service idle")
                    VisionRecordingStore.arm(this@VisionRecordingService)
                    stopSelf()
                    return
                }
            } catch(e:Exception){Log.e("VisionREC","Scheduler error",e)}
            handler.postDelayed(this,1000)
        }
    }
    private fun sourceAvailable(candidate:JSONObject,exclude:Capture?):Boolean =
        active.values.filter{it!==exclude&&VisionRecordingStore.provider(it.job)==VisionRecordingStore.provider(candidate)}
            .map{it.job.optString("url")}.filter{it!=candidate.optString("url")}.distinct().size<VisionRecordingStore.providerLimit(this,candidate)

    private fun continuing(c:Capture,end:Long)=!destroyed&&!c.stopped&&!c.completed&&System.currentTimeMillis()<end

    private fun pauseRetry(c:Capture,end:Long,seconds:Int){
        val until=android.os.SystemClock.elapsedRealtime()+seconds*1000L
        while(continuing(c,end)&&android.os.SystemClock.elapsedRealtime()<until)Thread.sleep(250)
    }

    // Only complete TS packets reach the writer, including after a reconnect.
    private fun copyAttempt(c:Capture,end:Long,write:(ByteArray,Int)->Unit){
        val connection=(URL(VisionStreamHub.urlFor(c.job.getString("url"),recording=true)).openConnection() as HttpURLConnection).apply{
            connectTimeout=12000;readTimeout=20000;instanceFollowRedirects=true
        }
        c.connection=connection
        try{
            if(!continuing(c,end))return
            if(connection.responseCode!=200)throw IOException("HTTP "+connection.responseCode)
            val type=connection.contentType?.lowercase()?:""
            if(listOf("mpegurl","dash","html","json").any{type.contains(it)})throw IOException("Unsupported stream")
            connection.inputStream.use{input->
                val buffer=ByteArray(188*348)
                var pending=0
                var validated=false
                while(continuing(c,end)){
                    c.phase="reading"
                    val n=input.read(buffer,pending,buffer.size-pending)
                    if(n<0)throw IOException("Stream ended")
                    if(n==0)continue
                    pending+=n
                    if(!validated){
                        if(pending<377)continue
                        if(listOf(0,188,376).any{(buffer[it].toInt() and 255)!=0x47})throw IOException("Not MPEG-TS")
                        validated=true
                    }
                    val aligned=pending/188*188
                    if(aligned>0&&continuing(c,end)){
                        c.phase="writing"
                        write(buffer,aligned)
                        c.tsDetector.observe(buffer,aligned)
                        pending-=aligned
                        if(pending>0)System.arraycopy(buffer,aligned,buffer,0,pending)
                    }
                }
            }
        }finally{try{connection.disconnect()}catch(_:Exception){};c.connection=null}
    }

    private fun selectSource(key:String,c:Capture,advance:Boolean):Boolean=synchronized(sourceLock){
        val candidates=VisionRecordingStore.preferredCandidates(this,c.job)
        val current=candidates.indexOfFirst{it.optString("url")==c.job.optString("url")}.coerceAtLeast(0)
        val first=if(advance)1 else 0
        val selected=(first until first+candidates.size).map{candidates[(current+it)%candidates.size]}.firstOrNull{sourceAvailable(it,c)}?:return@synchronized false
        for(field in listOf("url","sourceId","sourceLabel"))c.job.put(field,selected.optString(field))
        VisionRecordingStore.patch(this,key){for(field in listOf("url","sourceId","sourceLabel"))it.put(field,c.job.optString(field))}
        true
    }

    private fun captureWithRetries(key:String,c:Capture,end:Long,attempt:()->Unit){
        var failures=0
        var advance=false
        while(continuing(c,end)){
            if(!selectSource(key,c,advance)){c.phase="waiting provider slot";pauseRetry(c,end,5);continue}
            val before=c.bytesWritten
            try{
                c.phase="connecting"
                attempt()
                if(continuing(c,end))throw IOException("Stream ended")
                return
            }catch(e:Exception){
                if(!continuing(c,end))return
                if(e.message=="Low storage"||e.message?.contains("ENOSPC")==true)throw e
                c.gap=true
                failures=if(c.bytesWritten>before)1 else failures+1
                advance=c.phase=="reading"||c.phase=="connecting"
                c.phase="retry"
                VisionRecordingStore.patch(this,key){it.put("writing",false);it.put("bytes",c.bytesWritten);it.put("hadGap",true)}
                VisionRecordingStore.event(this,"Retry job="+key.hashCode()+" attempt="+failures+" bytes="+c.bytesWritten+" "+recordingFailureDetails(e))
                pauseRetry(c,end,minOf(30,2*failures))
            }
        }
    }

    private fun record(key:String,capture:Capture){
        val j=capture.job
        if(j.optString("storage")=="smb"){recordSmb(key,capture);return}
        var partial:File?=null
        var failure=false
        var reason=""
        var lastSpaceCheck=0L
        var lastUpdate=0L
        val end=j.optLong("stop")
        val timeout=deadlines.schedule({capture.stop(true,closers)},maxOf(1,end-System.currentTimeMillis()),TimeUnit.MILLISECONDS)
        try{
            val dir=VisionRecordingStore.directory(this)
            check(dir.exists()||dir.mkdirs())
            val name=j.optString("title").replace(Regex("[^a-zA-Z0-9 _-]"),"_").take(90).ifBlank{"Programa"}
            val saved=j.optString("partial")
            val file=if(saved.isNotEmpty())File(saved).canonicalFile.also{check(it.parentFile==dir.canonicalFile&&it.name.endsWith(".ts.part"))} else File(dir,"${System.currentTimeMillis()}_${UUID.randomUUID()}_${name}.ts.part")
            partial=file
            capture.gap=j.optBoolean("hadGap")
            VisionRecordingStore.patch(this,key){it.put("partial",file.path)}
            RandomAccessFile(file,"rw").use{out->
                val aligned=out.length()/188*188
                out.setLength(aligned);out.seek(aligned);capture.bytesWritten=aligned
                captureWithRetries(key,capture,end){
                    copyAttempt(capture,end){buffer,count->
                        synchronized(ioLock){
                            val now=android.os.SystemClock.elapsedRealtime()
                            if(now-lastSpaceCheck>=500){lastSpaceCheck=now;if(dir.usableSpace<=VisionRecordingStore.RESERVE+4*1024*1024)throw IOException("Low storage")}
                            // Rewriting the same offset after a failed write avoids duplicating a packet.
                            out.seek(capture.bytesWritten);out.write(buffer,0,count)
                            capture.bytesWritten+=count
                        }
                        val now=android.os.SystemClock.elapsedRealtime()
                        if(now-lastUpdate>=3000){lastUpdate=now;VisionRecordingStore.patch(this,key){it.put("writing",true);it.put("bytes",capture.bytesWritten)}}
                    }
                }
                out.setLength(capture.bytesWritten)
            }
        }catch(e:Exception){failure=true;reason=if(e.message=="Low storage"||e.message?.contains("ENOSPC")==true)"Espacio insuficiente (reserva 500 MB)" else "Error de captura: "+e.javaClass.simpleName;VisionRecordingStore.event(this,recordingFailureDetails(e))}
        finally{
            timeout.cancel(false)
            val bytes=capture.bytesWritten
            val f=partial
            var finalPath:String?=null
            val resume=destroyed&&!capture.stopped&&System.currentTimeMillis()<end
            if(!resume){
                if(f!=null&&bytes>0){val target=File(f.path.removeSuffix(".part"));if(f.renameTo(target))finalPath=target.path else failure=true}
                else f?.delete()
            }
            try{VisionRecordingStore.patch(this,key){
                it.put("writing",false);it.put("captureEnd",System.currentTimeMillis());it.put("bytes",bytes)
                if(finalPath!=null){it.put("path",finalPath);it.remove("partial")}
                val jumps=it.optInt("tsClockJumps")+capture.tsDetector.jumps
                it.put("tsClockJumps",jumps)
                if(!resume&&finalPath!=null&&jumps>0&&VisionRecordingStore.autoRepair(this))it.put("tsRepairState","queued")
                it.put("state",when{resume->"scheduled";capture.stopped->"stopped";bytes==0L->"failed";failure||capture.gap->"interrupted";capture.completed||System.currentTimeMillis()>=end->"completed";else->"interrupted"})
                if(reason.isNotEmpty())it.put("reason",reason) else if(capture.gap)it.put("reason","Grabación recuperada tras interrupciones")
                if(resume)it.put("hadGap",true)
            }}catch(e:Exception){VisionRecordingStore.event(this,"Final state write failed: "+e.javaClass.simpleName)}finally{VisionRecordingStore.owned.remove(key);active.remove(key)}
            VisionRecordingStore.event(this,"Capture ended job="+key.hashCode()+" bytes="+bytes+" failure="+failure+" gap="+capture.gap)
            if(!destroyed)handler.post { if(!destroyed){handler.removeCallbacks(tick);handler.post(tick)} } else VisionRecordingStore.arm(this)
        }
    }
    // Preserve cause and suppressed exceptions without logging stream URLs or credentials.
    private fun recordingFailureDetails(error:Throwable):String{
        val seen=mutableSetOf<Throwable>()
        val parts=mutableListOf<String>()
        fun visit(e:Throwable,label:String){
            if(parts.size>=8||!seen.add(e))return
            val status=if(e is com.hierynomus.mssmb2.SMBApiException)" NTSTATUS=0x"+java.lang.Long.toHexString(e.statusCode) else ""
            val hint=e.message.orEmpty().let{msg->
                listOf("Stream ended","Short stream","Not MPEG-TS","Unsupported stream","Low storage","timed out","Connection reset","Broken pipe","Connection refused").filter{msg.contains(it,ignoreCase=true)}.joinToString(",")
            }
            val http=Regex("^HTTP [0-9]{3}$").find(e.message.orEmpty())?.value.orEmpty()
            parts.add(label+e.javaClass.name+status+" "+hint+" "+http+" at "+e.stackTrace.take(3).joinToString(" | "))
            e.cause?.let{visit(it,"cause: ")}
            e.suppressed.forEach{visit(it,"suppressed: ")}
        }
        visit(error,"")
        return parts.joinToString(" <- ")
    }
    // Separate network writer: no intermediate video file on the Fire TV.
    private fun recordSmb(key:String,capture:Capture){
        val j=capture.job
        val end=j.optLong("stop")
        var failure=false
        var reason=""
        var partName=j.optString("smbPartial")
        var finalName=""
        var published=false
        var lastUpdate=0L
        val timeout=deadlines.schedule({capture.stop(true,closers)},maxOf(1,end-System.currentTimeMillis()),TimeUnit.MILLISECONDS)
        try{
            val targetJson=j.getJSONObject("smbTarget")
            val target=targetJson.keys().asSequence().associateWith{targetJson.getString(it)}
            fun clean(value:String,limit:Int)=java.text.Normalizer.normalize(value,java.text.Normalizer.Form.NFD)
                .replace(Regex("\\p{M}+"),"").replace(Regex("[^a-zA-Z0-9 _-]"),"_").trim().take(limit)
            if(partName.isEmpty()){
                val name=clean(j.optString("title"),85).ifBlank{"Programa"}
                val channel=clean(j.optString("name"),30).ifBlank{"TV"}
                val stamp=java.text.SimpleDateFormat("yyyy-MM-dd_HH-mm-ss",java.util.Locale.US).format(java.util.Date())
                partName="${stamp}_${channel}_${name}_${UUID.randomUUID().toString().take(6)}.ts.part"
            }
            finalName=partName.removeSuffix(".part")
            capture.gap=j.optBoolean("hadGap")
            capture.bytesWritten=j.optLong("bytes")
            VisionRecordingStore.patch(this,key){it.put("smbPartial",partName)}
            captureWithRetries(key,capture,end){
                capture.phase="SMB connection"
                VisionSmbChannel.withRecordingShare(this,target){disk,dir->
                    VisionSmbChannel.prepareRecordingFolder(disk,dir)
                    if(disk.shareInformation.freeSpace<=VisionRecordingStore.RESERVE)throw IOException("Low storage")
                    val partial=VisionSmbChannel.recordingPath(dir,partName)
                    val existed=disk.fileExists(partial)
                    if(!existed&&capture.bytesWritten>0)throw IOException("Missing SMB partial")
                    disk.openFile(partial,EnumSet.of(AccessMask.GENERIC_WRITE),null,SMB2ShareAccess.ALL,if(existed)SMB2CreateDisposition.FILE_OPEN else SMB2CreateDisposition.FILE_CREATE,null).use{file->
                        val size=if(existed)disk.getFileInformation(partial).standardInformation.endOfFile else 0L
                        val aligned=size/188*188
                        if(size!=aligned)file.setLength(aligned)
                        capture.bytesWritten=aligned
                        copyAttempt(capture,end){buffer,count->
                            capture.phase="SMB write"
                            val written=file.write(buffer,capture.bytesWritten,0,count)
                            if(written!=count.toLong())throw IOException("Short SMB write")
                            capture.bytesWritten+=written
                            val now=android.os.SystemClock.elapsedRealtime()
                            if(now-lastUpdate>=3000){
                                lastUpdate=now
                                if(disk.shareInformation.freeSpace<=VisionRecordingStore.RESERVE)throw IOException("Low storage")
                                VisionRecordingStore.patch(this,key){it.put("writing",true);it.put("bytes",capture.bytesWritten)}
                            }
                        }
                    }
                }
            }
            if(!destroyed||capture.stopped||System.currentTimeMillis()>=end){
                // Finalization is independent of the last streaming connection.
                VisionSmbChannel.withRecordingShare(this,target){disk,dir->
                    val partial=VisionSmbChannel.recordingPath(dir,partName)
                    val finished=VisionSmbChannel.recordingPath(dir,finalName)
                    if(disk.fileExists(partial)){
                        val size=disk.getFileInformation(partial).standardInformation.endOfFile
                        capture.bytesWritten=size/188*188
                        if(capture.bytesWritten>=376){
                            disk.openFile(partial,EnumSet.of(AccessMask.GENERIC_WRITE,AccessMask.DELETE),null,SMB2ShareAccess.ALL,SMB2CreateDisposition.FILE_OPEN,null).use{
                                if(size!=capture.bytesWritten)it.setLength(capture.bytesWritten)
                                it.rename(finished,false)
                            }
                            published=true
                        }else disk.rm(partial)
                    }else if(disk.fileExists(finished)){capture.bytesWritten=disk.getFileInformation(finished).standardInformation.endOfFile;published=true}
                    if(published){
                        VisionRecordingStore.patch(this,key){it.put("smbFile",finalName);it.remove("smbPartial");it.put("bytes",capture.bytesWritten)}
                        val meta=JSONObject(j.toString()).put("bytes",capture.bytesWritten).put("captureEnd",System.currentTimeMillis())
                            .put("captureStart",j.optLong("captureStart",j.optLong("start")))
                            .put("state",if(capture.stopped)"stopped" else if(capture.gap)"interrupted" else "completed")
                        try{VisionSmbChannel.publishRecording(disk,dir,finalName,meta)}catch(e:Exception){VisionRecordingStore.event(this,"SMB metadata publication failed: "+recordingFailureDetails(e))}
                    }
                }
            }
        }catch(e:Exception){
            failure=true
            reason=if(e.message=="Low storage")"Espacio insuficiente en SMB (reserva 500 MB)" else "Error de "+capture.phase+": "+e.javaClass.simpleName
            VisionRecordingStore.event(this,reason+" "+recordingFailureDetails(e))
        }finally{
            timeout.cancel(false)
            val resume=destroyed&&!capture.stopped&&System.currentTimeMillis()<end
            try{VisionRecordingStore.patch(this,key){
                it.put("writing",false);it.put("captureEnd",System.currentTimeMillis());it.put("bytes",capture.bytesWritten)
                it.put("state",when{resume->"scheduled";capture.stopped->"stopped";capture.bytesWritten==0L->"failed";failure||capture.gap||!published->"interrupted";capture.completed||System.currentTimeMillis()>=end->"completed";else->"interrupted"})
                val jumps=it.optInt("tsClockJumps")+capture.tsDetector.jumps
                it.put("tsClockJumps",jumps)
                if(!resume&&published&&jumps>0&&VisionRecordingStore.autoRepair(this))it.put("tsRepairState","queued")
                if(reason.isNotEmpty())it.put("reason",reason) else if(capture.gap)it.put("reason","Grabación recuperada tras interrupciones")
                if(resume)it.put("hadGap",true)
            }}catch(e:Exception){VisionRecordingStore.event(this,"SMB final state write failed: "+e.javaClass.simpleName)}
            finally{VisionRecordingStore.owned.remove(key);active.remove(key)}
            VisionRecordingStore.event(this,"SMB capture ended job="+key.hashCode()+" bytes="+capture.bytesWritten+" failure="+failure+" gap="+capture.gap)
            if(!destroyed)handler.post{if(!destroyed){handler.removeCallbacks(tick);handler.post(tick)}} else VisionRecordingStore.arm(this)
        }
    }
    override fun onDestroy(){
        destroyed=true;handler.removeCallbacksAndMessages(null)
        active.values.forEach{c->try{closers.execute{try{c.connection?.disconnect()}catch(_:Exception){}}}catch(_:Exception){}}
        repairingKey?.let{VisionTsRepair.cancelAutomatic(it)}
        repairWorker.shutdown();workers.shutdown();deadlines.shutdownNow();closers.shutdown()
        VisionRecordingStore.running=false
        VisionRecordingStore.event(this,"Service destroyed")
        if(wake?.isHeld==true)wake?.release()
        wake=null
        super.onDestroy()
    }
}
