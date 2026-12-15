package com.edde746.plezy

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.Service
import android.database.sqlite.SQLiteDatabase
import android.database.Cursor
import java.net.URLDecoder
import java.text.Normalizer
import android.content.Intent
import android.content.Context
import android.content.BroadcastReceiver
import android.os.Build
import android.os.IBinder
import android.util.Log
import java.net.InetAddress
import java.net.InetSocketAddress
import java.net.ServerSocket
import java.net.Socket
import java.net.SocketTimeoutException
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.ThreadPoolExecutor
import java.util.concurrent.ArrayBlockingQueue
import java.util.concurrent.TimeUnit
import java.util.concurrent.RejectedExecutionException
import java.util.concurrent.ConcurrentHashMap
import java.io.File
import java.security.MessageDigest
import javax.crypto.Mac
import javax.crypto.spec.SecretKeySpec
import org.json.JSONArray
import org.json.JSONObject
import java.util.Locale
import java.util.UUID

/** Temporary connectivity probe only. No recording or catalogue access. */
class VisionRemoteProbeService : Service() {
    companion object {
        @Volatile private var listening = false
        fun status(context:Context):String = if(!enabled(context)) "disabled" else if(listening) "running" else "enabled"
        @Volatile private var live = Pair("",false)
        fun updateLive(url: String, split: Boolean) { live = Pair(url,split) }

        // Bounded, short-lived queue shared by the native service and Flutter.
        private val commandLock = Any()
        private val remoteCommands = java.util.ArrayDeque<JSONObject>()
        fun enqueueRemoteCommand(type:String, channelId:String = ""):JSONObject = synchronized(commandLock) {
            val now = System.currentTimeMillis()
            while (remoteCommands.isNotEmpty() && remoteCommands.peekFirst().optLong("expiresAt") < now) remoteCommands.removeFirst()
            if (remoteCommands.size >= 16) throw IllegalStateException("Cola de órdenes llena")
            val command = JSONObject().put("id", UUID.randomUUID().toString()).put("type", type)
                .put("channelId", channelId).put("createdAt", now).put("expiresAt", now + 30000L)
            remoteCommands.addLast(command)
            JSONObject(command.toString())
        }
        fun nextRemoteCommand():JSONObject? = synchronized(commandLock) {
            val now = System.currentTimeMillis()
            while (remoteCommands.isNotEmpty() && remoteCommands.peekFirst().optLong("expiresAt") < now) remoteCommands.removeFirst()
            remoteCommands.peekFirst()?.let { JSONObject(it.toString()) }
        }
        fun acknowledgeRemoteCommand(id:String):Boolean = synchronized(commandLock) {
            val iterator = remoteCommands.iterator()
            while (iterator.hasNext()) {
                if (iterator.next().optString("id") == id) { iterator.remove(); return@synchronized true }
            }
            false
        }
        private fun prefs(context:Context)=context.getSharedPreferences("vision_remote_native",Context.MODE_PRIVATE)
        fun enabled(context:Context)=prefs(context).getBoolean("enabled",false)
        fun enable(context:Context,secret:String,catalog:String):Boolean {
            if(secret.isBlank()||!File(catalog).isFile)return false
            if(!prefs(context).edit().putString("secret",secret).putString("catalog",catalog).putBoolean("enabled",true).commit())return false
            return resume(context)
        }
        fun disable(context:Context) {
            prefs(context).edit().clear().commit()
            context.stopService(Intent(context,VisionRemoteProbeService::class.java))
        }
        fun resume(context:Context):Boolean {
            if(!enabled(context))return false
            val p=prefs(context)
            if(p.getString("secret","").isNullOrBlank()||!File(p.getString("catalog","").orEmpty()).isFile)return false
            return try {
                val intent=Intent(context,VisionRemoteProbeService::class.java)
                if(Build.VERSION.SDK_INT>=26)context.startForegroundService(intent) else context.startService(intent)
                true
            }catch(e:Exception){Log.w("VisionRemoteProbe","Native Remote start unavailable",e);false}
        }
    }
    private data class PlaybackLease(val id:String,val url:String,val source:String,val until:Long)
    private var playbackLease:PlaybackLease?=null
    private val recordingWrites = Any()
    private val running = AtomicBoolean(false)
    @Volatile private var listener: ServerSocket? = null
    private var worker: Thread? = null
    private val clients = ThreadPoolExecutor(4,4,0L,TimeUnit.MILLISECONDS,ArrayBlockingQueue<Runnable>(16))
    private val searchBusy = AtomicBoolean(false)
    private val sourceHashes = ConcurrentHashMap<String,String>()
    @Volatile private var secret = ""
    @Volatile private var catalogPath = ""
    private var cachedCatalog: JSONArray? = null
    private var cachedStamp = -1L
    private var cachedPath = ""
    private var cachedSize = -1L
    private var cachedRevision = ""
    @Synchronized private fun catalog(): JSONArray {
        val file = File(catalogPath)
        val stamp = file.lastModified()
        val size = file.length()
        if (cachedCatalog == null || cachedPath != catalogPath || cachedStamp != stamp || cachedSize != size) {
            cachedCatalog = JSONArray(file.readText(Charsets.UTF_8))
            cachedPath = catalogPath
            cachedStamp = stamp
            cachedSize = size
            cachedRevision = java.util.UUID.randomUUID().toString()
        }
        return cachedCatalog!!
    }
    private fun publicChannel(c: JSONObject): JSONObject = JSONObject(c.toString()).apply { remove("epgKey"); remove("recordUrl"); remove("favoriteId"); remove("playManifest"); remove("playDrm"); remove("recordCandidates"); remove("playSources"); remove("playPrimary"); remove("failover"); remove("failoverSeconds"); remove("failoverNotice") }
    private fun queryParam(target: String, key: String): String =
        target.substringAfter('?', "").split('&').firstOrNull { it.substringBefore('=') == key }
            ?.substringAfter('=', "")?.let { URLDecoder.decode(it, "UTF-8") } ?: ""
    private fun epgKey(c: JSONObject): Pair<String,String>? {
        return try {
            val a = JSONArray(c.optString("epgKey"))
            val source = a.getString(0)
            val id = a.getString(1)
            if (source.isEmpty() || id.isEmpty()) null else {
                val hash = sourceHashes.computeIfAbsent(source) { key ->
                    MessageDigest.getInstance("SHA-256").digest(key.toByteArray(Charsets.UTF_8))
                        .joinToString("") { "%02x".format(it.toInt() and 255) }
                }
                Pair(hash,id)
            }
        } catch (_: Exception) { null }
    }
    private val colorTags = Regex("""\[COLOR\s+[^\]]+\]|\[/COLOR\]""", RegexOption.IGNORE_CASE)
    private fun plain(s: String) = colorTags.replace(s, "")
    private val marks = Regex("\\p{M}+")
    private fun normalized(s: String) = Normalizer.normalize(plain(s).lowercase(Locale.ROOT).replace("ñ", "\u0001"), Normalizer.Form.NFD)
        .replace(marks, "").replace("\u0001", "ñ")
    private fun programme(row: Cursor, c: JSONObject): JSONObject {
        val rawTitle = row.getString(3) ?: ""
        var title = rawTitle
        var episode = ""
        val blocks = Regex("""\[COLOR\s+(tomato|goldenrod)\]([^\[]*)\[/COLOR\]""", RegexOption.IGNORE_CASE)
        for (block in blocks.findAll(rawTitle)) {
            val prefix = rawTitle.substring(0, block.range.first).trimEnd()
            val token = block.groupValues[2].trim()
            val numbered = Regex("""^(?:T\s*\d+|E\s*\d+|S\s*\d+|Temporada\s+\d+|Episodio\s+\d+|Cap[ií]tulo\s+\d+)""", RegexOption.IGNORE_CASE).containsMatchIn(token)
            val suffix = rawTitle.substring(block.range.first).trim()
            if (prefix.isNotEmpty() && (block.groupValues[1].equals("goldenrod",true)||numbered) &&
                Regex("""\[COLOR\s+[^\]]+\][^\[]*\[/COLOR\]""",RegexOption.IGNORE_CASE).replace(suffix,"").trim().isEmpty()) {
                title = prefix
                episode = suffix
                break
            }
        }
        val desc = listOf(episode,row.getString(4) ?: "").filter { it.isNotEmpty() }.joinToString("\n")
        return JSONObject().put("channel",c.optString("id")).put("name",c.optString("name"))
            .put("logo",c.optString("logo")).put("source",c.optString("source")).put("group",c.optString("group"))
            .put("start",row.getLong(1)).put("stop",row.getLong(2)).put("title",plain(title))
            .put("coloredTitle",title).put("description",plain(desc)).put("coloredDescription",desc)
            .put("poster",row.getString(5) ?: "").put("subtitle",row.getString(6) ?: "")
            .put("year",if(row.isNull(7)) JSONObject.NULL else row.getInt(7)).put("episode",episode)
            .put("recordable",c.optBoolean("recordable"))
    }
    private fun readGuide(target: String, search: Boolean): JSONObject {
        val catalog = catalog()
        val bySource = linkedMapOf<String,MutableMap<String,JSONObject>>()
        val channel = queryParam(target,"channel")
        val terms = normalized(queryParam(target,"q").trim()).split(Regex("\\s+")).filter { it.isNotEmpty() }
        for (i in 0 until catalog.length()) {
            val c = catalog.getJSONObject(i)
            if (!search && c.optString("id") != channel) continue
            val key = epgKey(c) ?: continue
            bySource.getOrPut(key.first) { linkedMapOf() }.putIfAbsent(key.second,c)
        }
        val result = mutableListOf<JSONObject>()
        val now = System.currentTimeMillis()
        for ((hash, channels) in bySource) {
            val file = File(cacheDir,"vision_epg_$hash.sqlite")
            if (!file.isFile) continue
            SQLiteDatabase.openDatabase(file.path,null,SQLiteDatabase.OPEN_READONLY).use { db ->
                val columns = mutableSetOf<String>()
                db.rawQuery("PRAGMA table_info(programmes)",null).use { rows -> while(rows.moveToNext()) columns.add(rows.getString(1)) }
                val subtitle = if ("subtitle" in columns) "subtitle" else "''"
                val year = if ("year" in columns) "year" else "NULL"
                val where = if(search) "stop>?" else "stop>? AND channel=?"
                val args = if(search) arrayOf(now.toString()) else arrayOf(now.toString(),channels.keys.first())
                val limit = if(search) "" else " LIMIT 100"
                val projection = if(search) "channel,start,stop,title,rowid" else "channel,start,stop,title,description,poster,$subtitle,$year"
                db.rawQuery("SELECT $projection FROM programmes WHERE $where ORDER BY start$limit",args).use { rows ->
                    var count = 0
                    while(rows.moveToNext()) {
                        val c = channels[rows.getString(0)] ?: continue
                        if(search && !terms.all { normalized(rows.getString(3) ?: "").contains(it) }) continue
                        if(search) {
                            db.rawQuery("SELECT channel,start,stop,title,description,poster,$subtitle,$year FROM programmes WHERE rowid=?",arrayOf(rows.getLong(4).toString())).use { detail ->
                                if(detail.moveToFirst()) result.add(programme(detail,c))
                            }
                        } else result.add(programme(rows,c))
                        if(++count >= if(search) 300 else 100) break
                    }
                }
            }
        }
        val items = JSONArray()
        result.sortedBy { it.getLong("start") }.take(if(search) 300 else 100).forEach { items.put(it) }
        return JSONObject().put("items",items)
    }


    private class RemoteError(val status:Int, message:String):Exception(message)
    private fun fail(status:Int,message:String):Nothing = throw RemoteError(status,message)
    private fun records():JSONObject {
        val items=JSONArray()
        for((id,j) in VisionRecordingStore.entries(VisionRecordingStore.reconcile(this))) {
            val item=JSONObject().put("id",id)
            for(key in listOf("title","name","state","start","stop","bytes","storage","programmeStart","programmeStop","sourceLabel","poster","coloredTitle","description","year","subtitle")) item.put(key,j.opt(key)?:JSONObject.NULL)
            try {
                val favorite=JSONArray(j.getString("programmeId")).getString(0)
                val hash=MessageDigest.getInstance("SHA-256").digest(favorite.toByteArray(Charsets.UTF_8)).joinToString(""){"%02x".format(it.toInt() and 255)}
                item.put("channel",hash)
            } catch(_:Exception){item.put("channel",JSONObject.NULL)}
            items.put(item)
        }
        return JSONObject().put("items",items)
    }
    private fun scheduleRemote(data:JSONObject):JSONObject {
        val id=data.optString("channel")
        val start=data.optLong("start",-1)
        val stop=data.optLong("stop",-1)
        val all=catalog()
        val c=(0 until all.length()).asSequence().map{all.getJSONObject(it)}.firstOrNull{it.optString("id")==id}
            ?: fail(404,"Canal no encontrado")
        if(!c.optBoolean("recordable")||c.optString("recordUrl").isEmpty()||c.optString("favoriteId").isEmpty())fail(400,"Canal no compatible")
        if(stop<=System.currentTimeMillis()||start>=stop)fail(400,"Programa no disponible")
        val key=epgKey(c)?:fail(404,"Programa no disponible")
        val file=File(cacheDir,"vision_epg_"+key.first+".sqlite")
        if(!file.isFile)fail(404,"EPG no disponible")
        val p=SQLiteDatabase.openDatabase(file.path,null,SQLiteDatabase.OPEN_READONLY).use{db->
            val columns=mutableSetOf<String>()
            db.rawQuery("PRAGMA table_info(programmes)",null).use{rows->while(rows.moveToNext())columns.add(rows.getString(1))}
            val subtitle=if("subtitle" in columns)"subtitle" else "''"
            val year=if("year" in columns)"year" else "NULL"
            db.rawQuery("SELECT channel,start,stop,title,description,poster,$subtitle,$year FROM programmes WHERE channel=? AND start=? AND stop=? LIMIT 1",arrayOf(key.second,start.toString(),stop.toString())).use{row->
                if(!row.moveToFirst())fail(404,"Programa no disponible")
                programme(row,c)
            }
        }
        // Flutter SharedPreferences legacy plugin uses this file and prefix.
        val prefs=getSharedPreferences("FlutterSharedPreferences",MODE_PRIVATE)
        val before=prefs.getLong("flutter.vision_rec_before",0L).coerceIn(0,1440)
        val after=prefs.getLong("flutter.vision_rec_after",0L).coerceIn(0,1440)
        val base=JSONArray().put(c.getString("favoriteId")).put(start).toString()
        val job=JSONObject().put("programmeId",base).put("programmeStart",start).put("programmeStop",stop)
            .put("start",start-before*60000).put("stop",stop+after*60000).put("state","scheduled")
            .put("url",c.getString("recordUrl")).put("sourceId",c.optString("sourceId"))
            .put("name",c.optString("name")).put("logo",c.optString("logo")).put("displayLogo",c.optString("logo"))
            .put("sourceLabel","Fuente: "+c.optString("source")+" / "+c.optString("group"))
            .put("storage",if(prefs.getBoolean("flutter.vision_rec_use_smb",false))"smb" else "local")
        if(job.optLong("start")>System.currentTimeMillis())c.optJSONArray("recordCandidates")?.let{job.put("captureCandidates",it)}
        for(field in listOf("title","coloredTitle","poster","subtitle","year"))job.put(field,p.opt(field)?:JSONObject.NULL)
        job.put("description",p.optString("coloredDescription"))
        val jobs=VisionRecordingStore.entries(VisionRecordingStore.reconcile(this))
        if(jobs.any{(_,j)->j.optString("programmeId")==base&&j.optString("state") in listOf("scheduled","recording","stopping")})return JSONObject().put("ok",true).put("already",true)
        if(job.optLong("start")<=System.currentTimeMillis()){
            val (liveUrl,split)=live
            if(liveUrl.isNotEmpty()){
                val liveProvider=android.net.Uri.parse(liveUrl).host?.lowercase(Locale.ROOT)
                if(liveProvider==VisionRecordingStore.provider(job)){
                    val used=jobs.map{it.second}.filter{it.optString("state") in listOf("recording","stopping")&&VisionRecordingStore.provider(it)==liveProvider}.map{it.optString("url")}.toMutableSet()
                    used.add(liveUrl);used.add(job.optString("url"))
                    if(used.size>VisionRecordingStore.providerLimit(this,job)||(!split&&liveUrl==job.optString("url")&&VisionRecordingStore.providerLimit(this,job)==1))fail(409,"Conflicto con la TV en directo; programa desde el Fire TV")
                }
            }
        }
        val mobile=playbackLease?.takeIf{it.until>android.os.SystemClock.elapsedRealtime()}
        if(mobile!=null&&job.optLong("start")<=System.currentTimeMillis()&&VisionRecordingStore.provider(job)==VisionRecordingStore.provider(JSONObject().put("url",mobile.url))){
            val occupied=jobs.map{it.second}.filter{it.optString("state") in listOf("recording","stopping")&&VisionRecordingStore.provider(it)==VisionRecordingStore.provider(job)}.map{it.optString("url")}.toMutableSet()
            val liveUrl=live.first
            if(liveUrl.isNotEmpty()&&VisionRecordingStore.provider(JSONObject().put("url",liveUrl))==VisionRecordingStore.provider(job))occupied.add(liveUrl)
            occupied.add(job.optString("url"))
            if(occupied.size+1>VisionRecordingStore.providerLimit(this,job))fail(409,"Detén la reproducción móvil antes de iniciar la grabación")
        }
        val recordId=JSONArray().put(base).put(System.currentTimeMillis()*1000L).put(UUID.randomUUID().toString()).toString()
        try{VisionRecordingStore.schedule(this,recordId,job)}catch(e:Exception){fail(409,e.message?:"Conflicto de grabaciones")}
        if(job.optLong("start")<=System.currentTimeMillis())VisionRecordingStore.start(this)
        return JSONObject().put("ok",true)
    }
    private fun changeRecording(path:String,data:JSONObject):JSONObject {
        synchronized(recordingWrites){
            if(path=="/v1/schedule")return scheduleRemote(data)
            val id=data.optString("id")
            val job=VisionRecordingStore.reconcile(this).optJSONObject(id)?:fail(404,"Grabación no encontrada")
            val state=job.optString("state")
            if(path=="/v1/cancel"){
                if(state !in listOf("scheduled","recording","stopping"))fail(409,"Grabación no activa")
                VisionRecordingStore.cancel(this,id)
            } else {
                if(state in listOf("scheduled","recording","stopping"))fail(409,"Solo se pueden eliminar grabaciones no activas")
                if(job.optString("storage")=="smb"){
                    val name=job.optString("smbFile").ifEmpty{job.optString("smbPartial")}
                    if(name.isNotEmpty()){
                        val target=job.optJSONObject("smbTarget")?:fail(409,"Destino SMB no disponible")
                        VisionSmbChannel.deleteRecording(this,target.keys().asSequence().associateWith{target.getString(it)},name)
                    }
                }
                VisionRecordingStore.delete(this,id)
                if(VisionRecordingStore.read(this).has(id))fail(409,"No se confirmó la eliminación")
            }
            return JSONObject().put("ok",true)
        }
    }


    private fun playbackAllowed(url:String,source:String):Boolean {
        val job=JSONObject().put("url",url).put("sourceId",source)
        val provider=VisionRecordingStore.provider(job)
        if(provider.isEmpty())return false
        val now=System.currentTimeMillis()
        val limit=VisionRecordingStore.providerLimit(this,job)
        val occupied=VisionRecordingStore.entries(VisionRecordingStore.read(this)).map{it.second}
            .filter{VisionRecordingStore.provider(it)==provider&&(it.optString("state") in listOf("recording","stopping")||(it.optString("state")=="scheduled"&&it.optLong("start")<=now+60000&&it.optLong("stop")>now))}
            .map{it.optString("url")}.toMutableSet()
        val liveUrl=live.first
        if(liveUrl.isNotEmpty()&&VisionRecordingStore.provider(JSONObject().put("url",liveUrl))==provider)occupied.add(liveUrl)
        // The mobile uses a separate upstream connection even for the same URL.
        return occupied.size<limit
    }
    // The same compatibility rules apply to both playback modes. License servers
    // and MediaDrm still enforce authorization; a network license is not an offline license.
    private fun drmSupported(item:JSONObject):Boolean {
        val drm=item.optString("drm").lowercase(Locale.ROOT)
        val local=item.optString("localLicense")
        val license=android.net.Uri.parse(item.optString("licenseUrl"))
        if(!item.optBoolean("protected")&&drm.isEmpty()&&local.isEmpty()&&item.optString("licenseUrl").isEmpty())return true
        if(drm in listOf("clearkey","org.w3.clearkey")&&local.isNotEmpty())return true
        return drm in listOf("clearkey","org.w3.clearkey","widevine","com.widevine.alpha")&&license.scheme in listOf("http","https")&&!license.host.isNullOrEmpty()
    }
    private fun playbackPayload(item:JSONObject):String = JSONObject()
        .put("url",item.optString("url")).put("manifest",item.optString("manifest"))
        .put("drm",item.optString("drm")).put("licenseUrl",item.optString("licenseUrl"))
        .put("localLicense",item.optString("localLicense")).toString()
    private fun playback(path:String,data:JSONObject):JSONObject = synchronized(recordingWrites) {
        val now=android.os.SystemClock.elapsedRealtime()
        val existing=playbackLease?.takeIf{it.until>now}
        playbackLease=existing
        val token=data.optString("lease")
        if(path=="/v1/playback/release"){
            if(existing?.id==token)playbackLease=null
            return@synchronized JSONObject().put("ok",true)
        }
        if(path=="/v1/playback/renew"){
            if(existing==null||existing.id!=token)fail(409,"Sesión de reproducción caducada")
            if(!playbackAllowed(existing.url,existing.source)){playbackLease=null;fail(409,"Conexión reservada para TV o grabaciones")}
            playbackLease=existing.copy(until=now+20000)
            return@synchronized JSONObject().put("ok",true)
        }
        if(existing!=null)fail(409,"Ya hay una reproducción móvil activa")
        val id=data.optString("channel")
        val all=catalog()
        val c=(0 until all.length()).asSequence().map{all.getJSONObject(it)}.firstOrNull{it.optString("id")==id}?:fail(404,"Canal no encontrado")
        if(!c.has("playPrimary"))fail(409,"Reinicia la prueba nativa en el Fire TV para actualizar el catálogo")
        val sources=c.optJSONArray("playSources")?:JSONArray()
        val primary=c.getJSONObject("playPrimary")
        val auto=c.optBoolean("failover",true)
        val requested=data.optString("source")
        val skipped=data.optJSONArray("skip")?:JSONArray()
        val skip=(0 until skipped.length()).map{skipped.optString(it)}.toSet()
        val available=(0 until sources.length()).map{sources.getJSONObject(it)}.ifEmpty{listOf(primary)}
        val candidates=if(requested.isNotEmpty())available.filter{it.optString("id")==requested}
            else if(auto)available else listOf(primary)
        val compatible=candidates.filter{it.optString("id") !in skip&&drmSupported(it)}
        val chosen=compatible.firstOrNull{
            val uri=android.net.Uri.parse(it.optString("url"))
            uri.scheme in listOf("http","https")&&!uri.host.isNullOrEmpty()&&playbackAllowed(it.optString("url"),it.optString("sourceId"))
        }?:fail(409,if(compatible.isEmpty())"No quedan fuentes compatibles o con licencia disponible" else "No hay conexiones libres para el móvil")
        val url=chosen.getString("url")
        val source=chosen.optString("sourceId")
        val lease=UUID.randomUUID().toString()
        val key=MessageDigest.getInstance("SHA-256").digest(("vision-playback-v1:"+secret).toByteArray(Charsets.UTF_8))
        val cipher=javax.crypto.Cipher.getInstance("AES/GCM/NoPadding")
        val iv=ByteArray(12).also{java.security.SecureRandom().nextBytes(it)}
        cipher.init(javax.crypto.Cipher.ENCRYPT_MODE,javax.crypto.spec.SecretKeySpec(key,"AES"),javax.crypto.spec.GCMParameterSpec(128,iv))
        cipher.updateAAD(lease.toByteArray(Charsets.UTF_8))
        val payload=playbackPayload(chosen)
        val encrypted=cipher.doFinal(payload.toByteArray(Charsets.UTF_8))
        playbackLease=PlaybackLease(lease,url,source,now+20000)
        JSONObject().put("lease",lease).put("iv",android.util.Base64.encodeToString(iv,android.util.Base64.NO_WRAP))
            .put("encrypted",android.util.Base64.encodeToString(encrypted,android.util.Base64.NO_WRAP))
            .put("source",chosen.optString("id")).put("sourceLabel",chosen.optString("label")).put("failover",auto)
            .put("timeout",c.optInt("failoverSeconds",10).coerceIn(3,15)).put("notice",c.optBoolean("failoverNotice",true))
            .put("sources",JSONArray(available.map{JSONObject().put("id",it.optString("id")).put("label",it.optString("label"))}))
    }

    // Reuse the authenticated transport and encrypted player envelope for
    // authorized, configured sources. MediaDrm performs the actual license checks.
    private fun offlineChannel(c:JSONObject):JSONObject {
        val result=publicChannel(c)
        val raw=c.optJSONArray("playSources")?:JSONArray()
        val primary=c.optJSONObject("playPrimary")
        val sources=(0 until raw.length()).map{raw.getJSONObject(it)}.ifEmpty{listOfNotNull(primary)}
        val available=JSONArray()
        val key=MessageDigest.getInstance("SHA-256").digest(("vision-playback-v1:"+secret).toByteArray(Charsets.UTF_8))
        for(item in sources){
            if(!drmSupported(item))continue
            val url=item.optString("url")
            val uri=android.net.Uri.parse(url)
            if(uri.scheme !in listOf("http","https")||uri.host.isNullOrEmpty())continue
            val lease=UUID.randomUUID().toString()
            val iv=ByteArray(12).also{java.security.SecureRandom().nextBytes(it)}
            val cipher=javax.crypto.Cipher.getInstance("AES/GCM/NoPadding")
            cipher.init(javax.crypto.Cipher.ENCRYPT_MODE,javax.crypto.spec.SecretKeySpec(key,"AES"),javax.crypto.spec.GCMParameterSpec(128,iv))
            cipher.updateAAD(lease.toByteArray(Charsets.UTF_8))
            val payload=playbackPayload(item)
            available.put(JSONObject().put("lease",lease).put("iv",android.util.Base64.encodeToString(iv,android.util.Base64.NO_WRAP))
                .put("encrypted",android.util.Base64.encodeToString(cipher.doFinal(payload.toByteArray(Charsets.UTF_8)),android.util.Base64.NO_WRAP))
                .put("source",item.optString("id")).put("sourceLabel",item.optString("label")))
        }
        val epg=epgKey(c)
        if(epg!=null){
            val url=try{JSONArray(c.optString("epgKey")).getString(0)}catch(_:Exception){""}
            val uri=android.net.Uri.parse(url)
            if(uri.scheme in listOf("http","https")&&!uri.host.isNullOrEmpty())result.put("epgSource",epg.first).put("epgId",epg.second).put("epgUrl",url)
        }
        return result.put("offlineSources",available).put("offlinePrimary",primary?.optString("id")?:"")
            .put("failover",c.optBoolean("failover",true)).put("timeout",c.optInt("failoverSeconds",10).coerceIn(3,15)).put("notice",c.optBoolean("failoverNotice",true))
    }

    private val nonces = mutableMapOf<String, Long>()
    private fun mac(message: String): String {
        val hmac = Mac.getInstance("HmacSHA256")
        hmac.init(SecretKeySpec(secret.toByteArray(Charsets.UTF_8), "HmacSHA256"))
        return hmac.doFinal(message.toByteArray(Charsets.UTF_8)).joinToString("") { "%02x".format(it.toInt() and 255) }
    }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val config=prefs(this)
        secret=config.getString("secret","").orEmpty()
        catalogPath=config.getString("catalog","").orEmpty()
        val manager = getSystemService(NotificationManager::class.java)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            manager.createNotificationChannel(NotificationChannel("vision_remote_probe", "Remote diagnóstico", NotificationManager.IMPORTANCE_LOW))
        }
        val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) Notification.Builder(this, "vision_remote_probe") else Notification.Builder(this)
        startForeground(8766, builder.setSmallIcon(android.R.drawable.stat_notify_sync)
            .setContentTitle("PlezyVision Remote")
            .setContentText("Servidor local en puerto 8766")
            .setOngoing(true).build())
        if(!enabled(this)||secret.isBlank()||!File(catalogPath).isFile){stopSelf(startId);return START_NOT_STICKY}
        if (running.compareAndSet(false, true)) {
            worker = Thread({ serve() }, "VisionRemoteProbe").also { it.start() }
        }
        return START_STICKY
    }

    private fun serve() {
        try {
            val server = ServerSocket()
            listener = server
            server.reuseAddress = true
            server.bind(InetSocketAddress(InetAddress.getByName("0.0.0.0"), 8766))
            server.soTimeout = 1000
            listening = true
            Log.i("VisionRemoteProbe", "Listening on 8766")
            while (running.get()) {
                try {
                    val socket = server.accept()
                    try {
                        clients.execute { socket.use { try { handle(it) } catch (e: Exception) { Log.w("VisionRemoteProbe", "Client request failed", e) } } }
                    } catch (_: RejectedExecutionException) { socket.close() }
                } catch (_: SocketTimeoutException) {
                } catch (e: Exception) {
                    if (running.get()) Log.w("VisionRemoteProbe", "Connection failed", e)
                }
            }
        } catch (e: Exception) {
            if (running.get()) Log.e("VisionRemoteProbe", "Listener failed", e)
        } finally {
            try { listener?.close() } catch (_: Exception) {}
            listener = null
            listening = false
            running.set(false)
            stopSelf()
        }
    }

    private fun handle(socket: Socket) {
        if (!socket.inetAddress.isSiteLocalAddress && !socket.inetAddress.isLoopbackAddress) return
        socket.soTimeout = 2000
        val input = socket.getInputStream()
        val line = StringBuilder()
        while (line.length < 512) {
            val b = input.read()
            if (b < 0 || b == 10) break
            if (b != 13) line.append(b.toChar())
        }
        val headers = mutableMapOf<String, String>()
        var headerBytes = 0
        val header = StringBuilder()
        while (headerBytes < 16384) {
            val b = input.read()
            if (b < 0) return
            headerBytes++
            if (b == 10) {
                if (header.isEmpty()) break
                val value = header.toString()
                val colon = value.indexOf(':')
                if (colon <= 0) return
                val name = value.substring(0, colon).trim().lowercase(Locale.ROOT)
                if (headers.containsKey(name)) return
                headers[name] = value.substring(colon + 1).trim()
                header.setLength(0)
            } else if (b != 13) header.append(b.toChar())
        }
        if (headerBytes >= 16384) return
        val parts = line.toString().split(' ')
        if (parts.size != 3 || parts[0] !in listOf("GET","POST") || headers.containsKey("transfer-encoding")) return
        val method = parts[0]
        val length = (headers["content-length"] ?: "0").toIntOrNull() ?: return
        if(length !in 0..8192 || (method=="GET"&&length!=0))return
        val requestBytes=ByteArray(length)
        var received=0
        while(received<length){
            val n=input.read(requestBytes,received,length-received)
            if(n<0)return
            received+=n
        }
        val raw=String(requestBytes,Charsets.UTF_8)
        val target = parts[1]
        var statusCode = 404
        var body = """{"error":"Ruta no disponible"}"""
        var signed = false
        val nonce = headers["x-vision-nonce"] ?: ""
        if (method=="GET" && target == "/health") {
            statusCode = 200
            body = """{"ok":true,"service":"native-probe"}"""
        } else {
            val now = System.currentTimeMillis()
            val stamp = headers["x-vision-time"]?.toLongOrNull() ?: 0L
            val provided = headers["x-vision-mac"] ?: ""
            val auth = synchronized(nonces) {
                nonces.entries.removeAll { now - it.value > 120000 }
                val valid = secret.isNotEmpty() && nonce.matches(Regex("[a-f0-9]{32}")) &&
                    stamp in (now - 60000)..(now + 60000) && !nonces.containsKey(nonce) &&
                    MessageDigest.isEqual(provided.toByteArray(), mac("$method\n$target\n$stamp\n$nonce\n$raw").toByteArray())
                if (!valid) 401 else if (nonces.size >= 4096) 429 else { nonces[nonce] = now; 200 }
            }
            if (auth == 401) {
                statusCode = 401
                body = """{"error":"Clave incorrecta o reloj desajustado"}"""
            } else if (auth == 429) {
                statusCode = 429
                body = """{"error":"Demasiadas peticiones"}"""
            } else {
                signed = true
                try {
                    val path = target.substringBefore('?')
                    if (method=="GET" && (path == "/v1/status" || path == "/v1/channels" || path == "/v1/offline-catalog")) {
                        val (catalog, revision) = synchronized(this) { catalog() to cachedRevision }
                        statusCode = 200
                        body = if (path == "/v1/status") {
                            JSONObject().put("version", 1).put("name", "Plezy Vision").put("channels", catalog.length()).put("offlineCatalog",true).put("catalogRevision",revision).toString()
                        } else {
                            // Voice clients can request only favorites, avoiding dozens of
                            // catalogue pages when resolving a spoken channel name.
                            val favoritesOnly = path == "/v1/channels" &&
                                queryParam(target, "favorites").equals("true", true)
                            val filtered = if (favoritesOnly) {
                                (0 until catalog.length()).map { catalog.getJSONObject(it) }
                                    .filter { it.optBoolean("favorite", false) }
                            } else null
                            val total = filtered?.size ?: catalog.length()
                            val offset = queryParam(target, "offset").toIntOrNull()?.coerceIn(0, total) ?: 0
                            val items = JSONArray()
                            if (filtered != null) {
                                for (i in offset until minOf(offset + 200, total)) {
                                    items.put(publicChannel(filtered[i]))
                                }
                            } else {
                                for (i in offset until minOf(offset + 200, total)) {
                                    items.put(if(path=="/v1/offline-catalog")offlineChannel(catalog.getJSONObject(i)) else publicChannel(catalog.getJSONObject(i)))
                                }
                            }
                            JSONObject().put("total", total).put("catalogRevision",revision).put("items", items).toString()
                        }
                    }
                    else if (method=="GET" && (path == "/v1/guide" || path == "/v1/search")) {
                        val q = queryParam(target,"q").trim()
                        if (path == "/v1/search" && (q.length < 2 || q.length > 160)) {
                            statusCode = 400
                            body = """{"error":"Introduce entre 2 y 160 caracteres"}"""
                        } else {
                            val searching = path == "/v1/search"
                            if (searching && !searchBusy.compareAndSet(false,true)) {
                                statusCode = 429
                                body = """{"error":"Hay otra búsqueda en curso"}"""
                            } else {
                                val started = android.os.SystemClock.elapsedRealtime()
                                try {
                                    body = readGuide(target,searching).toString()
                                    statusCode = 200
                                } finally {
                                    if(searching) {
                                        searchBusy.set(false)
                                        Log.i("VisionRemoteProbe", "EPG search duration: " + (android.os.SystemClock.elapsedRealtime()-started) + " ms")
                                    }
                                }
                            }
                        }
                    }
                    else if(method=="GET"&&path=="/v1/commands/next"){
                        body=(nextRemoteCommand() ?: JSONObject().put("empty",true)).toString();statusCode=200
                    }
                    else if(method=="POST"&&path=="/v1/commands"){
                        val data=try{JSONObject(raw)}catch(_:Exception){fail(400,"Petición no válida")}
                        val type=data.optString("type")
                        if(type!="tune")fail(400,"Orden aún no disponible")
                        val channelId=data.optString("channelId")
                        if(type=="tune"&&channelId.isBlank())fail(400,"Falta el identificador del canal")
                        if(type=="tune"&&(0 until catalog().length()).none{catalog().getJSONObject(it).optString("id")==channelId})fail(404,"Canal no encontrado")
                        try { body=enqueueRemoteCommand(type,channelId).toString();statusCode=202 }
                        catch(e:IllegalStateException){fail(429,e.message?:"Cola de órdenes llena")}
                    }
                    else if(method=="POST"&&path=="/v1/commands/ack"){
                        val data=try{JSONObject(raw)}catch(_:Exception){fail(400,"Petición no válida")}
                        val id=data.optString("id")
                        if(id.isBlank())fail(400,"Falta el identificador de la orden")
                        body=JSONObject().put("acknowledged",acknowledgeRemoteCommand(id)).toString();statusCode=200
                    }
                    else if(method=="GET"&&path=="/v1/recordings"){body=records().toString();statusCode=200}
                    else if(method=="POST"&&path in listOf("/v1/playback","/v1/playback/renew","/v1/playback/release")){
                        val data=try{JSONObject(raw)}catch(_:Exception){fail(400,"Petición no válida")}
                        body=playback(path,data).toString();statusCode=200
                    }
                    else if(method=="POST"&&path in listOf("/v1/schedule","/v1/cancel","/v1/delete")){
                        val data=try{JSONObject(raw)}catch(_:Exception){fail(400,"Petición no válida")}
                        body=changeRecording(path,data).toString();statusCode=200
                    }
                } catch(e:RemoteError){
                    statusCode=e.status
                    body=JSONObject().put("error",e.message).toString()
                } catch (e: Exception) {
                    statusCode = 500
                    body = """{"error":"Catálogo no disponible"}"""
                    Log.w("VisionRemoteProbe", "Catalogue read failed", e)
                }
            }
        }
        val bytes = body.toByteArray(Charsets.UTF_8)
        val status = when (statusCode) { 200 -> "200 OK"; 202 -> "202 Accepted"; 400 -> "400 Bad Request"; 409 -> "409 Conflict"; 401 -> "401 Unauthorized"; 429 -> "429 Too Many Requests"; 500 -> "500 Internal Server Error"; else -> "404 Not Found" }
        val signature = if (signed) "X-Vision-Mac: " + mac("$nonce\n$statusCode\n$body") + "\r\n" else ""
        val output = socket.getOutputStream()
        output.write(("HTTP/1.1 $status\r\nContent-Type: application/json\r\nCache-Control: no-store\r\n${signature}Connection: close\r\nContent-Length: ${bytes.size}\r\n\r\n").toByteArray(Charsets.US_ASCII))
        output.write(bytes)
        output.flush()
        socket.shutdownOutput()
        Log.i("VisionRemoteProbe", "Request answered: $statusCode")
    }

    override fun onDestroy() {
        listening = false
        running.set(false)
        try { listener?.close() } catch (_: Exception) {}
        worker?.interrupt()
        clients.shutdownNow()
        Log.i("VisionRemoteProbe", "Stopped")
        super.onDestroy()
    }
}

class VisionRemoteBootReceiver:BroadcastReceiver(){
    override fun onReceive(context:Context,intent:Intent){
        if(intent.action==Intent.ACTION_BOOT_COMPLETED||intent.action==Intent.ACTION_MY_PACKAGE_REPLACED)VisionRemoteProbeService.resume(context)
    }
}