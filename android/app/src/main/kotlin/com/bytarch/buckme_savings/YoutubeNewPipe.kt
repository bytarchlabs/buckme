package com.bytarch.buckme_savings

import org.schabi.newpipe.extractor.NewPipe
import org.schabi.newpipe.extractor.ServiceList
import org.schabi.newpipe.extractor.downloader.Downloader
import org.schabi.newpipe.extractor.downloader.Request
import org.schabi.newpipe.extractor.downloader.Response
import org.schabi.newpipe.extractor.stream.StreamInfo
import java.net.HttpURLConnection
import java.net.URL

/**
 * A minimal NewPipe downloader over HttpURLConnection: NewPipeExtractor
 * needs one to fetch YouTube pages and manifests.
 */
class HttpDownloader : Downloader() {
    override fun execute(request: Request): Response {
        val connection = URL(request.url()).openConnection() as HttpURLConnection
        connection.requestMethod = request.httpMethod()
        connection.connectTimeout = 20000
        connection.readTimeout = 30000
        connection.instanceFollowRedirects = true
        request.headers().forEach { (name, values) ->
            connection.setRequestProperty(name, values.joinToString(","))
        }
        val data = request.dataToSend()
        if (data != null) {
            connection.doOutput = true
            connection.outputStream.use { it.write(data) }
        }
        val code = connection.responseCode
        val message = connection.responseMessage ?: ""
        val headers = HashMap<String, List<String>>()
        for ((name, values) in connection.headerFields) {
            if (name != null && values != null) headers[name] = values
        }
        val stream = if (code in 200..299) connection.inputStream else connection.errorStream
        val body = stream?.bufferedReader()?.use { it.readText() } ?: ""
        val latestUrl = connection.url.toString()
        connection.disconnect()
        return Response(code, message, headers, body, latestUrl)
    }
}

/**
 * Resolves a YouTube URL with NewPipeExtractor (the library CloudStream's
 * YouTube extractor uses), so signature-ciphered streams work.
 */
object YoutubeNewPipe {
    private var initialized = false

    @Synchronized
    private fun ensureInit() {
        if (initialized) return
        NewPipe.init(HttpDownloader())
        initialized = true
    }

    /** Every playable stream of [url], best first. */
    fun resolve(url: String): List<Map<String, Any?>> {
        ensureInit()
        val info = StreamInfo.getInfo(ServiceList.YouTube, url)
        val out = ArrayList<Map<String, Any?>>()

        fun add(link: String?, label: String, quality: Int, m3u8: Boolean) {
            if (link.isNullOrEmpty()) return
            out.add(
                mapOf(
                    "url" to link,
                    "label" to label,
                    "quality" to quality,
                    "isM3u8" to m3u8,
                ),
            )
        }

        fun heightOf(resolution: String?): Int =
            resolution?.takeWhile { it.isDigit() }?.toIntOrNull() ?: 0

        info.videoStreams.forEach { stream ->
            val height = heightOf(stream.resolution)
            add(stream.content, if (height > 0) "YouTube ${height}p" else "YouTube",
                height, false)
        }
        val hls = info.hlsUrl
        if (!hls.isNullOrEmpty()) add(hls, "YouTube HLS", 0, true)
        // The DASH manifest carries the video and audio tracks together, so
        // ExoPlayer can play them in sync.
        val dash = info.dashMpdUrl
        if (!dash.isNullOrEmpty()) add(dash, "YouTube DASH", 0, false)
        // Separate renditions last: no engine here can mux them, so they are
        // only a manual fallback.
        info.videoOnlyStreams.forEach { stream ->
            val height = heightOf(stream.resolution)
            add(stream.content,
                if (height > 0) "YouTube ${height}p (video only)"
                else "YouTube (video only)",
                -1, false)
        }
        info.audioStreams.forEach { stream ->
            add(stream.content, "YouTube audio", -1, false)
        }
        android.util.Log.d("YoutubeNewPipe", "resolved ${out.size} links")
        return out
    }
}
