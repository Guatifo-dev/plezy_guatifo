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
import java.io.File
import java.io.FileOutputStream
import java.io.IOException
import java.net.HttpURLConnection
import java.net.URL
import java.util.UUID
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit

/** Native scheduler is the sole owner of Android recording state and files. */
internal object VisionRecordingStore {
    private const val TAG = "VisionREC"
    private const val PREFS = "vision_native_recordings"
    private fun prefs(c: Context) = c.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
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
        arm(c)
    }
    fun directory(c: Context) = File(prefs(c).getString("directory", File(c.filesDir, "Recordings").absolutePath)!!)
    fun total(c: Context) = prefs(c).getInt("total", 2)
    fun providerLimit(c: Context) = prefs(c).getInt("provider", 1)
    fun provider(job: JSONObject) = Uri.parse(job.optString("url")).host?.lowercase() ?: ""
    @Synchronized fun limits(c: Context, total: Int, provider: Int) {
        check(prefs(c).edit().putInt("total",total.coerceIn(1,4)).putInt("provider",provider.coerceIn(1,4)).commit())
        arm(c)
    }
    @Synchronized fun schedule(c: Context, key: String, job: JSONObject) {
        val all = read(c)
        require(!all.has(key))
        require(job.optLong("stop") > System.currentTimeMillis())
        val from = maxOf(System.currentTimeMillis(),job.optLong("start"))
        val end = job.optLong("stop")
        val overlaps = entries(all).map { it.second }.filter {
            it.optString("state") in listOf("scheduled","recording") && it.optLong("stop") > from && it.optLong("start") < end
        }
        for (at in (listOf(from) + overlaps.map { maxOf(from,it.optLong("start")) }).distinct()) {
            val concurrent = overlaps.filter { it.optLong("start") <= at && it.optLong("stop") > at }
            require(concurrent.size < total(c) && concurrent.count { provider(it) == provider(job) } < providerLimit(c)) { "Conflicto de grabaciones" }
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
        val path=job.optString("path")
        if(path.isNotEmpty()) {
            val file=File(path)
            require(file.canonicalFile.parentFile == directory(c).canonicalFile) { "Invalid recording path" }
            if(file.exists()) check(file.delete())
        }
        all.remove(key);write(c,all)
    }
    @Synchronized fun patch(c: Context,key: String, edit: (JSONObject)->Unit) {
        val all=read(c);val job=all.optJSONObject(key) ?: return
        edit(job);write(c,all)
    }
    @Synchronized fun recover(c: Context) {
        val all=read(c);var changed=false
        for((_,j) in entries(all)) {
            if(j.optString("state") in listOf("recording","stopping")) {
                val partial=j.optString("partial")
                if(partial.isNotEmpty()) {
                    val f=File(partial)
                    if(f.exists() && f.length()>0 && f.canonicalFile.parentFile==directory(c).canonicalFile) {
                        val target=File(f.path.removeSuffix(".part"))
                        if(f.renameTo(target)){j.put("path",target.path);j.put("bytes",target.length())}
                    }
                }
                j.put("state","interrupted");j.put("writing",false);j.put("captureEnd",System.currentTimeMillis());changed=true
            }
        }
        if(changed)write(c,all)
    }
    fun exact(c: Context): Boolean = Build.VERSION.SDK_INT < 31 || (c.getSystemService(Context.ALARM_SERVICE) as AlarmManager).canScheduleExactAlarms()
    private fun pending(c: Context) = PendingIntent.getBroadcast(c, 4317,
        Intent(c,VisionRecordingAlarm::class.java).setAction("com.guatifo.plezy.RECORD_ALARM"), PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
    @Synchronized fun arm(c: Context) {
        val am=c.getSystemService(Context.ALARM_SERVICE) as AlarmManager
        val pi=pending(c)
        am.cancel(pi)
        val next=entries(read(c)).map { it.second }.filter { it.optString("state")=="scheduled" }.minOfOrNull { it.optLong("start") } ?: return
        val whenAt=maxOf(next,System.currentTimeMillis()+1000)
        try {
            if(exact(c)) am.setExactAndAllowWhileIdle(AlarmManager.RTC_WAKEUP,whenAt,pi)
            else am.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP,whenAt,pi)
            Log.i(TAG,"Alarm armed; exact="+exact(c))
        } catch(e: Exception){ Log.w(TAG,"Unable to arm recording alarm",e) }
    }
    fun start(c: Context) {
        try {
            val intent=Intent(c,VisionRecordingService::class.java)
            if(Build.VERSION.SDK_INT>=26)c.startForegroundService(intent) else c.startService(intent)
        } catch(e: Exception){Log.w(TAG,"Recording service start denied",e);arm(c)}
    }
}

class VisionRecordingAlarm : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if(intent.action=="com.guatifo.plezy.RECORD_ALARM") VisionRecordingStore.start(context)
        else VisionRecordingStore.arm(context)
    }
}

internal object VisionRecordingChannel {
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
                    "snapshot" -> result.success(VisionRecordingStore.read(c).toString())
                    "schedule" -> {
                        val job=JSONObject(call.argument<String>("job")!!)
                        VisionRecordingStore.schedule(c,call.argument<String>("key")!!,job)
                        if(job.optLong("start")<=System.currentTimeMillis()) VisionRecordingStore.start(c)
                        result.success(VisionRecordingStore.read(c).toString())
                    }
                    "cancel" -> {VisionRecordingStore.cancel(c,call.argument<String>("key")!!);result.success(VisionRecordingStore.read(c).toString())}
                    "delete" -> {VisionRecordingStore.delete(c,call.argument<String>("key")!!);result.success(VisionRecordingStore.read(c).toString())}
                    "limits" -> {VisionRecordingStore.limits(c,call.argument<Int>("total") ?: 2,call.argument<Int>("provider") ?: 1);result.success(null)}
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
    private val deadlines=Executors.newScheduledThreadPool(1)
    private val active=ConcurrentHashMap<String,Capture>()
    private var wake:PowerManager.WakeLock?=null
    private var destroyed=false
    private class Capture(val job:JSONObject) {
        @Volatile var connection:HttpURLConnection?=null
        @Volatile var stopped=false
        @Volatile var completed=false
        fun stop(end:Boolean){if(end)completed=true else stopped=true;connection?.disconnect()}
    }
    override fun onBind(intent:Intent?):IBinder?=null
    override fun onCreate(){
        super.onCreate()
        VisionRecordingStore.recover(this)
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
        if(wake?.isHeld!=true) {
            wake=(getSystemService(Context.POWER_SERVICE) as PowerManager).newWakeLock(PowerManager.PARTIAL_WAKE_LOCK,"PlezyVision:Recording").apply { setReferenceCounted(false);acquire() }
        }
        handler.removeCallbacks(tick);handler.post(tick)
        return START_NOT_STICKY
    }
    private val tick=object:Runnable {
        override fun run(){
            if(destroyed)return
            try {
                val now=System.currentTimeMillis()
                val all=VisionRecordingStore.entries(VisionRecordingStore.read(this@VisionRecordingService))
                for((key,job) in all){
                    val state=job.optString("state")
                    val running=active[key]
                    if(running!=null){
                        if(state=="stopping")running.stop(false)
                        else if(now>=job.optLong("stop"))running.stop(true)
                        continue
                    }
                    if(state!="scheduled")continue
                    if(now>=job.optLong("stop")){VisionRecordingStore.patch(this@VisionRecordingService,key){it.put("state","missed")};continue}
                    if(now<job.optLong("start"))continue
                    if(active.size>=VisionRecordingStore.total(this@VisionRecordingService)||active.values.count{VisionRecordingStore.provider(it.job)==VisionRecordingStore.provider(job)}>=VisionRecordingStore.providerLimit(this@VisionRecordingService))continue
                    val capture=Capture(job)
                    active[key]=capture
                    VisionRecordingStore.patch(this@VisionRecordingService,key){it.put("state","recording");it.put("captureStart",now);it.put("writing",false)}
                    workers.execute{record(key,capture)}
                }
                if(active.isEmpty()){
                    VisionRecordingStore.arm(this@VisionRecordingService)
                    stopSelf()
                    return
                }
            } catch(e:Exception){Log.e("VisionREC","Scheduler error",e)}
            handler.postDelayed(this,1000)
        }
    }
    private fun record(key:String,capture:Capture){
        val j=capture.job
        var partial:File?=null
        var bytes=0L
        var failure=false
        val end=j.optLong("stop")
        val timeout=deadlines.schedule({capture.stop(true)},maxOf(1,end-System.currentTimeMillis()),TimeUnit.MILLISECONDS)
        try {
            val dir=VisionRecordingStore.directory(this)
            check(dir.exists()||dir.mkdirs())
            val name=j.optString("title").replace(Regex("[^a-zA-Z0-9 _-]"),"_").take(90).ifBlank{"Programa"}
            val file=File(dir,"${System.currentTimeMillis()}_${UUID.randomUUID()}_${name}.ts.part")
            partial=file
            VisionRecordingStore.patch(this,key){it.put("partial",file.path)}
            val connection=(URL(j.getString("url")).openConnection() as HttpURLConnection).apply {
                connectTimeout=12000;readTimeout=20000;instanceFollowRedirects=true
            }
            capture.connection=connection
            if(capture.stopped||capture.completed)throw IOException("Cancelled")
            if(connection.responseCode!=200)throw IOException("HTTP "+connection.responseCode)
            val type=connection.contentType?.lowercase() ?: ""
            if(listOf("mpegurl","dash","html","json").any{type.contains(it)})throw IOException("Unsupported stream")
            connection.inputStream.use { input ->
                val probe=ByteArray(377)
                var n=0
                while(n<probe.size){val count=input.read(probe,n,probe.size-n);if(count<0)throw IOException("Short stream");n+=count}
                if(listOf(0,188,376).any{(probe[it].toInt() and 255)!=0x47})throw IOException("Not MPEG-TS")
                FileOutputStream(file).use { output ->
                    output.write(probe);bytes=probe.size.toLong()
                    VisionRecordingStore.patch(this,key){it.put("writing",true)}
                    val buffer=ByteArray(64*1024)
                    while(!capture.stopped&&!capture.completed&&System.currentTimeMillis()<end){
                        val count=input.read(buffer)
                        if(count<0)throw IOException("Stream ended")
                        if(!capture.stopped&&!capture.completed){output.write(buffer,0,count);bytes+=count}
                    }
                }
            }
        } catch(e:Exception){if(!capture.stopped&&!capture.completed&&System.currentTimeMillis()<end){failure=true;Log.w("VisionREC","Capture failed: "+e.javaClass.simpleName)}}
        finally{
            timeout.cancel(false);capture.connection?.disconnect()
            val f=partial
            var finalPath:String?=null
            if(f!=null&&bytes>0){val target=File(f.path.removeSuffix(".part"));if(f.renameTo(target))finalPath=target.path else failure=true}
            else f?.delete()
            VisionRecordingStore.patch(this,key){
                it.put("writing",false);it.put("captureEnd",System.currentTimeMillis())
                if(finalPath!=null){it.put("path",finalPath);it.put("bytes",bytes);it.remove("partial")}
                it.put("state",when{failure||bytes==0L->"failed";capture.stopped->"stopped";capture.completed||System.currentTimeMillis()>=end->"completed";else->"interrupted"})
            }
            active.remove(key)
            if(!destroyed)handler.post { if(!destroyed){handler.removeCallbacks(tick);handler.post(tick)} }
        }
    }
    override fun onDestroy(){
        destroyed=true;handler.removeCallbacksAndMessages(null)
        active.values.forEach{it.stop(false)}
        workers.shutdown();deadlines.shutdownNow()
        if(wake?.isHeld==true)wake?.release()
        wake=null
        super.onDestroy()
    }
}
