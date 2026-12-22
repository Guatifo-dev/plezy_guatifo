package com.edde746.plezy

import android.app.Activity
import android.graphics.Color
import android.graphics.drawable.GradientDrawable
import android.os.SystemClock
import android.view.Gravity
import android.view.KeyEvent
import android.view.TextureView
import android.view.View
import android.widget.FrameLayout
import android.widget.TextView
import androidx.media3.common.C
import androidx.media3.common.MediaItem
import androidx.media3.common.MimeTypes
import androidx.media3.common.Player
import androidx.media3.common.PlaybackException
import androidx.media3.common.VideoSize
import androidx.media3.datasource.DefaultDataSource
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.exoplayer.dash.DashMediaSource
import androidx.media3.exoplayer.drm.DefaultDrmSessionManager
import androidx.media3.exoplayer.drm.FrameworkMediaDrm
import androidx.media3.exoplayer.drm.LocalMediaDrmCallback
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

/** Independent Media3 surface for IPTV PiP. Activity-level keys arbitrate source and geometry. */
@androidx.media3.common.util.UnstableApi
internal class VisionIptvPip(private val activity: Activity) {
    private var player: ExoPlayer? = null
    private var overlay: FrameLayout? = null
    private var events: MethodChannel? = null
    private var border: View? = null
    // 0=top-left, 1=top-right, 2=bottom-left, 3=bottom-right.
    private var corner = 1
    private var positioning = false
    private var focusColor = Color.WHITE
    private var large = false
    private var selectedSource = "plex"
    private var currentGeneration = 0
    private var controlsHint: TextView? = null
    private var videoTexture: TextureView? = null
    private var videoAspect = 16f / 9f
    private var okDownAt = 0L

    private fun updateDecoration() {
        val frame = overlay ?: return
        val root = frame.parent as? FrameLayout ?: return
        val params = frame.layoutParams as FrameLayout.LayoutParams
        val width = (root.width * (if (large) 0.42f else 0.30f)).toInt().coerceAtLeast(160)
        params.width = width
        params.height = width * 9 / 16
        params.gravity = (if (corner % 2 == 0) Gravity.LEFT else Gravity.RIGHT) or
            (if (corner < 2) Gravity.TOP else Gravity.BOTTOM)
        val x = (root.width * 0.025f).toInt()
        val y = (root.height * 0.045f).toInt()
        params.setMargins(x, y, x, y)
        frame.layoutParams = params
        val fitWidth = minOf(width, (params.height * videoAspect).toInt()).coerceAtLeast(1)
        val fitHeight = minOf(params.height, (width / videoAspect).toInt()).coerceAtLeast(1)
        videoTexture?.layoutParams = FrameLayout.LayoutParams(fitWidth, fitHeight, Gravity.CENTER)
        border?.background = GradientDrawable().apply {
            setColor(Color.TRANSPARENT)
            setStroke(
                (activity.resources.displayMetrics.density * 3).toInt().coerceAtLeast(2),
                if (positioning) focusColor else if (selectedSource == "iptv") 0xFFFFB347.toInt() else Color.WHITE
            )
        }
        controlsHint?.text = if (positioning) {
            "POSICIONAR PiP  ·  ←/→: esquina  ·  ↑/↓: tamaño  ·  Atrás: terminar"
        } else {
            "Fuente: ${if (selectedSource == "iptv") "IPTV" else "PLEX"}  ·  ←/→: cambiar fuente  ·  OK prolongado: ajustar  ·  Atrás: cerrar"
        }
        controlsHint?.visibility = if (positioning) View.VISIBLE else View.GONE
    }

    private fun enterPositioning() {
        if (overlay == null || positioning) return
        positioning = true
        updateDecoration()
    }

    private fun leavePositioning() {
        if (!positioning) return
        positioning = false
        updateDecoration()
    }

    private fun selectSource(source: String) {
        if (selectedSource == source) return
        selectedSource = source
        // Keep IPTV silent until Dart confirms Plex has been muted/restored.
        // This prevents even a short overlap while the two players switch.
        player?.volume = 0f
        events?.invokeMethod(
            "sourceChanged",
            mapOf("generation" to currentGeneration, "source" to source)
        )
        updateDecoration()
    }

    /** Called before Flutter dispatch so PiP owns remote navigation while visible. */
    fun handleActivityKey(event: KeyEvent): Boolean {
        if (player == null || overlay == null) return false
        val key = event.keyCode
        if (key == KeyEvent.KEYCODE_DPAD_CENTER || key == KeyEvent.KEYCODE_ENTER ||
            key == KeyEvent.KEYCODE_NUMPAD_ENTER) {
            if (event.action == KeyEvent.ACTION_DOWN) {
                if (event.repeatCount == 0) okDownAt = event.downTime
                if (positioning) return true
                if (event.eventTime - okDownAt >= 550L) enterPositioning()
                return true
            }
            if (event.action == KeyEvent.ACTION_UP) {
                if (!positioning && okDownAt > 0L && event.eventTime - okDownAt >= 550L) enterPositioning()
                okDownAt = 0L
                return true
            }
            return true
        }
        if (event.action != KeyEvent.ACTION_DOWN && event.action != KeyEvent.ACTION_UP) return false
        if (event.action == KeyEvent.ACTION_UP) {
            return key == KeyEvent.KEYCODE_DPAD_LEFT || key == KeyEvent.KEYCODE_DPAD_RIGHT ||
                key == KeyEvent.KEYCODE_DPAD_UP || key == KeyEvent.KEYCODE_DPAD_DOWN ||
                key == KeyEvent.KEYCODE_BACK || key == KeyEvent.KEYCODE_ESCAPE ||
                key == KeyEvent.KEYCODE_MENU
        }
        if (event.repeatCount > 0 && key != KeyEvent.KEYCODE_BACK && key != KeyEvent.KEYCODE_ESCAPE &&
            key != KeyEvent.KEYCODE_MENU) return true
        when (key) {
            KeyEvent.KEYCODE_DPAD_LEFT, KeyEvent.KEYCODE_DPAD_RIGHT -> {
                if (positioning) {
                    corner = if (key == KeyEvent.KEYCODE_DPAD_LEFT) (corner + 3) % 4 else (corner + 1) % 4
                    updateDecoration()
                } else {
                    selectSource(if (selectedSource == "plex") "iptv" else "plex")
                }
                return true
            }
            KeyEvent.KEYCODE_DPAD_UP, KeyEvent.KEYCODE_DPAD_DOWN -> {
                if (positioning) {
                    large = key == KeyEvent.KEYCODE_DPAD_UP
                    updateDecoration()
                }
                return true
            }
            KeyEvent.KEYCODE_BACK, KeyEvent.KEYCODE_ESCAPE -> {
                if (positioning) leavePositioning()
                else events?.invokeMethod("closeRequested", currentGeneration)
                return true
            }
            KeyEvent.KEYCODE_MENU -> {
                events?.invokeMethod("closeRequested", currentGeneration)
                return true
            }
        }
        return false
    }

    fun register(messenger: BinaryMessenger) {
        events = MethodChannel(messenger, "com.plezy/vision_internal_pip")
        events?.setMethodCallHandler { call, result ->
            try {
                when (call.method) {
                    "open" -> {
                        open(
                            call.argument<String>("url").orEmpty(),
                            call.argument<Boolean>("dash") == true,
                            call.argument<String>("license"),
                            call.argument<String>("licenseUrl"),
                            call.argument<Int>("generation") ?: 0
                        )
                        result.success(true)
                    }
                    "close" -> { close(); result.success(null) }
                    "focus" -> { enterPositioning(); result.success(true) }
                    "unfocus" -> { leavePositioning(); result.success(null) }
                    "visible" -> { overlay?.visibility = if (call.argument<Boolean>("value") == true) View.VISIBLE else View.INVISIBLE; result.success(null) }
                    "source" -> { selectSource(call.argument<String>("value") ?: "plex"); result.success(null) }
                    "activateSource" -> {
                        val source = call.argument<String>("value") ?: "plex"
                        val generation = call.argument<Int>("generation") ?: -1
                        if (generation == currentGeneration && source == selectedSource) {
                            player?.volume = if (source == "iptv") 1f else 0f
                        }
                        result.success(null)
                    }
                    "decoration" -> {
                        corner = (call.argument<Int>("corner") ?: corner).coerceIn(0, 3)
                        positioning = call.argument<Boolean>("moving") == true
                        focusColor = call.argument<Int>("focusColor") ?: focusColor
                        updateDecoration()
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            } catch (e: Exception) {
                close()
                result.error("PIP", e.javaClass.simpleName, null)
            }
        }
    }

    private fun open(url: String, dash: Boolean, license: String?, licenseUrl: String?, generation: Int) {
        close()
        currentGeneration = generation
        selectedSource = "plex"
        large = false
        positioning = false
        require(url.startsWith("http://") || url.startsWith("https://"))
        val root = activity.findViewById<FrameLayout>(android.R.id.content)
        val frame = FrameLayout(activity).apply { setBackgroundColor(Color.BLACK); isClickable = false; isFocusable = false }
        val texture = TextureView(activity)
        videoTexture = texture
        frame.addView(texture, FrameLayout.LayoutParams(-1, -1, Gravity.CENTER))
        val width = (root.width * 0.30f).toInt().coerceAtLeast(160)
        val height = width * 9 / 16
        val params = FrameLayout.LayoutParams(width, height, Gravity.TOP or Gravity.RIGHT).apply {
            rightMargin = (root.width * 0.025f).toInt()
            topMargin = (root.height * 0.045f).toInt()
        }
        val outline = View(activity).apply { isClickable = false; isFocusable = false }
        frame.addView(outline, FrameLayout.LayoutParams(-1, -1))
        border = outline
        val hint = TextView(activity).apply {
            text = "Fuente: PLEX  ·  ←/→: cambiar fuente  ·  OK prolongado: ajustar  ·  Atrás: cerrar"
            setTextColor(Color.WHITE)
            textSize = 10f
            setBackgroundColor(0xCC000000.toInt())
            setPadding(8, 4, 8, 4)
            visibility = View.GONE
        }
        frame.addView(hint, FrameLayout.LayoutParams(-1, -2, Gravity.TOP))
        controlsHint = hint
        root.addView(frame, params)
        overlay = frame
        updateDecoration()

        val p = ExoPlayer.Builder(activity).build()
        player = p
        p.volume = 0f
        p.setVideoTextureView(texture)
        p.trackSelectionParameters = p.trackSelectionParameters.buildUpon()
            .setMaxVideoSize(1280, 720)
            .setMaxVideoBitrate(3000000)
            .setTrackTypeDisabled(C.TRACK_TYPE_TEXT, true)
            .build()
        p.addListener(object : Player.Listener {
            override fun onRenderedFirstFrame() {
                if (player === p) events?.invokeMethod("ready", generation)
            }
            override fun onPlayerError(error: PlaybackException) {
                if (player === p) { close(); events?.invokeMethod("failed", generation) }
            }
            override fun onVideoSizeChanged(videoSize: VideoSize) {
                if (player !== p || videoSize.width <= 0 || videoSize.height <= 0) return
                val aspect = videoSize.width * videoSize.pixelWidthHeightRatio / videoSize.height
                if (!aspect.isFinite() || aspect <= 0) return
                videoAspect = aspect
                updateDecoration()
            }
        })
        val item = MediaItem.Builder().setUri(url)
        if (dash) item.setMimeType(MimeTypes.APPLICATION_MPD)
        if (!license.isNullOrEmpty() || !licenseUrl.isNullOrEmpty()) {
            val drm = MediaItem.DrmConfiguration.Builder(C.CLEARKEY_UUID)
            if (!licenseUrl.isNullOrEmpty()) drm.setLicenseUri(licenseUrl)
            item.setDrmConfiguration(drm.build())
        }
        if (dash && !license.isNullOrEmpty()) {
            val manager = DefaultDrmSessionManager.Builder()
                .setUuidAndExoMediaDrmProvider(C.CLEARKEY_UUID, FrameworkMediaDrm.DEFAULT_PROVIDER)
                .build(LocalMediaDrmCallback(license.toByteArray(Charsets.UTF_8)))
            p.setMediaSource(
                DashMediaSource.Factory(DefaultDataSource.Factory(activity))
                    .setDrmSessionManagerProvider { manager }
                    .createMediaSource(item.build())
            )
        } else p.setMediaItem(item.build())
        p.prepare()
        p.playWhenReady = true
    }

    fun close() {
        val old = player
        player = null
        try { old?.release() } catch (_: Exception) { }
        overlay?.let { (it.parent as? android.view.ViewGroup)?.removeView(it) }
        overlay = null
        border = null
        controlsHint = null
        videoTexture = null
        positioning = false
        selectedSource = "plex"
        large = false
        videoAspect = 16f / 9f
        okDownAt = 0L
    }
}
