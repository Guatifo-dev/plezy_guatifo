package com.edde746.plezy

import android.Manifest
import android.content.pm.PackageManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

/** Explicit permission only for public backup files on legacy Fire OS. */
internal object VisionBackupChannel {
    private const val REQUEST = 4381
    private var pending: MethodChannel.Result? = null

    fun onPermissionsResult(code: Int, grants: IntArray) {
        if (code != REQUEST) return
        val result = pending ?: return
        pending = null
        result.success(grants.isNotEmpty() && grants.all { it == PackageManager.PERMISSION_GRANTED })
    }

    private fun active(activity: PlezyActivity): Boolean =
        VisionRecordingStore.owned.isNotEmpty() ||
            VisionRecordingStore.entries(VisionRecordingStore.read(activity)).any {
                it.second.optString("state") in listOf("recording","stopping")
            }

    fun register(activity: PlezyActivity, messenger: BinaryMessenger) {
        val app = activity.applicationContext
        MethodChannel(messenger,"plezy/vision_backup").setMethodCallHandler { call,result ->
            try {
                when(call.method) {
                    "publicPermission" -> {
                        if (Build.VERSION.SDK_INT >= 29) result.success(false)
                        else if (activity.checkSelfPermission(Manifest.permission.WRITE_EXTERNAL_STORAGE) == PackageManager.PERMISSION_GRANTED)
                            result.success(true)
                        else if (pending != null) result.error("BUSY","Solicitud de permisos en curso",null)
                        else {
                            pending = result
                            try { activity.requestPermissions(arrayOf(Manifest.permission.WRITE_EXTERNAL_STORAGE),REQUEST) }
                            catch (e: Exception) { pending = null; throw e }
                        }
                    }
                    "activeRecording" -> result.success(active(activity))
                    "nativeExport" -> result.success(mapOf(
                        "recording" to VisionRecordingStore.backupSettings(app),
                        "remoteEnabled" to VisionRemoteProbeService.enabled(app)
                    ))
                    "nativeRestore" -> {
                        require(!active(activity)) { "Hay grabaciones activas" }
                        val data = call.arguments as? Map<*,*> ?: error("Copia no válida")
                        VisionRemoteProbeService.disable(app)
                        val recording = data["recording"] as? Map<*,*>
                        if (recording != null) VisionRecordingStore.restoreBackupSettings(app,recording)
                        result.success(true)
                    }
                    "closeForRestore" -> {
                        require(!active(activity)) { "Hay grabaciones activas" }
                        result.success(true)
                        Handler(Looper.getMainLooper()).postDelayed({
                            activity.finishAndRemoveTask()
                            android.os.Process.killProcess(android.os.Process.myPid())
                        },500)
                    }
                    else -> result.notImplemented()
                }
            } catch (e: Exception) {
                result.error("BACKUP",e.message ?: "No se pudo completar la operación",null)
            }
        }
    }
}
