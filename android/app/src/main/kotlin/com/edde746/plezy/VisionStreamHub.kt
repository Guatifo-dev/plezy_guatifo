package com.edde746.plezy

import android.util.Log
import java.io.BufferedInputStream
import java.io.IOException
import java.net.HttpURLConnection
import java.net.InetAddress
import java.net.ServerSocket
import java.net.Socket
import java.net.URL
import java.util.UUID
import java.util.concurrent.ArrayBlockingQueue
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit

/**
 * Experimental MPEG-TS fan-out. The upstream belongs to the subscribers, not the
 * player or recorder. Each subscriber has a bounded, independent queue.
 * A slow consumer is disconnected rather than stalling the other consumers.
 */
internal object VisionStreamHub {
    private const val TAG = "VisionSplit"
    private const val BLOCK = 188 * 64
    private val lock = Any()
    private val workers = Executors.newCachedThreadPool()
    private val sources = mutableMapOf<String, Source>()
    private val routes = LinkedHashMap<String, String>(16, 0.75f, true)
    private var server: ServerSocket? = null

    fun urlFor(raw: String): String = synchronized(lock) {
        val parsed = URL(raw)
        require(parsed.protocol in listOf("http", "https") && parsed.host.isNotEmpty())
        val listener = server ?: ServerSocket(0, 16, InetAddress.getByName("127.0.0.1")).also { socket ->
            server = socket
            workers.execute {
                while (!socket.isClosed) {
                    try {
                        val client = socket.accept()
                        workers.execute { serve(client) }
                    } catch (_: IOException) { break }
                }
            }
        }
        val token = routes.entries.firstOrNull { it.value == raw }?.key ?: UUID.randomUUID().toString()
        routes[token] = raw
        // Never evict active routes. Inactive channels are cheap to register again.
        if (routes.size > 256) {
            val iter = routes.entries.iterator()
            while (routes.size > 256 && iter.hasNext()) {
                val entry = iter.next()
                if (entry.key != token && !sources.containsKey(entry.value)) iter.remove()
            }
        }
        "http://127.0.0.1:${listener.localPort}/$token.ts"
    }

    private class Consumer(val socket: Socket) {
        // At most about 6 MiB of shared immutable blocks per consumer.
        val queue = ArrayBlockingQueue<ByteArray>(512)
        @Volatile var closed = false
        fun close() {
            closed = true
            queue.clear()
            try { socket.close() } catch (_: IOException) {}
        }
    }

    private class Source(val raw: String) {
        val consumers = mutableSetOf<Consumer>()
        @Volatile var connection: HttpURLConnection? = null
        @Volatile var ended = false
    }

    private fun attach(raw: String, consumer: Consumer): Source = synchronized(lock) {
        val existing = sources[raw]
        if (existing != null && !existing.ended) {
            existing.consumers.add(consumer)
            Log.i(TAG, "Consumer joined; count=${existing.consumers.size}")
            return@synchronized existing
        }
        val source = Source(raw)
        source.consumers.add(consumer)
        sources[raw] = source
        workers.execute { produce(source) }
        source
    }

    private fun detach(source: Source, consumer: Consumer) {
        consumer.close()
        synchronized(lock) {
            source.consumers.remove(consumer)
            Log.i(TAG, "Consumer left; count=${source.consumers.size}")
            if (source.consumers.isEmpty() && !source.ended) {
                source.ended = true
                // Keep the entry until the producer has actually closed its upstream.
                // A new subscriber waits for that cleanup before opening another.
                workers.execute { try { source.connection?.disconnect() } catch (_: Exception) {} }
            }
        }
    }

    private fun readLine(input: BufferedInputStream): String {
        val out = StringBuilder()
        while (out.length < 8192) {
            val ch = input.read()
            if (ch < 0 || ch == 10) return out.toString().trimEnd('\r')
            out.append(ch.toChar())
        }
        throw IOException("HTTP header too long")
    }

    private fun serve(socket: Socket) {
        var source: Source? = null
        val consumer = Consumer(socket)
        try {
            socket.soTimeout = 5000
            socket.tcpNoDelay = true
            val input = BufferedInputStream(socket.getInputStream())
            val request = readLine(input).split(' ')
            if (request.size < 3 || request[0] != "GET") return
            var complete = false
            for (i in 0 until 64) {
                if (readLine(input).isEmpty()) { complete = true; break }
            }
            if (!complete) return
            val token = request[1].substringBefore('?').removePrefix("/").removeSuffix(".ts")
            val raw = synchronized(lock) { routes[token] } ?: return
            // A just-closed source may still be unwinding its blocking HTTP read.
            val until = System.nanoTime() + TimeUnit.SECONDS.toNanos(5)
            while (source == null) {
                synchronized(lock) {
                    if (sources[raw]?.ended != true) source = attach(raw, consumer)
                }
                if (source != null) break
                if (System.nanoTime() >= until) throw IOException("Previous source closing")
                Thread.sleep(25)
            }
            val output = socket.getOutputStream()
            output.write(("HTTP/1.1 200 OK\r\nContent-Type: video/mp2t\r\n" +
                "Cache-Control: no-store\r\nAccept-Ranges: none\r\nConnection: close\r\n\r\n").toByteArray(Charsets.US_ASCII))
            output.flush()
            while (!consumer.closed) {
                val block = consumer.queue.poll(1, TimeUnit.SECONDS)
                if (block != null) output.write(block)
                else if (source?.ended == true) break
            }
        } catch (_: Exception) {
            // Normal channel change and recorder stop also close their socket.
        } finally {
            source?.let { detach(it, consumer) } ?: consumer.close()
        }
    }

    private fun produce(source: Source) {
        try {
            val connection = (URL(source.raw).openConnection() as HttpURLConnection).apply {
                connectTimeout = 12000
                readTimeout = 20000
                instanceFollowRedirects = true
            }
            source.connection = connection
            if (source.ended) return
            if (connection.responseCode != 200) throw IOException("Upstream HTTP status")
            val type = connection.contentType?.lowercase() ?: ""
            if (listOf("mpegurl", "dash", "html", "json").any { type.contains(it) }) throw IOException("Not MPEG-TS")
            Log.i(TAG, "Upstream opened")
            connection.inputStream.use { input ->
                // Keep every published block aligned to 188-byte TS packets, including
                // for a recorder that joins after the viewer.
                val buffer = ByteArray(BLOCK)
                var pending = 0
                var validated = false
                while (!source.ended) {
                    val count = input.read(buffer, pending, buffer.size - pending)
                    if (count < 0) throw IOException("Upstream ended")
                    if (count == 0) continue
                    pending += count
                    if (!validated) {
                        if (pending < 377) continue
                        if (listOf(0, 188, 376).any { (buffer[it].toInt() and 255) != 0x47 }) throw IOException("Not MPEG-TS")
                        validated = true
                    }
                    val aligned = pending / 188 * 188
                    if (aligned == 0) continue
                    val block = buffer.copyOf(aligned)
                    synchronized(lock) {
                        for (consumer in source.consumers.toList()) {
                            if (!consumer.queue.offer(block)) {
                                Log.w(TAG, "Slow consumer disconnected")
                                consumer.close()
                                source.consumers.remove(consumer)
                            }
                        }
                        if (source.consumers.isEmpty()) source.ended = true
                    }
                    pending -= aligned
                    if (pending > 0) System.arraycopy(buffer, aligned, buffer, 0, pending)
                }
            }
        } catch (e: Exception) {
            if (!source.ended) Log.w(TAG, "Upstream failure: " + e.javaClass.simpleName)
        } finally {
            source.ended = true
            try { source.connection?.disconnect() } catch (_: Exception) {}
            synchronized(lock) {
                if (sources[source.raw] === source) sources.remove(source.raw)
                // Let the socket workers drain any queued data on natural EOF.
            }
            Log.i(TAG, "Upstream closed")
        }
    }
}
