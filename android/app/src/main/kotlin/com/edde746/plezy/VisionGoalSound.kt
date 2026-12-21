package com.edde746.plezy

import android.media.AudioAttributes
import android.media.AudioFormat
import android.media.AudioTrack
import android.os.Handler
import android.os.Looper
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import kotlin.math.*

/** Original, short synthetic signals. No external files, no audio focus,
 * no changes to the player's volume or audio session. */
internal class VisionGoalSound(messenger: BinaryMessenger) {
    private val channel = MethodChannel(messenger, "com.plezy/vision_goal_sound")
    private val handler = Handler(Looper.getMainLooper())
    private var track: AudioTrack? = null
    private var cleanup: Runnable? = null
    private val rate = 24000
    private val whistle by lazy { normalize(createWhistle()) }
    private val chime by lazy { normalize(createChime()) }

    // Normalize both signals to a safe PCM peak, preserving their envelopes.
    private fun normalize(samples: ShortArray): ShortArray {
        val peak = samples.maxOf { abs(it.toInt()) }.coerceAtLeast(1)
        val gain = 28500.0 / peak
        return ShortArray(samples.size) { i -> (samples[i] * gain).roundToInt().coerceIn(-28500, 28500).toShort() }
    }

    init {
        channel.setMethodCallHandler { call, result ->
            if (call.method != "play") { result.notImplemented(); return@setMethodCallHandler }
            val kind = call.argument<String>("type") ?: "whistle"
            val volume = (call.argument<Int>("volume") ?: 0).coerceIn(0, 2)
            result.success(play(kind, volume))
        }
    }

    private fun smooth(t: Double, duration: Double, attack: Double, release: Double): Double {
        val x = min(1.0, min(t / attack, (duration - t) / release)).coerceAtLeast(0.0)
        return x * x * (3.0 - 2.0 * x)
    }

    private fun createWhistle(): ShortArray {
        val duration = 0.39
        return ShortArray((rate * duration).toInt()) { i ->
            val t = i.toDouble() / rate
            val phase = 2.0 * PI * (1950.0 * t + 45.0 * t * t)
            val flutter = 0.84 + 0.16 * sin(2 * PI * 23 * t)
            val tone = (0.78 * sin(phase) + 0.22 * sin(phase * 1.014)) * flutter
            (tone * smooth(t, duration, 0.035, 0.085) * 9500).toInt().toShort()
        }
    }

    private fun createChime(): ShortArray {
        val duration = 0.48
        fun note(t: Double, hz: Double): Double {
            if (t < 0 || t >= 0.30) return 0.0
            return smooth(t, 0.30, 0.025, 0.10) * exp(-5.0*t) *
                (sin(2 * PI * hz * t) + 0.18 * sin(4 * PI * hz * t))
        }
        return ShortArray((rate * duration).toInt()) { i ->
            val t = i.toDouble() / rate
            ((note(t, 784.0) + note(t - 0.16, 1046.5)) * 8200).toInt().toShort()
        }
    }

    private fun play(kind: String, volume: Int): Boolean {
        releaseTrack()
        return try {
            val pcm = if (kind == "chime") chime else whistle
            val audio = AudioTrack.Builder()
                .setAudioAttributes(AudioAttributes.Builder()
                    .setUsage(AudioAttributes.USAGE_MEDIA)
                    .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION).build())
                .setAudioFormat(AudioFormat.Builder().setSampleRate(rate)
                    .setChannelMask(AudioFormat.CHANNEL_OUT_MONO)
                    .setEncoding(AudioFormat.ENCODING_PCM_16BIT).build())
                .setTransferMode(AudioTrack.MODE_STATIC)
                .setBufferSizeInBytes(pcm.size * 2)
                .build()
            track = audio
            if (audio.state != AudioTrack.STATE_INITIALIZED && audio.state != AudioTrack.STATE_NO_STATIC_DATA) {
                releaseTrack(); return false
            }
            if (audio.write(pcm, 0, pcm.size) != pcm.size) { releaseTrack(); return false }
            audio.setVolume(floatArrayOf(0.18f, 0.45f, 1.0f)[volume])
            audio.play()
            val task = Runnable { if (track === audio) releaseTrack() }
            cleanup = task
            handler.postDelayed(task, pcm.size * 1000L / rate + 180L)
            true
        } catch (_: Exception) { releaseTrack(); false }
    }

    private fun releaseTrack() {
        cleanup?.let { handler.removeCallbacks(it) }
        cleanup = null
        val old = track; track = null
        if (old != null) {
            try { old.stop() } catch (_: Exception) {}
            try { old.release() } catch (_: Exception) {}
        }
    }

    fun close() { channel.setMethodCallHandler(null); releaseTrack() }
}
