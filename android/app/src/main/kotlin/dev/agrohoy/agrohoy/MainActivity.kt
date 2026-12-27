package dev.agrohoy.agrohoy

import android.Manifest
import android.app.Activity
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Intent
import android.content.pm.PackageManager
import android.media.MediaRecorder
import android.net.ConnectivityManager
import android.net.Network
import android.net.NetworkCapabilities
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.SystemClock
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import com.google.mlkit.vision.documentscanner.GmsDocumentScannerOptions
import com.google.mlkit.vision.documentscanner.GmsDocumentScanning
import com.google.mlkit.vision.documentscanner.GmsDocumentScanningResult
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileOutputStream
import java.util.UUID

class MainActivity : FlutterActivity() {
    companion object {
        private const val CHANNEL_NAME = "dev.agrohoy.agrohoy/field_platform"
        private const val ACTION_SHORTCUT = "dev.agrohoy.agrohoy.SHORTCUT"
        private const val EXTRA_SHORTCUT_ACTION = "shortcut_action"
        private const val REQUEST_CODE_DOC_SCAN = 4701
        private const val REQUEST_CODE_RECORD_AUDIO = 4702
        private const val REQUEST_CODE_POST_NOTIFICATIONS = 4703
        private const val NOTIFICATION_CHANNEL_ID = "agrohoy_field_alerts"
        private const val NOTIFICATION_CHANNEL_NAME = "Avisos de campo AgroHoy"
        private const val MAX_SHARED_IMAGES = 10
        private const val MAX_IMAGE_BYTES = 20L * 1024L * 1024L
        private const val NETWORK_DEBOUNCE_MS = 1500L
        private const val MIN_VOICE_DURATION_MS = 400L
        private const val MAX_VOICE_DURATION_MS = 60_000
        private const val MIN_VOICE_BYTES = 64L
        private const val SHARED_DIR = "shared_incoming"
        private const val SCANNED_DIR = "scanned_docs"
        private const val VOICE_DIR = "voice_recordings"
    }

    private var channel: MethodChannel? = null
    private var pendingSharedImages: MutableList<String> = mutableListOf()
    private var pendingShortcutAction: String? = null
    private var pendingScanResult: MethodChannel.Result? = null
    private var pendingPermissionResult: MethodChannel.Result? = null
    private var pendingNotificationPermissionResult: MethodChannel.Result? = null
    private var mediaRecorder: MediaRecorder? = null
    private var currentVoiceFile: File? = null
    private var voiceStartedElapsedMs = 0L
    private var connectivityManager: ConnectivityManager? = null
    private var networkCallback: ConnectivityManager.NetworkCallback? = null
    private var sawInitialNetworkCallback = false
    private var lostNetworkSinceLastEmit = false
    private var lastNetworkEmitElapsedMs = 0L

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL_NAME).apply {
            setMethodCallHandler { call, result ->
                when (call.method) {
                    "consumeInitialSharedImages" -> {
                        val copy = pendingSharedImages.toList()
                        pendingSharedImages.clear()
                        result.success(copy)
                    }
                    "consumeInitialShortcutAction" -> {
                        val action = pendingShortcutAction
                        pendingShortcutAction = null
                        result.success(action)
                    }
                    "scanDocument" -> {
                        val requestedMax = call.argument<Int>("maxPages") ?: MAX_SHARED_IMAGES
                        startDocumentScanner(requestedMax.coerceIn(1, MAX_SHARED_IMAGES), result)
                    }
                    "startVoiceRecording" -> startVoiceRecording(result)
                    "stopVoiceRecording" -> stopVoiceRecording(result)
                    "cancelVoiceRecording" -> {
                        cancelVoiceRecordingInternal()
                        result.success(true)
                    }
                    "dialPhone" -> {
                        val phone = call.argument<String>("phone") ?: ""
                        result.success(openDialer(phone))
                    }
                    "openWhatsApp" -> {
                        val phone = call.argument<String>("phone") ?: ""
                        val message = call.argument<String>("message")
                        result.success(openWhatsAppChat(phone, message))
                    }
                    "requestNotificationPermission" -> requestNotificationPermission(result)
                    "showLocalNotification" -> {
                        val id = call.argument<Int>("id") ?: 0
                        val title = call.argument<String>("title") ?: ""
                        val body = call.argument<String>("body") ?: ""
                        val action = call.argument<String>("action")
                        result.success(showLocalNotification(id, title, body, action))
                    }
                    "updateHomeWidget" -> {
                        val campaignName = call.argument<String>("campaignName") ?: ""
                        val cashText = call.argument<String>("cashText") ?: ""
                        val pendingSummary = call.argument<String>("pendingSummary") ?: ""
                        val updatedLabel = call.argument<String>("updatedLabel") ?: ""
                        result.success(
                            updateHomeWidget(
                                campaignName = campaignName,
                                cashText = cashText,
                                pendingSummary = pendingSummary,
                                updatedLabel = updatedLabel,
                            ),
                        )
                    }
                    else -> result.notImplemented()
                }
            }
        }
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        handleIncomingIntent(intent, fromNewIntent = false)
        registerNetworkObserver()
        cleanupStaleCacheFiles()
    }

    private fun cleanupStaleCacheFiles() {
        val cutoffMs = System.currentTimeMillis() - 24L * 60L * 60L * 1000L
        val dirs = listOf(
            File(cacheDir, SHARED_DIR),
            File(cacheDir, SCANNED_DIR),
            File(cacheDir, VOICE_DIR),
        )
        Thread {
            for (dir in dirs) {
                runCatching {
                    val files = dir.listFiles() ?: return@runCatching
                    for (file in files) {
                        runCatching {
                            if (file.isFile && file.lastModified() < cutoffMs) {
                                file.delete()
                            }
                        }
                    }
                }
            }
        }.start()
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        handleIncomingIntent(intent, fromNewIntent = true)
    }

    override fun onDestroy() {
        unregisterNetworkObserver()
        cancelVoiceRecordingInternal()
        pendingPermissionResult?.let { result ->
            pendingPermissionResult = null
            result.error("VOICE_PERMISSION_DENIED", "Microphone permission denied", null)
        }
        pendingNotificationPermissionResult?.let { result ->
            pendingNotificationPermissionResult = null
            result.success(false)
        }
        pendingScanResult?.let { result ->
            pendingScanResult = null
            result.success(emptyList<String>())
        }
        channel?.setMethodCallHandler(null)
        channel = null
        super.onDestroy()
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ) {
        if (requestCode == REQUEST_CODE_RECORD_AUDIO) {
            val result = pendingPermissionResult
            pendingPermissionResult = null
            if (result != null) {
                val granted = grantResults.isNotEmpty() &&
                    grantResults[0] == PackageManager.PERMISSION_GRANTED
                if (granted) {
                    beginMediaRecorder(result)
                } else {
                    result.error("VOICE_PERMISSION_DENIED", "Microphone permission denied", null)
                }
            }
            return
        }
        if (requestCode == REQUEST_CODE_POST_NOTIFICATIONS) {
            val result = pendingNotificationPermissionResult
            pendingNotificationPermissionResult = null
            if (result != null) {
                val granted = grantResults.isNotEmpty() &&
                    grantResults[0] == PackageManager.PERMISSION_GRANTED
                result.success(granted)
            }
            return
        }
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
    }

    private fun startVoiceRecording(result: MethodChannel.Result) {
        if (mediaRecorder != null || pendingPermissionResult != null) {
            result.error("VOICE_BUSY", "A voice recording is already in progress", null)
            return
        }
        val granted = ContextCompat.checkSelfPermission(
            this,
            Manifest.permission.RECORD_AUDIO,
        ) == PackageManager.PERMISSION_GRANTED
        if (!granted) {
            pendingPermissionResult = result
            ActivityCompat.requestPermissions(
                this,
                arrayOf(Manifest.permission.RECORD_AUDIO),
                REQUEST_CODE_RECORD_AUDIO,
            )
            return
        }
        beginMediaRecorder(result)
    }

    private fun beginMediaRecorder(result: MethodChannel.Result) {
        try {
            val dir = File(cacheDir, VOICE_DIR)
            if (!dir.exists()) {
                dir.mkdirs()
            }
            val outputFile = File(dir, "${UUID.randomUUID()}.m4a")
            val recorder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                MediaRecorder(this)
            } else {
                @Suppress("DEPRECATION")
                MediaRecorder()
            }
            recorder.apply {
                setAudioSource(MediaRecorder.AudioSource.MIC)
                setOutputFormat(MediaRecorder.OutputFormat.MPEG_4)
                setAudioEncoder(MediaRecorder.AudioEncoder.AAC)
                setAudioSamplingRate(16_000)
                setAudioEncodingBitRate(32_000)
                setAudioChannels(1)
                setMaxDuration(MAX_VOICE_DURATION_MS)
                setOutputFile(outputFile.absolutePath)
                prepare()
                start()
            }
            mediaRecorder = recorder
            currentVoiceFile = outputFile
            voiceStartedElapsedMs = SystemClock.elapsedRealtime()
            result.success(true)
        } catch (_: Exception) {
            cancelVoiceRecordingInternal()
            result.error("VOICE_UNAVAILABLE", "Voice recorder unavailable", null)
        }
    }

    private fun stopVoiceRecording(result: MethodChannel.Result) {
        val recorder = mediaRecorder
        val file = currentVoiceFile
        if (recorder == null || file == null) {
            result.error("VOICE_UNAVAILABLE", "No active voice recording", null)
            return
        }
        val elapsedMs = (SystemClock.elapsedRealtime() - voiceStartedElapsedMs).coerceAtLeast(0L)
        mediaRecorder = null
        currentVoiceFile = null
        voiceStartedElapsedMs = 0L

        var stopFailed = false
        try {
            recorder.stop()
        } catch (_: RuntimeException) {
            stopFailed = true
        } finally {
            runCatching { recorder.release() }
        }

        if (stopFailed || elapsedMs < MIN_VOICE_DURATION_MS || !file.exists() || file.length() <= MIN_VOICE_BYTES) {
            runCatching { file.delete() }
            result.error("VOICE_TOO_SHORT", "Voice recording is too short", null)
            return
        }
        result.success(
            mapOf(
                "path" to file.absolutePath,
                "durationMs" to elapsedMs.toInt(),
            ),
        )
    }

    private fun cancelVoiceRecordingInternal() {
        val recorder = mediaRecorder
        val file = currentVoiceFile
        mediaRecorder = null
        currentVoiceFile = null
        voiceStartedElapsedMs = 0L
        if (recorder != null) {
            runCatching { recorder.stop() }
            runCatching { recorder.release() }
        }
        if (file != null) {
            runCatching { file.delete() }
        }
    }

    @Deprecated("Deprecated in Java")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (requestCode == REQUEST_CODE_DOC_SCAN) {
            val result = pendingScanResult
            pendingScanResult = null
            if (result == null) {
                super.onActivityResult(requestCode, resultCode, data)
                return
            }
            if (resultCode != Activity.RESULT_OK) {
                result.success(emptyList<String>())
                return
            }
            try {
                val scanResult = GmsDocumentScanningResult.fromActivityResultIntent(data)
                val pages = scanResult?.pages.orEmpty().take(MAX_SHARED_IMAGES)
                val outPaths = mutableListOf<String>()
                for (page in pages) {
                    val copied = copyUriToCache(
                        uri = page.imageUri,
                        subDir = SCANNED_DIR,
                        extension = ".jpg",
                    )
                    if (copied != null) {
                        outPaths.add(copied)
                    }
                }
                result.success(outPaths)
            } catch (_: Exception) {
                result.error("SCANNER_UNAVAILABLE", "Document scanner unavailable", null)
            }
            return
        }
        super.onActivityResult(requestCode, resultCode, data)
    }

    private fun startDocumentScanner(maxPages: Int, result: MethodChannel.Result) {
        if (pendingScanResult != null) {
            result.error("SCANNER_BUSY", "A document scan is already in progress", null)
            return
        }
        try {
            val options = GmsDocumentScannerOptions.Builder()
                .setGalleryImportAllowed(true)
                .setPageLimit(maxPages)
                .setResultFormats(GmsDocumentScannerOptions.RESULT_FORMAT_JPEG)
                .setScannerMode(GmsDocumentScannerOptions.SCANNER_MODE_FULL)
                .build()
            pendingScanResult = result
            GmsDocumentScanning.getClient(options)
                .getStartScanIntent(this)
                .addOnSuccessListener { intentSender ->
                    try {
                        @Suppress("DEPRECATION")
                        startIntentSenderForResult(
                            intentSender,
                            REQUEST_CODE_DOC_SCAN,
                            null,
                            0,
                            0,
                            0,
                        )
                    } catch (_: Exception) {
                        pendingScanResult = null
                        result.error("SCANNER_UNAVAILABLE", "Document scanner unavailable", null)
                    }
                }
                .addOnFailureListener {
                    pendingScanResult = null
                    result.error("SCANNER_UNAVAILABLE", "Document scanner unavailable", null)
                }
        } catch (_: Exception) {
            pendingScanResult = null
            result.error("SCANNER_UNAVAILABLE", "Document scanner unavailable", null)
        }
    }

    private fun handleIncomingIntent(intent: Intent?, fromNewIntent: Boolean) {
        if (intent == null) return

        when (intent.action) {
            Intent.ACTION_SEND -> {
                val uri = extractSingleStreamUri(intent)
                intent.action = null
                intent.removeExtra(Intent.EXTRA_STREAM)
                if (uri != null) {
                    val copied = copyUriToCache(uri, SHARED_DIR, ".img")
                    if (copied != null) {
                        dispatchSharedImages(listOf(copied), fromNewIntent)
                    }
                }
            }
            Intent.ACTION_SEND_MULTIPLE -> {
                val uris = extractMultipleStreamUris(intent)
                intent.action = null
                intent.removeExtra(Intent.EXTRA_STREAM)
                val copiedPaths = mutableListOf<String>()
                for (uri in uris.take(MAX_SHARED_IMAGES)) {
                    val copied = copyUriToCache(uri, SHARED_DIR, ".img")
                    if (copied != null) {
                        copiedPaths.add(copied)
                    }
                }
                if (copiedPaths.isNotEmpty()) {
                    dispatchSharedImages(copiedPaths, fromNewIntent)
                }
            }
            ACTION_SHORTCUT -> {
                val action = intent.getStringExtra(EXTRA_SHORTCUT_ACTION)?.trim()
                intent.action = null
                intent.removeExtra(EXTRA_SHORTCUT_ACTION)
                if (!action.isNullOrEmpty()) {
                    if (fromNewIntent && channel != null) {
                        runOnUiThread { channel?.invokeMethod("onShortcutAction", action) }
                    } else {
                        pendingShortcutAction = action
                    }
                }
            }
        }
    }

    private fun dispatchSharedImages(paths: List<String>, fromNewIntent: Boolean) {
        if (paths.isEmpty()) return
        if (fromNewIntent && channel != null) {
            runOnUiThread { channel?.invokeMethod("onSharedImages", paths) }
        } else {
            pendingSharedImages.clear()
            pendingSharedImages.addAll(paths)
        }
    }

    private fun extractSingleStreamUri(intent: Intent): Uri? {
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            intent.getParcelableExtra(Intent.EXTRA_STREAM, Uri::class.java)
        } else {
            @Suppress("DEPRECATION")
            intent.getParcelableExtra(Intent.EXTRA_STREAM)
        }
    }

    private fun extractMultipleStreamUris(intent: Intent): List<Uri> {
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            intent.getParcelableArrayListExtra(Intent.EXTRA_STREAM, Uri::class.java).orEmpty()
        } else {
            @Suppress("DEPRECATION")
            intent.getParcelableArrayListExtra<Uri>(Intent.EXTRA_STREAM).orEmpty()
        }
    }

    private fun copyUriToCache(uri: Uri, subDir: String, extension: String): String? {
        return try {
            val targetDir = File(cacheDir, subDir)
            if (!targetDir.exists()) {
                targetDir.mkdirs()
            }
            val targetFile = File(targetDir, "${UUID.randomUUID()}$extension")
            var totalBytes = 0L
            contentResolver.openInputStream(uri)?.use { input ->
                FileOutputStream(targetFile).use { output ->
                    val buffer = ByteArray(16 * 1024)
                    while (true) {
                        val read = input.read(buffer)
                        if (read <= 0) break
                        totalBytes += read
                        if (totalBytes > MAX_IMAGE_BYTES) {
                            targetFile.delete()
                            return null
                        }
                        output.write(buffer, 0, read)
                    }
                    output.flush()
                }
            } ?: return null

            if (totalBytes <= 0L) {
                targetFile.delete()
                return null
            }
            targetFile.absolutePath
        } catch (_: Exception) {
            null
        }
    }

    private fun registerNetworkObserver() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.N) return
        runCatching {
            val manager = getSystemService(ConnectivityManager::class.java) ?: return
            val callback = object : ConnectivityManager.NetworkCallback() {
                override fun onAvailable(network: Network) {
                    if (!sawInitialNetworkCallback) {
                        sawInitialNetworkCallback = true
                        return
                    }
                    lostNetworkSinceLastEmit = false
                    emitNetworkAvailableDebounced()
                }

                override fun onLost(network: Network) {
                    sawInitialNetworkCallback = true
                    lostNetworkSinceLastEmit = true
                }

                override fun onCapabilitiesChanged(
                    network: Network,
                    networkCapabilities: NetworkCapabilities,
                ) {
                    val hasInternet =
                        networkCapabilities.hasCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET)
                    if (!hasInternet) return
                    if (!sawInitialNetworkCallback) {
                        sawInitialNetworkCallback = true
                        return
                    }
                    if (lostNetworkSinceLastEmit) {
                        lostNetworkSinceLastEmit = false
                        emitNetworkAvailableDebounced()
                    }
                }
            }
            connectivityManager = manager
            networkCallback = callback
            manager.registerDefaultNetworkCallback(callback)
        }
    }

    private fun emitNetworkAvailableDebounced() {
        val now = SystemClock.elapsedRealtime()
        if (now - lastNetworkEmitElapsedMs < NETWORK_DEBOUNCE_MS) return
        lastNetworkEmitElapsedMs = now
        runOnUiThread {
            channel?.invokeMethod("onNetworkAvailable", null)
        }
    }

    private fun openDialer(rawPhone: String): Boolean {
        val cleaned = buildString {
            var seenPlus = false
            for (ch in rawPhone.trim()) {
                when {
                    ch in '0'..'9' -> append(ch)
                    ch == '+' && !seenPlus && isEmpty() -> {
                        append(ch)
                        seenPlus = true
                    }
                }
            }
        }
        val digitCount = cleaned.count { it in '0'..'9' }
        if (digitCount < 5) return false
        return try {
            val dialIntent = Intent(Intent.ACTION_DIAL, Uri.parse("tel:$cleaned")).apply {
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            }
            startActivity(dialIntent)
            true
        } catch (_: Exception) {
            false
        }
    }

    private fun openWhatsAppChat(rawPhone: String, rawMessage: String?): Boolean {
        var digits = rawPhone.filter { it in '0'..'9' }
        if (digits.isEmpty()) return false
        if (digits.length == 8 && (digits.startsWith("6") || digits.startsWith("7"))) {
            digits = "591$digits"
        }
        if (digits.length < 7) return false
        return try {
            val base = "https://wa.me/$digits"
            val encodedMessage = rawMessage?.trim()?.takeIf { it.isNotEmpty() }?.let {
                Uri.encode(it)
            }
            val url = if (encodedMessage != null) "$base?text=$encodedMessage" else base
            val viewIntent = Intent(Intent.ACTION_VIEW, Uri.parse(url)).apply {
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            }
            startActivity(viewIntent)
            true
        } catch (_: Exception) {
            false
        }
    }

    private fun requestNotificationPermission(result: MethodChannel.Result) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) {
            result.success(true)
            return
        }
        val granted = ContextCompat.checkSelfPermission(
            this,
            Manifest.permission.POST_NOTIFICATIONS,
        ) == PackageManager.PERMISSION_GRANTED
        if (granted) {
            result.success(true)
            return
        }
        if (pendingNotificationPermissionResult != null) {
            result.success(false)
            return
        }
        pendingNotificationPermissionResult = result
        ActivityCompat.requestPermissions(
            this,
            arrayOf(Manifest.permission.POST_NOTIFICATIONS),
            REQUEST_CODE_POST_NOTIFICATIONS,
        )
    }

    private fun showLocalNotification(
        id: Int,
        title: String,
        body: String,
        action: String?,
    ): Boolean {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            val granted = ContextCompat.checkSelfPermission(
                this,
                Manifest.permission.POST_NOTIFICATIONS,
            ) == PackageManager.PERMISSION_GRANTED
            if (!granted) return false
        }
        return try {
            val manager = getSystemService(NotificationManager::class.java) ?: return false
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                val channel = NotificationChannel(
                    NOTIFICATION_CHANNEL_ID,
                    NOTIFICATION_CHANNEL_NAME,
                    NotificationManager.IMPORTANCE_DEFAULT,
                )
                manager.createNotificationChannel(channel)
            }
            val launchIntent = Intent(this, MainActivity::class.java).apply {
                flags = Intent.FLAG_ACTIVITY_NEW_TASK or
                    Intent.FLAG_ACTIVITY_CLEAR_TOP or
                    Intent.FLAG_ACTIVITY_SINGLE_TOP
                val cleanAction = action?.trim()
                if (!cleanAction.isNullOrEmpty()) {
                    this.action = ACTION_SHORTCUT
                    putExtra(EXTRA_SHORTCUT_ACTION, cleanAction)
                }
            }
            val pendingIntent = PendingIntent.getActivity(
                this,
                5200 + (id and 0xFF),
                launchIntent,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
            )
            val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                Notification.Builder(this, NOTIFICATION_CHANNEL_ID)
            } else {
                @Suppress("DEPRECATION")
                Notification.Builder(this)
            }
            val notification = builder
                .setSmallIcon(R.mipmap.ic_launcher)
                .setContentTitle(title.trim().take(120))
                .setContentText(body.trim().take(240))
                .setAutoCancel(true)
                .setContentIntent(pendingIntent)
                .build()
            manager.notify(id, notification)
            true
        } catch (_: Exception) {
            false
        }
    }

    private fun updateHomeWidget(
        campaignName: String,
        cashText: String,
        pendingSummary: String,
        updatedLabel: String,
    ): Boolean {
        return try {
            AgroHoyHomeWidgetProvider.saveAndRefresh(
                context = applicationContext,
                campaignName = campaignName.trim().take(80),
                cashText = cashText.trim().take(40),
                pendingSummary = pendingSummary.trim().take(80),
                updatedLabel = updatedLabel.trim().take(24),
            )
            true
        } catch (_: Exception) {
            false
        }
    }

    private fun unregisterNetworkObserver() {
        val callback = networkCallback
        val manager = connectivityManager
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N && callback != null && manager != null) {
            runCatching { manager.unregisterNetworkCallback(callback) }
        }
        networkCallback = null
        connectivityManager = null
    }
}
