// Downloads an HLS stream as one playable file (foreground service).
//
// Android's DownloadManager cannot save an HLS playlist: it would only store
// the .m3u8 text. This service fetches the playlist, downloads every segment
// (AES-128 decrypted when the playlist asks for it), concatenates them into a
// .ts (MPEG-TS) or .mp4 (fMP4, when the playlist has an EXT-X-MAP init
// section) file and reports progress through HlsDownloads.
//
// The task state lives in a companion map, read by MainActivity's
// "hlsStatus" channel method; the service keeps running when the app is
// backgrounded because it is a foreground service with an ongoing
// notification.

package com.bytarch.buckme_savings

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.Service
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.Environment
import android.os.IBinder
import java.io.File
import java.io.FileOutputStream
import java.net.HttpURLConnection
import java.net.URI
import java.net.URL
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.ConcurrentLinkedQueue
import javax.crypto.Cipher
import javax.crypto.spec.IvParameterSpec
import javax.crypto.spec.SecretKeySpec

/// One HLS download as seen by the UI.
class HlsTask(val id: String) {
    @Volatile var state: String = "queued"
    @Volatile var received: Int = 0
    @Volatile var total: Int = 0
    @Volatile var path: String? = null
    @Volatile var error: String? = null
    @Volatile var cancelled: Boolean = false
}

class HlsDownloadService : Service() {
    companion object {
        const val CHANNEL_ID = "buckme_media_downloads"
        const val NOTIFICATION_ID = 4712
        const val EXTRA_ID = "id"
        const val EXTRA_URL = "url"
        const val EXTRA_FILE_NAME = "fileName"
        const val EXTRA_FOLDER = "folder"
        const val EXTRA_TITLE = "title"
        const val EXTRA_HEADERS = "headers"

        /// Every task of this process, by id.
        val tasks = ConcurrentHashMap<String, HlsTask>()
    }

    private class Segment(
        val url: String,
        val keyUrl: String?,
        val iv: ByteArray?,
        val sequence: Long,
        val rangeOffset: Long,
        val rangeLength: Long,
    )

    private class Job(
        val id: String,
        val url: String,
        val fileName: String,
        val folder: String,
        val title: String,
        val headers: Map<String, String>,
    )

    private val queue = ConcurrentLinkedQueue<Job>()
    private var worker: Thread? = null

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val id = intent?.getStringExtra(EXTRA_ID)
        val url = intent?.getStringExtra(EXTRA_URL)
        if (id.isNullOrEmpty() || url.isNullOrEmpty()) {
            stopSelf(startId)
            return START_NOT_STICKY
        }
        val headers = HashMap<String, String>()
        @Suppress("UNCHECKED_CAST")
        (intent.getSerializableExtra(EXTRA_HEADERS) as? HashMap<String, String>)
            ?.let { headers.putAll(it) }
        tasks[id] = HlsTask(id)
        queue.add(
            Job(
                id = id,
                url = url,
                fileName = intent.getStringExtra(EXTRA_FILE_NAME) ?: id,
                folder = intent.getStringExtra(EXTRA_FOLDER) ?: "media",
                title = intent.getStringExtra(EXTRA_TITLE) ?: "Downloading",
                headers = headers,
            )
        )
        startForegroundCompat(buildNotification("Preparing download…", 0, true))
        ensureWorker()
        return START_NOT_STICKY
    }

    private fun startForegroundCompat(notification: Notification) {
        if (Build.VERSION.SDK_INT >= 29) {
            startForeground(
                NOTIFICATION_ID,
                notification,
                ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC,
            )
        } else {
            startForeground(NOTIFICATION_ID, notification)
        }
    }

    @Synchronized
    private fun ensureWorker() {
        if (worker != null) return
        worker = Thread {
            try {
                while (true) {
                    val job = queue.poll() ?: break
                    val task = tasks[job.id] ?: continue
                    try {
                        download(job, task)
                    } catch (e: Exception) {
                        if (!task.cancelled) {
                            task.state = "failed"
                            task.error = e.message ?: e.toString()
                        }
                    }
                    if (task.state == "running" || task.state == "queued") {
                        task.state = if (task.cancelled) "cancelled" else "success"
                    }
                }
            } finally {
                synchronized(this) {
                    worker = null
                    if (queue.isNotEmpty()) ensureWorker()
                }
                if (queue.isEmpty()) {
                    stopForeground(true)
                    stopSelf()
                }
            }
        }.also { it.start() }
    }

    private fun download(job: Job, task: HlsTask) {
        task.state = "running"
        val mediaUrl: String
        var playlist = fetchText(job.url, job.headers)
        var baseUrl = job.url
        if (playlist.contains("#EXT-X-STREAM-INF")) {
            var bestUri: String? = null
            var bestBandwidth = -1L
            var bestHasResolution = false
            var bestHasAudioGroup = false
            val lines = playlist.lines()
            for (i in lines.indices) {
                val line = lines[i].trim()
                if (!line.startsWith("#EXT-X-STREAM-INF")) continue
                val bandwidth = Regex("BANDWIDTH=(\\d+)").find(line)?.groupValues
                    ?.getOrNull(1)?.toLongOrNull() ?: 0L
                val hasResolution = line.contains("RESOLUTION=")
                val hasAudioGroup = line.contains("AUDIO=")
                var uri: String? = null
                for (j in i + 1 until lines.size) {
                    val next = lines[j].trim()
                    if (next.isEmpty() || next.startsWith("#")) continue
                    uri = next
                    break
                }
                if (uri == null) continue
                // Prefer a variant with a resolution (not an audio-only one).
                val better = when {
                    bestUri == null -> true
                    hasResolution && !bestHasResolution -> true
                    hasResolution == bestHasResolution && bandwidth >= bestBandwidth -> true
                    else -> false
                }
                if (better) {
                    bestBandwidth = bandwidth
                    bestHasResolution = hasResolution
                    bestHasAudioGroup = hasAudioGroup
                    bestUri = uri
                }
            }
            if (bestUri == null) throw IllegalStateException("Empty HLS master")
            // A separate audio rendition would produce a silent video: this
            // downloader cannot mux it, so refuse instead.
            if (bestHasAudioGroup && playlist.contains("#EXT-X-MEDIA:")) {
                throw IllegalStateException(
                    "This stream has a separate audio track; it cannot be downloaded with audio"
                )
            }
            baseUrl = resolve(baseUrl, bestUri)
            mediaUrl = baseUrl
            playlist = fetchText(mediaUrl, job.headers)
        } else {
            mediaUrl = job.url
        }

        val segments = mutableListOf<Segment>()
        var initUrl: String? = null
        var initOffset = 0L
        var initLength = -1L
        var keyUrl: String? = null
        var keyIv: ByteArray? = null
        var mediaSequence = 0L
        var pendingRange: Pair<Long, Long>? = null
        var rangeEnd = 0L
        for (raw in playlist.lines()) {
            val line = raw.trim()
            when {
                line.startsWith("#EXT-X-MEDIA-SEQUENCE:") -> {
                    mediaSequence = line.substringAfter(":").trim().toLongOrNull() ?: 0L
                }
                line.startsWith("#EXT-X-KEY:") -> {
                    val attrs = parseAttributes(line.substringAfter(":"))
                    val method = attrs["METHOD"] ?: "NONE"
                    if (method == "NONE") {
                        keyUrl = null
                        keyIv = null
                    } else if (method == "AES-128") {
                        keyUrl = attrs["URI"]?.let { resolve(mediaUrl, it) }
                        keyIv = attrs["IV"]?.removePrefix("0x")?.let { hexToBytes(it) }
                    }
                }
                line.startsWith("#EXT-X-MAP:") -> {
                    val attrs = parseAttributes(line.substringAfter(":"))
                    val uri = attrs["URI"] ?: continue
                    initUrl = resolve(mediaUrl, uri)
                    val range = attrs["BYTERANGE"]
                    if (range != null) {
                        val parts = range.split("@")
                        initLength = parts[0].toLongOrNull() ?: -1L
                        initOffset = parts.getOrNull(1)?.toLongOrNull() ?: 0L
                    }
                }
                line.startsWith("#EXT-X-BYTERANGE:") -> {
                    val parts = line.substringAfter(":").split("@")
                    val length = parts[0].toLongOrNull() ?: -1L
                    val offset = parts.getOrNull(1)?.toLongOrNull() ?: rangeEnd
                    pendingRange = Pair(offset, length)
                    rangeEnd = offset + length
                }
                line.isEmpty() || line.startsWith("#") -> {}
                else -> {
                    val range = pendingRange
                    pendingRange = null
                    segments.add(
                        Segment(
                            url = resolve(mediaUrl, line),
                            keyUrl = keyUrl,
                            iv = keyIv,
                            sequence = mediaSequence + segments.size,
                            rangeOffset = range?.first ?: 0L,
                            rangeLength = range?.second ?: -1L,
                        )
                    )
                }
            }
        }
        if (segments.isEmpty()) throw IllegalStateException("No HLS segments")

        task.total = segments.size + if (initUrl != null) 1 else 0
        task.received = 0
        val dir = File(getExternalFilesDir(Environment.DIRECTORY_DOWNLOADS), job.folder)
        if (!dir.exists()) dir.mkdirs()
        val part = File(dir, "${job.fileName}.part")
        val output = FileOutputStream(part)
        val keys = HashMap<String, ByteArray>()
        try {
            if (initUrl != null) {
                val bytes = fetchBytes(initUrl!!, job.headers, initOffset, initLength)
                output.write(bytes)
                task.received++
                notifyProgress(job.title, task)
            }
            for (segment in segments) {
                if (task.cancelled) throw IllegalStateException("Cancelled")
                val raw = fetchBytes(
                    segment.url,
                    job.headers,
                    segment.rangeOffset,
                    segment.rangeLength,
                )
                val data = if (segment.keyUrl == null) {
                    raw
                } else {
                    val key = keys[segment.keyUrl!!]
                        ?: fetchBytes(segment.keyUrl!!, job.headers).also {
                            keys[segment.keyUrl!!] = it
                        }
                    val iv = segment.iv ?: sequenceIv(segment.sequence)
                    decryptAes128(raw, key, iv)
                }
                output.write(data)
                task.received++
                notifyProgress(job.title, task)
            }
        } finally {
            output.close()
            if (task.cancelled) part.delete()
        }
        val finalName = if (initUrl != null) "${job.fileName}.mp4" else "${job.fileName}.ts"
        val target = File(dir, finalName)
        if (target.exists()) target.delete()
        part.renameTo(target)
        task.path = target.absolutePath
        task.state = "success"
    }

    private fun notifyProgress(title: String, task: HlsTask) {
        val percent = if (task.total > 0) {
            (task.received * 100 / task.total)
        } else {
            0
        }
        val manager = getSystemService(NotificationManager::class.java)
        manager.notify(
            NOTIFICATION_ID,
            buildNotification("$title ($percent%)", percent, false),
        )
    }

    private fun buildNotification(
        text: String,
        progress: Int,
        indeterminate: Boolean,
    ): Notification {
        if (Build.VERSION.SDK_INT >= 26) {
            val manager = getSystemService(NotificationManager::class.java)
            if (manager.getNotificationChannel(CHANNEL_ID) == null) {
                manager.createNotificationChannel(
                    NotificationChannel(
                        CHANNEL_ID,
                        "Media downloads",
                        NotificationManager.IMPORTANCE_LOW,
                    )
                )
            }
            return Notification.Builder(this, CHANNEL_ID)
                .setContentTitle("BuckMe download")
                .setContentText(text)
                .setSmallIcon(android.R.drawable.stat_sys_download)
                .setProgress(100, progress, indeterminate)
                .setOngoing(true)
                .build()
        }
        return Notification.Builder(this)
            .setContentTitle("BuckMe download")
            .setContentText(text)
            .setSmallIcon(android.R.drawable.stat_sys_download)
            .setProgress(100, progress, indeterminate)
            .setOngoing(true)
            .build()
    }

    private fun fetchText(url: String, headers: Map<String, String>): String {
        val bytes = fetchBytes(url, headers)
        return String(bytes, Charsets.UTF_8)
    }

    private fun fetchBytes(
        url: String,
        headers: Map<String, String>,
        rangeOffset: Long = 0L,
        rangeLength: Long = -1L,
    ): ByteArray {
        var attempt = 0
        while (true) {
            attempt++
            var connection: HttpURLConnection? = null
            try {
                connection = URL(url).openConnection() as HttpURLConnection
                connection.connectTimeout = 15000
                connection.readTimeout = 30000
                connection.instanceFollowRedirects = true
                for ((key, value) in headers) {
                    if (key.isNotEmpty() && value.isNotEmpty()) {
                        connection.setRequestProperty(key, value)
                    }
                }
                if (rangeLength >= 0) {
                    connection.setRequestProperty(
                        "Range",
                        "bytes=$rangeOffset-${rangeOffset + rangeLength - 1}",
                    )
                }
                val code = connection.responseCode
                if (code !in 200..299) throw IllegalStateException("HTTP $code")
                return connection.inputStream.use { it.readBytes() }
            } catch (e: Exception) {
                if (attempt >= 3) throw e
                Thread.sleep(600L * attempt)
            } finally {
                connection?.disconnect()
            }
        }
    }

    private fun decryptAes128(data: ByteArray, key: ByteArray, iv: ByteArray): ByteArray {
        val cipher = Cipher.getInstance("AES/CBC/PKCS5Padding")
        cipher.init(
            Cipher.DECRYPT_MODE,
            SecretKeySpec(key, "AES"),
            IvParameterSpec(iv),
        )
        return cipher.doFinal(data)
    }

    /// AES-128 IV when the playlist has none: the segment sequence number as a
    /// 16-byte big-endian integer.
    private fun sequenceIv(sequence: Long): ByteArray {
        val iv = ByteArray(16)
        var value = sequence
        for (i in 15 downTo 8) {
            iv[i] = (value and 0xff).toByte()
            value = value shr 8
        }
        return iv
    }

    private fun parseAttributes(text: String): Map<String, String> {
        val out = HashMap<String, String>()
        val pattern = Regex("([A-Z0-9-]+)=(\"[^\"]*\"|[^,]*)")
        for (match in pattern.findAll(text)) {
            val key = match.groupValues[1]
            val value = match.groupValues[2].trim().trim('"')
            out[key] = value
        }
        return out
    }

    private fun resolve(base: String, relative: String): String {
        return try {
            URI(base).resolve(relative).toString()
        } catch (_: Exception) {
            relative
        }
    }

    private fun hexToBytes(hex: String): ByteArray {
        val clean = if (hex.length % 2 == 0) hex else "0$hex"
        return ByteArray(clean.length / 2) { i ->
            clean.substring(i * 2, i * 2 + 2).toInt(16).toByte()
        }
    }
}
