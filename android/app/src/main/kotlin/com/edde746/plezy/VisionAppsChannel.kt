package com.edde746.plezy

import android.app.Activity
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.drawable.Drawable
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.util.concurrent.Executors
import android.os.Handler
import android.os.Looper

object VisionAppsChannel {
  private val executor = Executors.newSingleThreadExecutor()
  fun register(activity: Activity, messenger: BinaryMessenger) {
    MethodChannel(messenger, "plezy/vision_apps").setMethodCallHandler { call, result ->
      when (call.method) {
        "list" -> executor.execute {
          try {
            val pm = activity.packageManager
            val apps = linkedMapOf<String, Map<String, Any>>()
            for (category in listOf(Intent.CATEGORY_LEANBACK_LAUNCHER, Intent.CATEGORY_LAUNCHER)) {
              val intent = Intent(Intent.ACTION_MAIN).addCategory(category)
              for (info in pm.queryIntentActivities(intent, 0)) {
                val ai = info.activityInfo
                val pkg = ai.packageName
                if (pkg == activity.packageName || apps.containsKey(pkg) || !ai.exported) continue
                val label = info.loadLabel(pm).toString()
                val entry = mutableMapOf<String, Any>("package" to pkg, "name" to label)
                try {
                  val banner = ai.loadBanner(pm) ?: ai.applicationInfo.loadBanner(pm)
                  val art = banner ?: info.loadIcon(pm)
                  entry["art"] = encode(art, banner != null)
                } catch (_: Exception) {}
                apps[pkg] = entry
              }
            }
            val ordered = apps.values.sortedBy { (it["name"] as String).lowercase() }
            Handler(Looper.getMainLooper()).post { result.success(ordered) }
          } catch (e: Exception) {
            Handler(Looper.getMainLooper()).post { result.error("LIST_FAILED", e.message, null) }
          }
        }
        "open" -> {
          val pkg = call.argument<String>("package")
          try {
            val pm = activity.packageManager
            val intent = pkg?.let { pm.getLeanbackLaunchIntentForPackage(it) ?: pm.getLaunchIntentForPackage(it) }
            if (intent == null || pkg == activity.packageName) result.success(false)
            else { activity.startActivity(intent); result.success(true) }
          } catch (_: Exception) { result.success(false) }
        }
        else -> result.notImplemented()
      }
    }
  }
  private fun encode(drawable: Drawable, banner: Boolean): ByteArray {
    val bitmap = Bitmap.createBitmap(320, 180, Bitmap.Config.ARGB_8888)
    val canvas = Canvas(bitmap)
    canvas.drawColor(0xFF242A36.toInt())
    val w = drawable.intrinsicWidth.coerceAtLeast(1)
    val h = drawable.intrinsicHeight.coerceAtLeast(1)
    val factor = minOf((if (banner) 320f else 120f) / w, (if (banner) 180f else 120f) / h)
    val dw = (w * factor).toInt().coerceAtLeast(1)
    val dh = (h * factor).toInt().coerceAtLeast(1)
    drawable.setBounds((320-dw)/2, (180-dh)/2, (320-dw)/2+dw, (180-dh)/2+dh)
    drawable.draw(canvas)
    val output = ByteArrayOutputStream()
    bitmap.compress(Bitmap.CompressFormat.PNG, 100, output)
    bitmap.recycle()
    return output.toByteArray()
  }
}
