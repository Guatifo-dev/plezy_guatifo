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
import java.io.File
import java.security.MessageDigest
import javax.crypto.Mac
import javax.crypto.spec.SecretKeySpec
import org.json.JSONArray
import org.json.JSONObject
import java.util.Locale

/** Temporary connectivity probe only. No recording or catalogue access. */
class VisionRemoteProbeService : Service() {
    private val running = AtomicBoolean(false)
    @Volatile private var listener: ServerSocket? = null
    private var worker: Thread? = null
    @Volatile private var secret = ""
    @Volatile private var catalogPath = ""
    private val nonces = mutableMapOf<String, Long>()
    private fun mac(message: String): String {
        val hmac = Mac.getInstance("HmacSHA256")
        hmac.init(SecretKeySpec(secret.toByteArray(Charsets.UTF_8), "HmacSHA256"))
        return hmac.doFinal(message.toByteArray(Charsets.UTF_8)).joinToString("") { "%02x".format(it.toInt() and 255) }
    }


    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        secret = intent?.getStringExtra("secret") ?: ""
        catalogPath = intent?.getStringExtra("catalog") ?: ""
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
        if (parts.size != 3 || parts[0] != "GET" || headers.containsKey("transfer-encoding") ||
            (headers["content-length"] ?: "0") != "0") return
        val target = parts[1]
        var statusCode = 404
        var body = """{"error":"Ruta no disponible"}"""
        var signed = false
        val nonce = headers["x-vision-nonce"] ?: ""
        if (target == "/health") {
            statusCode = 200
            body = """{"ok":true,"service":"native-probe"}"""
        } else {
            val now = System.currentTimeMillis()
            val stamp = headers["x-vision-time"]?.toLongOrNull() ?: 0L
            val provided = headers["x-vision-mac"] ?: ""
            nonces.entries.removeAll { now - it.value > 120000 }
            val valid = secret.isNotEmpty() && nonce.matches(Regex("[a-f0-9]{32}")) &&
                stamp in (now - 60000)..(now + 60000) && !nonces.containsKey(nonce) &&
                MessageDigest.isEqual(provided.toByteArray(), mac("GET\n$target\n$stamp\n$nonce\n").toByteArray())
            if (!valid) {
                statusCode = 401
                body = """{"error":"Clave incorrecta o reloj desajustado"}"""
            } else if (nonces.size >= 4096) {
                statusCode = 429
                body = """{"error":"Demasiadas peticiones"}"""
            } else {
                nonces[nonce] = now
                signed = true
                try {
                    val path = target.substringBefore('?')
                    if (path == "/v1/status" || path == "/v1/channels") {
                        val catalog = JSONArray(File(catalogPath).readText(Charsets.UTF_8))
                        statusCode = 200
                        body = if (path == "/v1/status") {
                            JSONObject().put("version", 1).put("name", "Plezy Vision").put("channels", catalog.length()).toString()
                        } else {
                            val offset = target.substringAfter('?', "").split('&')
                                .firstOrNull { it.startsWith("offset=") }?.substringAfter('=')?.toIntOrNull()?.coerceIn(0, catalog.length()) ?: 0
                            val items = JSONArray()
                            for (i in offset until minOf(offset + 200, catalog.length())) items.put(catalog.getJSONObject(i))
                            JSONObject().put("total", catalog.length()).put("items", items).toString()
                        }
                    }
                } catch (e: Exception) {
                    statusCode = 500
                    body = """{"error":"Catálogo no disponible"}"""
                    Log.w("VisionRemoteProbe", "Catalogue read failed", e)
                }
            }
        }
        val bytes = body.toByteArray(Charsets.UTF_8)
        val status = when (statusCode) { 200 -> "200 OK"; 401 -> "401 Unauthorized"; 429 -> "429 Too Many Requests"; 500 -> "500 Internal Server Error"; else -> "404 Not Found" }
        val signature = if (signed) "X-Vision-Mac: " + mac("$nonce\n$statusCode\n$body") + "\r\n" else ""
        val output = socket.getOutputStream()
        output.write(("HTTP/1.1 $status\r\nContent-Type: application/json\r\nCache-Control: no-store\r\n${signature}Connection: close\r\nContent-Length: ${bytes.size}\r\n\r\n").toByteArray(Charsets.US_ASCII))
        output.write(bytes)
        output.flush()
        socket.shutdownOutput()
        Log.i("VisionRemoteProbe", "Request answered: $statusCode")
    }

    override fun onDestroy() {
        running.set(false)
        try { listener?.close() } catch (_: Exception) {}
        worker?.interrupt()
        Log.i("VisionRemoteProbe", "Stopped")
        super.onDestroy()
    }
}
