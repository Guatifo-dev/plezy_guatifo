package com.edde746.plezy
import android.app.*
import android.content.*
import android.net.Uri
import android.os.*
import android.util.Log

internal object VisionAutoStart {
    @Volatile var visible = false
    private fun enabled(c: Context, key: String) = c.getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE).getBoolean("flutter.vision_iptv_auto_" + key, false)
    fun wakeEnabled(c: Context) = enabled(c, "wake")
    fun bootEnabled(c: Context) = enabled(c, "boot")
    fun launchIntent(c: Context) = Intent(Intent.ACTION_VIEW, Uri.parse("plezy://open?iptv=1"), c, PlezyActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_REORDER_TO_FRONT)
    fun launch(c: Context, reason: String) {
        if (visible) return
        try { c.startActivity(launchIntent(c)); Log.i("VisionAutoStart", "Launch requested: " + reason) }
        catch (e: Exception) { Log.w("VisionAutoStart", "Launch failed", e) }
    }
    fun sync(c: Context): Boolean {
        val intent = Intent(c, VisionWakeService::class.java)
        return try {
            if (wakeEnabled(c)) {
                if (Build.VERSION.SDK_INT >= 26) c.startForegroundService(intent) else c.startService(intent)
            } else c.stopService(intent)
            true
        } catch (e: Exception) { Log.w("VisionAutoStart", "Wake monitor unavailable", e); false }
    }
}
class VisionAutoStartReceiver : BroadcastReceiver() {
    override fun onReceive(c: Context, intent: Intent) {
        if (intent.action != Intent.ACTION_BOOT_COMPLETED) return
        VisionAutoStart.sync(c)
        if (VisionAutoStart.bootEnabled(c)) VisionAutoStart.launch(c, "boot")
    }
}
class VisionWakeService : Service() {
    private val handler = Handler(Looper.getMainLooper())
    private var registered = false
    private var slept = false
    private val wake = object : BroadcastReceiver() {
        override fun onReceive(c: Context, intent: Intent) {
            when (intent.action) {
                Intent.ACTION_SCREEN_OFF -> { slept = true; handler.removeCallbacksAndMessages(null) }
                Intent.ACTION_SCREEN_ON -> if (slept) {
                    slept = false
                    handler.postDelayed({ if (VisionAutoStart.wakeEnabled(this@VisionWakeService)) VisionAutoStart.launch(this@VisionWakeService, "screen-on") }, 700L)
                }
            }
        }
    }
    override fun onCreate() {
        super.onCreate()
        val manager = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        if (Build.VERSION.SDK_INT >= 26) manager.createNotificationChannel(NotificationChannel("vision_wake", "Inicio automático IPTV", NotificationManager.IMPORTANCE_LOW))
        val builder = if (Build.VERSION.SDK_INT >= 26) Notification.Builder(this, "vision_wake") else Notification.Builder(this)
        val pending = PendingIntent.getActivity(this, 7129, VisionAutoStart.launchIntent(this), PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
        startForeground(7129, builder.setSmallIcon(android.R.drawable.ic_media_play).setContentTitle("Plezy Vision").setContentText("Inicio automático IPTV activado").setContentIntent(pending).setOngoing(true).build())
        val filter = IntentFilter().apply { addAction(Intent.ACTION_SCREEN_OFF); addAction(Intent.ACTION_SCREEN_ON) }
        if (Build.VERSION.SDK_INT >= 33) registerReceiver(wake, filter, Context.RECEIVER_NOT_EXPORTED) else registerReceiver(wake, filter)
        registered = true
        slept = !(getSystemService(Context.POWER_SERVICE) as PowerManager).isInteractive
        Log.i("VisionAutoStart", "Wake monitor active")
    }
    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (!VisionAutoStart.wakeEnabled(this)) { stopSelf(); return START_NOT_STICKY }
        return START_STICKY
    }
    override fun onDestroy() {
        handler.removeCallbacksAndMessages(null)
        if (registered) unregisterReceiver(wake)
        super.onDestroy()
    }
    override fun onBind(intent: Intent?): IBinder? = null
}
