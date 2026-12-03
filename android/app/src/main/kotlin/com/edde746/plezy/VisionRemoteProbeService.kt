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

/** Temporary connectivity probe only. No recording or catalogue access. */
class VisionRemoteProbeService : Service() {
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
    @Synchronized private fun catalog(): JSONArray {
        val file = File(catalogPath)
        val stamp = file.lastModified()
        if (cachedCatalog == null || cachedPath != catalogPath || cachedStamp != stamp) {
            cachedCatalog = JSONArray(file.readText(Charsets.UTF_8))
            cachedPath = catalogPath
            cachedStamp = stamp
        }
        return cachedCatalog!!
    }
    private fun publicChannel(c: JSONObject): JSONObject = JSONObject(c.toString()).apply { remove("epgKey") }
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
            val auth = synchronized(nonces) {
                nonces.entries.removeAll { now - it.value > 120000 }
                val valid = secret.isNotEmpty() && nonce.matches(Regex("[a-f0-9]{32}")) &&
                    stamp in (now - 60000)..(now + 60000) && !nonces.containsKey(nonce) &&
                    MessageDigest.isEqual(provided.toByteArray(), mac("GET\n$target\n$stamp\n$nonce\n").toByteArray())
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
                    if (path == "/v1/status" || path == "/v1/channels") {
                        val catalog = catalog()
                        statusCode = 200
                        body = if (path == "/v1/status") {
                            JSONObject().put("version", 1).put("name", "Plezy Vision").put("channels", catalog.length()).toString()
                        } else {
                            val offset = target.substringAfter('?', "").split('&')
                                .firstOrNull { it.startsWith("offset=") }?.substringAfter('=')?.toIntOrNull()?.coerceIn(0, catalog.length()) ?: 0
                            val items = JSONArray()
                            for (i in offset until minOf(offset + 200, catalog.length())) items.put(publicChannel(catalog.getJSONObject(i)))
                            JSONObject().put("total", catalog.length()).put("items", items).toString()
                        }
                    }
                    else if (path == "/v1/guide" || path == "/v1/search") {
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
                } catch (e: Exception) {
                    statusCode = 500
                    body = """{"error":"Catálogo no disponible"}"""
                    Log.w("VisionRemoteProbe", "Catalogue read failed", e)
                }
            }
        }
        val bytes = body.toByteArray(Charsets.UTF_8)
        val status = when (statusCode) { 200 -> "200 OK"; 400 -> "400 Bad Request"; 401 -> "401 Unauthorized"; 429 -> "429 Too Many Requests"; 500 -> "500 Internal Server Error"; else -> "404 Not Found" }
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
        clients.shutdownNow()
        Log.i("VisionRemoteProbe", "Stopped")
        super.onDestroy()
    }
}
