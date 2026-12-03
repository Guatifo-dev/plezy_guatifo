package com.edde746.plezy

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.Service
import android.content.Intent
import android.os.Build
import android.os.IBinder
import android.util.Log
import java.net.InetAddress
import java.net.InetSocketAddress
import java.net.ServerSocket
import java.net.Socket
import java.net.SocketTimeoutException
import java.util.concurrent.atomic.AtomicBoolean

/** Temporary connectivity probe only. No recording or catalogue access. */
class VisionRemoteProbeService : Service() {
    private val running = AtomicBoolean(false)
    @Volatile private var listener: ServerSocket? = null
    private var worker: Thread? = null

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val manager = getSystemService(NotificationManager::class.java)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            manager.createNotificationChannel(NotificationChannel("vision_remote_probe", "Remote diagnóstico", NotificationManager.IMPORTANCE_LOW))
        }
        val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) Notification.Builder(this, "vision_remote_probe") else Notification.Builder(this)
        startForeground(8766, builder.setSmallIcon(android.R.drawable.stat_notify_sync)
            .setContentTitle("PlezyVision Remote · prueba")
            .setContentText("Diagnóstico local en puerto 8766")
            .setOngoing(true).build())
        if (running.compareAndSet(false, true)) {
            worker = Thread({ serve() }, "VisionRemoteProbe").also { it.start() }
        }
        return START_NOT_STICKY
    }

    private fun serve() {
        try {
            val server = ServerSocket()
            listener = server
            server.reuseAddress = true
            server.bind(InetSocketAddress(InetAddress.getByName("0.0.0.0"), 8766))
            server.soTimeout = 1000
            Log.i("VisionRemoteProbe", "Listening on 8766")
            while (running.get()) {
                try {
                    server.accept().use { socket -> handle(socket) }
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
        // Consume all request headers before closing the TCP connection.
        var headerBytes = 0
        var lineBytes = 0
        while (headerBytes < 16384) {
            val b = input.read()
            if (b < 0) return
            headerBytes++
            if (b == 10) {
                if (lineBytes == 0) break
                lineBytes = 0
            } else if (b != 13) {
                lineBytes++
            }
        }
        if (headerBytes >= 16384) return
        val ok = line.toString().startsWith("GET /health HTTP/")
        val body = if (ok) "{\"ok\":true,\"service\":\"native-probe\"}" else "{\"error\":\"not found\"}"
        val bytes = body.toByteArray(Charsets.UTF_8)
        val status = if (ok) "200 OK" else "404 Not Found"
        val output = socket.getOutputStream()
        output.write(("HTTP/1.1 $status\r\nContent-Type: application/json\r\nCache-Control: no-store\r\nConnection: close\r\nContent-Length: ${bytes.size}\r\n\r\n").toByteArray(Charsets.US_ASCII))
        output.write(bytes)
        output.flush()
        socket.shutdownOutput()
        if (ok) Log.i("VisionRemoteProbe", "Health request answered")
    }

    override fun onDestroy() {
        running.set(false)
        try { listener?.close() } catch (_: Exception) {}
        worker?.interrupt()
        Log.i("VisionRemoteProbe", "Stopped")
        super.onDestroy()
    }
}
