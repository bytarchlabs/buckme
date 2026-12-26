// Downloads an HLS stream as one playable file (foreground service).
//
// Android's DownloadManager cannot save an HLS playlist: it would only store
// the .m3u8 text. This service fetches the playlist, downloads every segment
// (AES-128 decrypted when the playlist asks for it), concatenates them and -
// when the stream has a separate audio rendition - muxes the audio and video
// tracks into one MP4 with MediaExtractor/MediaMuxer, so the saved file always
// plays with sound.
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
import android.media.MediaCodec
import android.media.MediaExtractor
import android.media.MediaFormat
import android.media.MediaMuxer
import android.os.Build
import android.os.Environment
import android.os.IBinder
import java.io.File
import java.io.FileOutputStream
import java.io.OutputStream
import java.net.HttpURLConnection
import java.net.URI
import java.net.URL
import java.nio.ByteBuffer
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.ConcurrentLinkedQueue
import javax.crypto.Cipher
import javax.crypto.spec.IvParameterSpec
import javax.crypto.spec.SecretKeySpec
import kotlin.math.max
import kotlin.math.min

/// One HLS download as seen by the UI.
class HlsTask(val id: String) {
    @Volatile var state: String = "queued"
    @Volatile var received: Int = 0
    @Volatile var total: Int = 0
    @Volatile var bytes: Long = 0
    @Volatile var path: String? = null
    @Volatile var error: String? = null
    @Volatile var cancelled: Boolean = false
    @Volatile var paused: Boolean = false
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
        const val ACTION_PAUSE = "com.bytarch.buckme_savings.HLS_PAUSE"
        const val ACTION_RESUME = "com.bytarch.buckme_savings.HLS_RESUME"
        const val ACTION_STOP = "com.bytarch.buckme_savings.HLS_STOP"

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

    private class Playlist(
        val segments: List<Segment>,
        val initUrl: String?,
        val initOffset: Long,
        val initLength: Long,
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
        val action = intent?.action
        if (action == ACTION_PAUSE || action == ACTION_RESUME || action == ACTION_STOP) {
            val id = intent.getStringExtra(EXTRA_ID) ?: ""
            val task = tasks[id]
            if (task != null) {
                when (action) {
                    ACTION_PAUSE -> task.paused = true
                    ACTION_RESUME -> task.paused = false
                    ACTION_STOP -> task.cancelled = true
                }
                val percent =
                    if (task.total > 0) task.received * 100 / task.total else 0
                getSystemService(NotificationManager::class.java).notify(
                    NOTIFICATION_ID,
                    buildNotification(task, progressText(task), percent),
                )
            }
            return START_NOT_STICKY
        }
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
        startForegroundCompat(
            buildNotification(null, "Preparing download…", 0, true)
        )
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
        var playlist = fetchText(job.url, job.headers)
        var mediaUrl = job.url
        var audioUrl: String? = null
        if (playlist.contains("#EXT-X-STREAM-INF")) {
            var bestUri: String? = null
            var bestBandwidth = -1L
            var bestHasResolution = false
            var bestHasAvc = false
            var bestAudioGroup: String? = null
            val lines = playlist.lines()
            for (i in lines.indices) {
                val line = lines[i].trim()
                if (!line.startsWith("#EXT-X-STREAM-INF")) continue
                val attributes = parseAttributes(line.substringAfter(":"))
                val bandwidth = attributes["BANDWIDTH"]?.toLongOrNull() ?: 0L
                val hasResolution = attributes.containsKey("RESOLUTION")
                // H.264 is the one video codec MediaMuxer reliably writes to
                // MP4 alongside AAC; YouTube also offers VP9/AV1 variants.
                val hasAvc = attributes["CODECS"]?.contains("avc1") == true
                val audioGroup = attributes["AUDIO"]
                var uri: String? = null
                for (j in i + 1 until lines.size) {
                    val next = lines[j].trim()
                    if (next.isEmpty() || next.startsWith("#")) continue
                    uri = next
                    break
                }
                if (uri == null) continue
                // Prefer H.264, then a variant with a resolution (not an
                // audio-only one), then the highest bandwidth.
                val better = when {
                    bestUri == null -> true
                    hasAvc && !bestHasAvc -> true
                    hasAvc == bestHasAvc && hasResolution && !bestHasResolution -> true
                    hasAvc == bestHasAvc &&
                        hasResolution == bestHasResolution &&
                        bandwidth >= bestBandwidth -> true
                    else -> false
                }
                if (better) {
                    bestBandwidth = bandwidth
                    bestHasResolution = hasResolution
                    bestHasAvc = hasAvc
                    bestAudioGroup = audioGroup
                    bestUri = uri
                }
            }
            if (bestUri == null) throw IllegalStateException("Empty HLS master")
            mediaUrl = resolve(mediaUrl, bestUri)
            playlist = fetchText(mediaUrl, job.headers)
            audioUrl = audioRendition(lines, bestAudioGroup, mediaUrl)
        }

        val video = parsePlaylist(playlist, mediaUrl)
        if (video.segments.isEmpty()) throw IllegalStateException("No HLS segments")
        var audio: Playlist? = null
        if (audioUrl != null) {
            try {
                audio = parsePlaylist(
                    fetchText(audioUrl, job.headers),
                    audioUrl,
                )
            } catch (_: Exception) {
                audio = null
            }
        }
        task.total = video.segments.size + (audio?.segments?.size ?: 0)
        task.received = 0

        val dir = File(getExternalFilesDir(Environment.DIRECTORY_DOWNLOADS), job.folder)
        if (!dir.exists()) dir.mkdirs()
        val videoPart = File(dir, "${job.fileName}.video.part")
        val audioPart = File(dir, "${job.fileName}.audio.part")
        val keys = HashMap<String, ByteArray>()
        writePlaylist(video, job.headers, videoPart, keys, task)
        if (audio != null) {
            writePlaylist(audio, job.headers, audioPart, keys, task)
        }
        // The video rendition may already carry audio; muxing the audio group
        // on top of it would add a second audio track.
        val videoHasAudio = audio != null && hasTrack(videoPart, "audio/")
        if (audio != null && !videoHasAudio) {
            // Mux both tracks into one MP4 so the saved file has sound.
            val target = File(dir, "${job.fileName}.mp4")
            if (target.exists()) target.delete()
            mux(videoPart, audioPart, target)
            videoPart.delete()
            audioPart.delete()
            task.path = target.absolutePath
        } else {
            if (audio != null) audioPart.delete()
            val finalName = if (video.initUrl != null) {
                "${job.fileName}.mp4"
            } else {
                "${job.fileName}.ts"
            }
            val target = File(dir, finalName)
            if (target.exists()) target.delete()
            videoPart.renameTo(target)
            task.path = target.absolutePath
        }
        task.state = "success"
    }

    /// Whether [file] has a track whose mime starts with [prefix].
    private fun hasTrack(file: File, prefix: String): Boolean {
        val extractor = MediaExtractor()
        return try {
            extractor.setDataSource(file.absolutePath)
            (0 until extractor.trackCount).any {
                extractor.getTrackFormat(it)
                    .getString(MediaFormat.KEY_MIME)
                    ?.startsWith(prefix) == true
            }
        } catch (_: Exception) {
            false
        } finally {
            extractor.release()
        }
    }

    /// The audio playlist of the chosen variant's AUDIO group, if any.
    private fun audioRendition(
        masterLines: List<String>,
        group: String?,
        base: String,
    ): String? {
        if (group.isNullOrEmpty()) return null
        var fallback: String? = null
        for (line in masterLines) {
            val trimmed = line.trim()
            if (!trimmed.startsWith("#EXT-X-MEDIA:")) continue
            val attributes = parseAttributes(trimmed.substringAfter(":"))
            if (attributes["TYPE"] != "AUDIO") continue
            if (attributes["GROUP-ID"] != group) continue
            val uri = attributes["URI"] ?: continue
            val resolved = resolve(base, uri)
            if (attributes["DEFAULT"] == "YES") return resolved
            if (fallback == null) fallback = resolved
        }
        return fallback
    }

    private fun parsePlaylist(text: String, baseUrl: String): Playlist {
        val segments = mutableListOf<Segment>()
        var initUrl: String? = null
        var initOffset = 0L
        var initLength = -1L
        var keyUrl: String? = null
        var keyIv: ByteArray? = null
        var mediaSequence = 0L
        var pendingRange: Pair<Long, Long>? = null
        var rangeEnd = 0L
        for (raw in text.lines()) {
            val line = raw.trim()
            when {
                line.startsWith("#EXT-X-MEDIA-SEQUENCE:") -> {
                    mediaSequence = line.substringAfter(":").trim().toLongOrNull() ?: 0L
                }
                line.startsWith("#EXT-X-KEY:") -> {
                    val attributes = parseAttributes(line.substringAfter(":"))
                    when (attributes["METHOD"] ?: "NONE") {
                        "AES-128" -> {
                            keyUrl = attributes["URI"]?.let { resolve(baseUrl, it) }
                            keyIv = attributes["IV"]?.removePrefix("0x")
                                ?.let { hexToBytes(it) }
                        }
                        else -> {
                            keyUrl = null
                            keyIv = null
                        }
                    }
                }
                line.startsWith("#EXT-X-MAP:") -> {
                    val attributes = parseAttributes(line.substringAfter(":"))
                    val uri = attributes["URI"] ?: continue
                    initUrl = resolve(baseUrl, uri)
                    val range = attributes["BYTERANGE"]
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
                            url = resolve(baseUrl, line),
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
        return Playlist(segments, initUrl, initOffset, initLength)
    }

    private fun writePlaylist(
        playlist: Playlist,
        headers: Map<String, String>,
        target: File,
        keys: MutableMap<String, ByteArray>,
        task: HlsTask,
    ) {
        val output = FileOutputStream(target)
        try {
            val initUrl = playlist.initUrl
            if (initUrl != null) {
                val bytes =
                    fetchBytes(initUrl, headers, playlist.initOffset, playlist.initLength)
                output.write(bytes)
                task.bytes += bytes.size
                task.received++
                notifyProgress(task)
            }
            for (segment in playlist.segments) {
                // Pause from the notification waits here; stop aborts.
                while (task.paused && !task.cancelled) Thread.sleep(200)
                if (task.cancelled) throw IllegalStateException("Cancelled")
                val raw = fetchBytes(
                    segment.url,
                    headers,
                    segment.rangeOffset,
                    segment.rangeLength,
                )
                val keyUrl = segment.keyUrl
                val data = if (keyUrl == null) {
                    raw
                } else {
                    val key = keys[keyUrl] ?: fetchBytes(keyUrl, headers).also {
                        keys[keyUrl] = it
                    }
                    val iv = segment.iv ?: sequenceIv(segment.sequence)
                    decryptAes128(raw, key, iv)
                }
                output.write(data)
                task.bytes += data.size
                task.received++
                notifyProgress(task)
            }
        } finally {
            output.close()
            if (task.cancelled) target.delete()
        }
    }

    /// Combines the video-only and audio-only files into one MP4 track pair.
    private fun mux(videoFile: File, audioFile: File, target: File) {
        val videoExtractor = MediaExtractor()
        val audioExtractor = MediaExtractor()
        val muxer = MediaMuxer(
            target.absolutePath,
            MediaMuxer.OutputFormat.MUXER_OUTPUT_MPEG_4,
        )
        try {
            videoExtractor.setDataSource(videoFile.absolutePath)
            audioExtractor.setDataSource(audioFile.absolutePath)
            val videoTrack = firstTrack(videoExtractor, "video/")
            val audioTrack = firstTrack(audioExtractor, "audio/")
            videoExtractor.selectTrack(videoTrack)
            audioExtractor.selectTrack(audioTrack)
            val videoFormat = videoExtractor.getTrackFormat(videoTrack)
            val audioFormat = audioExtractor.getTrackFormat(audioTrack)
            val videoMime = videoFormat.getString(MediaFormat.KEY_MIME) ?: "video"
            val audioMime = audioFormat.getString(MediaFormat.KEY_MIME) ?: "audio"
            val videoOut = try {
                muxer.addTrack(videoFormat)
            } catch (e: Exception) {
                throw IllegalStateException(
                    "Failed to add the video track ($videoMime) to the muxer",
                    e,
                )
            }
            val audioOut = try {
                muxer.addTrack(audioFormat)
            } catch (e: Exception) {
                throw IllegalStateException(
                    "Failed to add the audio track ($audioMime) to the muxer",
                    e,
                )
            }
            muxer.start()
            val videoBuffer = newBuffer(videoFormat)
            val audioBuffer = newBuffer(audioFormat)
            val videoInfo = MediaCodec.BufferInfo()
            val audioInfo = MediaCodec.BufferInfo()
            // Both tracks share the media timeline; align their first
            // timestamps so the muxed file keeps the original sync.
            val videoStart = videoExtractor.sampleTime
            val audioStart = audioExtractor.sampleTime
            var offset = 0L
            if (videoStart >= 0 && audioStart >= 0) {
                offset = min(videoStart, audioStart)
            }
            var videoDone = videoExtractor.sampleSize < 0
            var audioDone = audioExtractor.sampleSize < 0
            while (!videoDone || !audioDone) {
                val videoTime =
                    if (videoDone) Long.MAX_VALUE else videoExtractor.sampleTime
                val audioTime =
                    if (audioDone) Long.MAX_VALUE else audioExtractor.sampleTime
                if (videoTime <= audioTime) {
                    val size = videoExtractor.readSampleData(videoBuffer, 0)
                    if (size < 0) {
                        videoDone = true
                    } else {
                        fillInfo(videoInfo, size, videoExtractor)
                        videoInfo.presentationTimeUs =
                            max(0L, videoInfo.presentationTimeUs - offset)
                        videoBuffer.position(0)
                        videoBuffer.limit(size)
                        muxer.writeSampleData(videoOut, videoBuffer, videoInfo)
                        if (!videoExtractor.advance()) videoDone = true
                    }
                } else {
                    val size = audioExtractor.readSampleData(audioBuffer, 0)
                    if (size < 0) {
                        audioDone = true
                    } else {
                        fillInfo(audioInfo, size, audioExtractor)
                        audioInfo.presentationTimeUs =
                            max(0L, audioInfo.presentationTimeUs - offset)
                        audioBuffer.position(0)
                        audioBuffer.limit(size)
                        muxer.writeSampleData(audioOut, audioBuffer, audioInfo)
                        if (!audioExtractor.advance()) audioDone = true
                    }
                }
            }
            muxer.stop()
        } finally {
            try {
                muxer.release()
            } catch (_: Exception) {
            }
            videoExtractor.release()
            audioExtractor.release()
            if (!target.exists()) throw IllegalStateException("Muxing failed")
        }
    }

    private fun firstTrack(extractor: MediaExtractor, prefix: String): Int {
        for (i in 0 until extractor.trackCount) {
            val mime = extractor.getTrackFormat(i).getString(MediaFormat.KEY_MIME)
            if (mime?.startsWith(prefix) == true) return i
        }
        throw IllegalStateException("No $prefix track in the downloaded stream")
    }

    private fun newBuffer(format: MediaFormat): ByteBuffer {
        val size = if (format.containsKey(MediaFormat.KEY_MAX_INPUT_SIZE)) {
            format.getInteger(MediaFormat.KEY_MAX_INPUT_SIZE)
        } else {
            0
        }
        return ByteBuffer.allocateDirect(max(size, 1 shl 20))
    }

    private fun fillInfo(
        info: MediaCodec.BufferInfo,
        size: Int,
        extractor: MediaExtractor,
    ) {
        info.offset = 0
        info.size = size
        info.presentationTimeUs = extractor.sampleTime
        info.flags = if (extractor.sampleFlags and
            MediaExtractor.SAMPLE_FLAG_SYNC != 0
        ) {
            MediaCodec.BUFFER_FLAG_KEY_FRAME
        } else {
            0
        }
    }

    private fun notifyProgress(task: HlsTask) {
        val percent = if (task.total > 0) task.received * 100 / task.total else 0
        val manager = getSystemService(NotificationManager::class.java)
        manager.notify(
            NOTIFICATION_ID,
            buildNotification(
                task,
                progressText(task),
                percent,
                task.total <= 0,
            ),
        )
    }

    private var lastBytes = 0L
    private var lastAt = 0L
    private var lastSpeedText = ""

    private fun progressText(task: HlsTask): String {
        val percent = if (task.total > 0) task.received * 100 / task.total else 0
        val head = if (task.paused) "Paused ($percent%)" else "Downloading ($percent%)"
        val mb = "%.1f".format(task.bytes / 1000000.0)
        return "$head - $mb MB${speedText(task)}"
    }

    private fun speedText(task: HlsTask): String {
        val now = System.currentTimeMillis()
        val dt = now - lastAt
        if (lastAt == 0L || dt >= 900) {
            val delta = task.bytes - lastBytes
            val speed = if (dt > 0) delta * 1000 / dt else 0L
            lastBytes = task.bytes
            lastAt = now
            lastSpeedText =
                if (speed > 0) " - ${"%.1f".format(speed / 1000000.0)} MB/s" else ""
        }
        return lastSpeedText
    }

    private fun actionIntent(
        id: String,
        action: String,
        code: Int,
    ): android.app.PendingIntent {
        val intent = Intent(this, HlsDownloadService::class.java).apply {
            this.action = action
            putExtra(EXTRA_ID, id)
        }
        val flags = android.app.PendingIntent.FLAG_UPDATE_CURRENT or
            android.app.PendingIntent.FLAG_IMMUTABLE
        return android.app.PendingIntent.getService(this, code, intent, flags)
    }

    private fun buildNotification(
        task: HlsTask?,
        text: String,
        progress: Int,
        indeterminate: Boolean = false,
    ): Notification {
        val builder = if (Build.VERSION.SDK_INT >= 26) {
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
            Notification.Builder(this, CHANNEL_ID)
        } else {
            Notification.Builder(this)
        }
        builder
            .setContentTitle("BuckMe download")
            .setContentText(text)
            .setSmallIcon(android.R.drawable.stat_sys_download)
            .setProgress(100, progress, indeterminate)
            .setOngoing(true)
            .setOnlyAlertOnce(true)
        if (task != null && !task.cancelled) {
            if (task.paused) {
                builder.addAction(
                    Notification.Action.Builder(
                        android.R.drawable.ic_media_play,
                        "Resume",
                        actionIntent(task.id, ACTION_RESUME, 1),
                    ).build()
                )
            } else {
                builder.addAction(
                    Notification.Action.Builder(
                        android.R.drawable.ic_media_pause,
                        "Pause",
                        actionIntent(task.id, ACTION_PAUSE, 2),
                    ).build()
                )
            }
            builder.addAction(
                Notification.Action.Builder(
                    android.R.drawable.ic_menu_close_clear_cancel,
                    "Stop",
                    actionIntent(task.id, ACTION_STOP, 3),
                ).build()
            )
        }
        return builder.build()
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
