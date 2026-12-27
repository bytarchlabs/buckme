package com.bytarch.buckme_savings

import android.annotation.SuppressLint
import android.app.DownloadManager
import android.app.PictureInPictureParams
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.os.Handler
import android.os.Looper
import android.provider.Settings
import android.util.Rational
import android.webkit.WebResourceRequest
import android.webkit.WebResourceResponse
import android.webkit.WebView
import android.webkit.WebViewClient
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File

class MainActivity : FlutterActivity() {
    private val updateChannel = "com.bytarch.buckme_savings/updater"
    private val downloadChannel = "com.bytarch.buckme_savings/downloads"
    private val youtubeChannel = "com.bytarch.buckme_savings/youtube"
    private val pipChannel = "com.bytarch.buckme_savings/pip"
    private val snifferChannel = "com.bytarch.buckme_savings/stream_sniffer"

    // The headless WebView used to sniff a stream url out of a JS player.
    private var snifferWebView: WebView? = null
    private var snifferResult: MethodChannel.Result? = null
    private val snifferHandler = Handler(Looper.getMainLooper())
    private var snifferTimeout: Runnable? = null

    // A second headless WebView that returns the finished page (used to read
    // through a Cloudflare challenge).
    private var fetcherWebView: WebView? = null
    private var fetcherResult: MethodChannel.Result? = null
    private var fetcherTimeout: Runnable? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            downloadChannel
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "enqueue" -> {
                    val url = call.argument<String>("url")
                    val fileName = call.argument<String>("fileName")
                    val title = call.argument<String>("title") ?: "BuckMe model"
                    val folder = call.argument<String>("folder") ?: "models"
                    if (url.isNullOrEmpty() || fileName.isNullOrEmpty()) {
                        result.error("BAD_ARGS", "url and fileName are required", null)
                        return@setMethodCallHandler
                    }
                    try {
                        val dm = getSystemService(Context.DOWNLOAD_SERVICE) as DownloadManager
                        val request = DownloadManager.Request(Uri.parse(url))
                            .setTitle(title)
                            .setDescription("Downloading…")
                            .setNotificationVisibility(
                                DownloadManager.Request.VISIBILITY_VISIBLE_NOTIFY_COMPLETED
                            )
                            .setDestinationInExternalFilesDir(
                                this,
                                Environment.DIRECTORY_DOWNLOADS,
                                "$folder/$fileName"
                            )
                        // Media streams often need the extractor's headers
                        // (Referer, User-Agent, Cookie).
                        val rawHeaders =
                            (call.arguments as? Map<*, *>)?.get("headers") as? Map<*, *>
                        rawHeaders?.forEach { key, value ->
                            val name = key?.toString() ?: ""
                            val text = value?.toString() ?: ""
                            if (name.isNotEmpty() && text.isNotEmpty()) {
                                request.addRequestHeader(name, text)
                            }
                        }
                        val id = dm.enqueue(request)
                        result.success(id)
                    } catch (e: Exception) {
                        result.error("ENQUEUE_FAILED", e.message, null)
                    }
                }

                "status" -> {
                    val id = (call.argument<Number>("id"))?.toLong()
                    if (id == null) {
                        result.error("BAD_ARGS", "id is required", null)
                        return@setMethodCallHandler
                    }
                    try {
                        val dm = getSystemService(Context.DOWNLOAD_SERVICE) as DownloadManager
                        val query = DownloadManager.Query().setFilterById(id)
                        val cursor: android.database.Cursor? = dm.query(query)
                        if (cursor == null) {
                            result.success(
                                mapOf("state" to "missing", "received" to 0L, "total" to 0L)
                            )
                            return@setMethodCallHandler
                        }
                        cursor.use { c ->
                            if (!c.moveToFirst()) {
                                result.success(
                                    mapOf("state" to "missing", "received" to 0L, "total" to 0L)
                                )
                                return@use
                            }
                            val status = c.getInt(
                                c.getColumnIndexOrThrow(DownloadManager.COLUMN_STATUS)
                            )
                            val received = c.getLong(
                                c.getColumnIndexOrThrow(DownloadManager.COLUMN_BYTES_DOWNLOADED_SO_FAR)
                            )
                            val total = c.getLong(
                                c.getColumnIndexOrThrow(DownloadManager.COLUMN_TOTAL_SIZE_BYTES)
                            )
                            val state = when (status) {
                                DownloadManager.STATUS_SUCCESSFUL -> "success"
                                DownloadManager.STATUS_FAILED -> "failed"
                                DownloadManager.STATUS_PAUSED -> "paused"
                                DownloadManager.STATUS_RUNNING -> "running"
                                DownloadManager.STATUS_PENDING -> "pending"
                                else -> "unknown"
                            }
                            result.success(
                                mapOf(
                                    "state" to state,
                                    "received" to received,
                                    "total" to total
                                )
                            )
                        }
                    } catch (e: Exception) {
                        result.error("STATUS_FAILED", e.message, null)
                    }
                }

                "localPath" -> {
                    val id = (call.argument<Number>("id"))?.toLong()
                    val fileName = call.argument<String>("fileName")
                    val folder = call.argument<String>("folder") ?: "models"
                    if (id == null || fileName.isNullOrEmpty()) {
                        result.error("BAD_ARGS", "id and fileName are required", null)
                        return@setMethodCallHandler
                    }
                    val file = File(
                        getExternalFilesDir(Environment.DIRECTORY_DOWNLOADS),
                        "$folder/$fileName"
                    )
                    result.success(if (file.exists()) file.absolutePath else null)
                }

                "delete" -> {
                    val id = (call.argument<Number>("id"))?.toLong()
                    val fileName = call.argument<String>("fileName")
                    val folder = call.argument<String>("folder") ?: "models"
                    try {
                        if (id != null) {
                            val dm = getSystemService(Context.DOWNLOAD_SERVICE) as DownloadManager
                            dm.remove(id)
                        }
                        if (!fileName.isNullOrEmpty()) {
                            val file = File(
                                getExternalFilesDir(Environment.DIRECTORY_DOWNLOADS),
                                "$folder/$fileName"
                            )
                            if (file.exists()) file.delete()
                        }
                        result.success(true)
                    } catch (e: Exception) {
                        result.error("DELETE_FAILED", e.message, null)
                    }
                }

                "enqueueHls" -> {
                    val id = call.argument<String>("id")
                    val url = call.argument<String>("url")
                    val fileName = call.argument<String>("fileName")
                    val folder = call.argument<String>("folder") ?: "media"
                    val title = call.argument<String>("title") ?: "BuckMe download"
                    if (id.isNullOrEmpty() || url.isNullOrEmpty() || fileName.isNullOrEmpty()) {
                        result.error("BAD_ARGS", "id, url and fileName are required", null)
                        return@setMethodCallHandler
                    }
                    val headers = HashMap<String, String>()
                    ((call.arguments as? Map<*, *>)?.get("headers") as? Map<*, *>)
                        ?.forEach { key, value ->
                            headers[key.toString()] = value.toString()
                        }
                    try {
                        val intent = Intent(this, HlsDownloadService::class.java).apply {
                            putExtra(HlsDownloadService.EXTRA_ID, id)
                            putExtra(HlsDownloadService.EXTRA_URL, url)
                            putExtra(HlsDownloadService.EXTRA_FILE_NAME, fileName)
                            putExtra(HlsDownloadService.EXTRA_FOLDER, folder)
                            putExtra(HlsDownloadService.EXTRA_TITLE, title)
                            putExtra(HlsDownloadService.EXTRA_HEADERS, headers)
                        }
                        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                            startForegroundService(intent)
                        } else {
                            startService(intent)
                        }
                        result.success(id)
                    } catch (e: Exception) {
                        result.error("ENQUEUE_FAILED", e.message, null)
                    }
                }

                "hlsStatus" -> {
                    val id = call.argument<String>("id") ?: ""
                    val task = HlsDownloadService.tasks[id]
                    result.success(
                        mapOf(
                            "state" to (task?.state ?: "missing"),
                            "received" to (task?.received ?: 0),
                            "total" to (task?.total ?: 0),
                            "bytes" to (task?.bytes ?: 0L),
                            "paused" to (task?.paused ?: false),
                            "path" to task?.path,
                            "error" to task?.error
                        )
                    )
                }

                "hlsDelete" -> {
                    val id = call.argument<String>("id") ?: ""
                    val path = call.argument<String>("path")
                    val task = HlsDownloadService.tasks[id]
                    if (task != null) task.cancelled = true
                    if (!path.isNullOrEmpty()) {
                        try {
                            File(path).delete()
                        } catch (_: Exception) {
                        }
                    }
                    result.success(true)
                }

                "hlsAction" -> {
                    val id = call.argument<String>("id") ?: ""
                    val action = call.argument<String>("action") ?: ""
                    val task = HlsDownloadService.tasks[id]
                    if (task != null) {
                        when (action) {
                            "pause" -> task.paused = true
                            "resume" -> task.paused = false
                            "stop" -> task.cancelled = true
                        }
                    }
                    result.success(true)
                }

                "cancel" -> {
                    val id = (call.argument<Number>("id"))?.toLong()
                    if (id != null) {
                        val dm = getSystemService(Context.DOWNLOAD_SERVICE) as DownloadManager
                        dm.remove(id)
                    }
                    result.success(true)
                }

                else -> result.notImplemented()
            }
        }
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            updateChannel
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "canInstall" -> {
                    val allowed = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                        packageManager.canRequestPackageInstalls()
                    } else {
                        true
                    }
                    result.success(allowed)
                }

                "openInstallSettings" -> {
                    try {
                        val uri = Uri.parse("package:$packageName")
                        val intent = Intent(
                            Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                            uri
                        )
                        intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                        startActivity(intent)
                        result.success(true)
                    } catch (e: Exception) {
                        result.error("SETTINGS_FAILED", e.message, null)
                    }
                }

                "install" -> {
                    val path = call.argument<String>("path")
                    if (path.isNullOrEmpty()) {
                        result.error("NO_PATH", "Missing APK path", null)
                        return@setMethodCallHandler
                    }
                    try {
                        val apk = File(path)
                        if (!apk.exists()) {
                            result.error("NO_FILE", "APK not found", null)
                            return@setMethodCallHandler
                        }
                        val uri = FileProvider.getUriForFile(
                            this,
                            "$packageName.fileprovider",
                            apk
                        )
                        val intent = Intent(Intent.ACTION_VIEW).apply {
                            setDataAndType(uri, "application/vnd.android.package-archive")
                            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                        }
                        startActivity(intent)
                        result.success(true)
                    } catch (e: Exception) {
                        result.error("INSTALL_FAILED", e.message, null)
                    }
                }

                else -> result.notImplemented()
            }
        }
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            youtubeChannel
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "resolve" -> {
                    val url = call.argument<String>("url")
                    if (url.isNullOrEmpty()) {
                        result.error("BAD_ARGS", "url is required", null)
                        return@setMethodCallHandler
                    }
                    // NewPipe does network I/O: resolve off the main thread,
                    // then answer on it.
                    Thread {
                        try {
                            val links = YoutubeNewPipe.resolve(url)
                            runOnUiThread { result.success(links) }
                        } catch (e: Exception) {
                            runOnUiThread {
                                result.error(
                                    "RESOLVE_FAILED",
                                    e.message ?: e.toString(),
                                    null
                                )
                            }
                        }
                    }.start()
                }

                else -> result.notImplemented()
            }
        }
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            pipChannel
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "enter" -> {
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                        val width = call.argument<Int>("width") ?: 16
                        val height = call.argument<Int>("height") ?: 9
                        val params = PictureInPictureParams.Builder()
                            .setAspectRatio(Rational(width, height))
                            .build()
                        result.success(enterPictureInPictureMode(params))
                    } else {
                        result.success(false)
                    }
                }

                else -> result.notImplemented()
            }
        }
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            snifferChannel
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "sniff" -> {
                    val url = call.argument<String>("url")
                    val referer = call.argument<String>("referer")
                    val timeoutMs =
                        (call.argument<Number>("timeoutMs") ?: 20000).toLong()
                    if (url.isNullOrEmpty()) {
                        result.error("BAD_ARGS", "url is required", null)
                        return@setMethodCallHandler
                    }
                    if (snifferResult != null) {
                        result.error("BUSY", "a sniff is already running", null)
                        return@setMethodCallHandler
                    }
                    snifferResult = result
                    runOnUiThread { startSniff(url, referer, timeoutMs) }
                }

                "fetch" -> {
                    val url = call.argument<String>("url")
                    val referer = call.argument<String>("referer")
                    val timeoutMs =
                        (call.argument<Number>("timeoutMs") ?: 30000).toLong()
                    if (url.isNullOrEmpty()) {
                        result.error("BAD_ARGS", "url is required", null)
                        return@setMethodCallHandler
                    }
                    if (fetcherResult != null) {
                        result.error("BUSY", "a fetch is already running", null)
                        return@setMethodCallHandler
                    }
                    fetcherResult = result
                    runOnUiThread { startWebFetch(url, referer, timeoutMs) }
                }

                else -> result.notImplemented()
            }
        }
    }

    // ---- stream sniffer ----
    //
    // Some embeds (PPV's streamer.st, for one) build their m3u8 url in
    // obfuscated JavaScript, so the only reliable way to get it is to run the
    // page and watch its requests. A headless WebView does that; the first
    // .m3u8 request gives the url and the headers it was asked with.

    private val streamPattern = Regex("\\.m3u8(\\?|$)")

    @SuppressLint("SetJavaScriptEnabled")
    private fun startSniff(url: String, referer: String?, timeoutMs: Long) {
        releaseSniffer()
        val web = WebView(this)
        snifferWebView = web
        web.settings.javaScriptEnabled = true
        web.settings.domStorageEnabled = true
        web.settings.mediaPlaybackRequiresUserGesture = false
        web.settings.userAgentString =
            "Mozilla/5.0 (Linux; Android 14; Pixel 8) AppleWebKit/537.36 " +
                "(KHTML, like Gecko) Chrome/131.0.0.0 Mobile Safari/537.36"
        web.webViewClient = object : WebViewClient() {
            override fun shouldInterceptRequest(
                view: WebView?,
                request: WebResourceRequest?
            ): WebResourceResponse? {
                val target = request?.url?.toString() ?: return null
                if (!streamPattern.containsMatchIn(target)) return null
                val headers = HashMap<String, String>(request.requestHeaders)
                runOnUiThread {
                    finishSniff(mapOf("url" to target, "headers" to headers))
                }
                return null
            }
        }
        val headers = HashMap<String, String>()
        if (!referer.isNullOrEmpty()) headers["Referer"] = referer
        web.loadUrl(url, headers)
        val timeout = Runnable { finishSniff(null) }
        snifferTimeout = timeout
        snifferHandler.postDelayed(timeout, timeoutMs)
    }

    private fun releaseSniffer() {
        snifferTimeout?.let { snifferHandler.removeCallbacks(it) }
        snifferTimeout = null
        val web = snifferWebView
        snifferWebView = null
        if (web != null) {
            try {
                web.stopLoading()
                web.loadUrl("about:blank")
                web.destroy()
            } catch (_: Exception) {
            }
        }
    }

    private fun finishSniff(found: Map<String, Any?>?) {
        val result = snifferResult
        if (result == null) {
            releaseSniffer()
            return
        }
        snifferResult = null
        releaseSniffer()
        result.success(found)
    }

    // ---- web fetch ----
    //
    // Returns a page's final HTML once it settles. Cloudflare challenges run
    // and resolve inside the WebView, so a page behind one reads normally
    // after the challenge page is replaced.

    @SuppressLint("SetJavaScriptEnabled")
    private fun startWebFetch(url: String, referer: String?, timeoutMs: Long) {
        releaseFetcher()
        val web = WebView(this)
        fetcherWebView = web
        web.settings.javaScriptEnabled = true
        web.settings.domStorageEnabled = true
        web.settings.userAgentString =
            "Mozilla/5.0 (Linux; Android 14; Pixel 8) AppleWebKit/537.36 " +
                "(KHTML, like Gecko) Chrome/131.0.0.0 Mobile Safari/537.36"
        var done = false
        web.webViewClient = object : WebViewClient() {
            override fun onPageFinished(view: WebView?, finishedUrl: String?) {
                view?.evaluateJavascript(
                    "document.documentElement.outerHTML"
                ) { encoded ->
                    val html = decodeJsString(encoded)
                    if (html.isEmpty()) return@evaluateJavascript
                    // Still the challenge page: wait for its reload.
                    if (html.contains("Just a moment") ||
                        html.contains("challenge-platform") ||
                        html.contains("cf-challenge")
                    ) {
                        return@evaluateJavascript
                    }
                    if (done) return@evaluateJavascript
                    done = true
                    finishFetch(
                        mapOf("url" to (finishedUrl ?: url), "body" to html)
                    )
                }
            }
        }
        val headers = HashMap<String, String>()
        if (!referer.isNullOrEmpty()) headers["Referer"] = referer
        web.loadUrl(url, headers)
        val timeout = Runnable { finishFetch(null) }
        fetcherTimeout = timeout
        snifferHandler.postDelayed(timeout, timeoutMs)
    }

    /// evaluateJavascript hands back a JSON-encoded string.
    private fun decodeJsString(encoded: String?): String {
        if (encoded.isNullOrEmpty() || encoded == "null") return ""
        return try {
            val value = org.json.JSONTokener(encoded).nextValue()
            value as? String ?: ""
        } catch (_: Exception) {
            ""
        }
    }

    private fun releaseFetcher() {
        fetcherTimeout?.let { snifferHandler.removeCallbacks(it) }
        fetcherTimeout = null
        val web = fetcherWebView
        fetcherWebView = null
        if (web != null) {
            try {
                web.stopLoading()
                web.loadUrl("about:blank")
                web.destroy()
            } catch (_: Exception) {
            }
        }
    }

    private fun finishFetch(found: Map<String, Any?>?) {
        val result = fetcherResult
        if (result == null) {
            releaseFetcher()
            return
        }
        fetcherResult = null
        releaseFetcher()
        result.success(found)
    }

    override fun onDestroy() {
        releaseSniffer()
        releaseFetcher()
        super.onDestroy()
    }
}
