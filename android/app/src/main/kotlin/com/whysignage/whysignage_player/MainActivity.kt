package com.whysignage.whysignage_player

import android.Manifest
import android.app.Activity
import android.app.UiModeManager
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.content.res.Configuration
import android.hardware.display.DisplayManager
import android.location.LocationManager
import android.media.AudioFormat
import android.media.AudioRecord
import android.media.MediaCodecList
import android.media.MediaRecorder
import android.net.Uri
import android.provider.Settings
import android.os.Build
import android.os.Bundle
import android.util.DisplayMetrics
import android.view.Display
import android.view.View
import android.view.WindowInsets
import android.view.WindowInsetsController
import android.view.WindowManager
import com.google.zxing.client.android.Intents
import com.google.zxing.integration.android.IntentIntegrator
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.Base64
import java.security.KeyStore
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec
import java.io.ByteArrayOutputStream
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.concurrent.atomic.AtomicBoolean

class MainActivity : FlutterActivity() {
    private data class PendingMediaPermission(
        val permissions: List<String>,
        val onComplete: (Boolean, Boolean, Boolean) -> Unit,
    )

    private var windowChannel: MethodChannel? = null
    private var pendingDeeplink: String? = null
    private var pendingQrResult: MethodChannel.Result? = null
    private val pendingMediaPermissions = mutableListOf<PendingMediaPermission>()
    private var voiceAudioRecord: AudioRecord? = null
    private var voiceCaptureThread: Thread? = null
    private val voiceRecordingActive = AtomicBoolean(false)
    private val voicePcmLock = Any()
    private var voicePcmOut: ByteArrayOutputStream? = null

    override fun onDestroy() {
        stopAndReleaseVoiceRecorder()
        super.onDestroy()
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        captureDeeplink(intent)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        captureDeeplink(intent)
    }

    private fun captureDeeplink(intent: Intent?) {
        val data = intent?.dataString ?: return
        if (!data.startsWith("whysignage://")) return
        val ch = windowChannel
        if (ch != null) {
            ch.invokeMethod("onDeeplink", data)
        } else {
            pendingDeeplink = data
        }
    }

    private fun registerIdentityVault(flutterEngine: FlutterEngine) {
        val prefs = getSharedPreferences("whysignage_identity_vault", Context.MODE_PRIVATE)
        val alias = "whysignage_device_identity_aes_v1"
        fun key(create: Boolean): SecretKey {
            val store = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
            val existing = store.getKey(alias, null) as? SecretKey
            if (existing != null) return existing
            check(create) { "Android identity key unavailable" }
            return KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore").apply {
                init(KeyGenParameterSpec.Builder(alias,
                    KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
                    .setKeySize(256)
                    .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                    .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                    .build())
            }.generateKey()
        }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "whysignage/identity_vault")
            .setMethodCallHandler { call, result ->
                val storageKey = call.argument<String>("key")
                if (storageKey.isNullOrEmpty() || storageKey.length > 255) {
                    result.error("IDENTITY_KEY", "Invalid identity vault label", null)
                    return@setMethodCallHandler
                }
                try {
                    val cipher = Cipher.getInstance("AES/GCM/NoPadding")
                    when (call.method) {
                        "read" -> {
                            val raw = prefs.getString(storageKey, null)
                            if (raw == null) {
                                result.success(null)
                                return@setMethodCallHandler
                            }
                            val parts = raw.split('.', limit = 2)
                            check(parts.size == 2)
                            val nonce = Base64.decode(parts[0], Base64.NO_WRAP)
                            val encrypted = Base64.decode(parts[1], Base64.NO_WRAP)
                            cipher.init(Cipher.DECRYPT_MODE, key(false), GCMParameterSpec(128, nonce))
                            cipher.updateAAD(storageKey.toByteArray(Charsets.UTF_8))
                            result.success(String(cipher.doFinal(encrypted), Charsets.UTF_8))
                        }
                        "write" -> {
                            val value = call.argument<String>("value") ?: error("Missing identity")
                            cipher.init(Cipher.ENCRYPT_MODE, key(true))
                            cipher.updateAAD(storageKey.toByteArray(Charsets.UTF_8))
                            val encrypted = cipher.doFinal(value.toByteArray(Charsets.UTF_8))
                            val raw = Base64.encodeToString(cipher.iv, Base64.NO_WRAP) + "." +
                                Base64.encodeToString(encrypted, Base64.NO_WRAP)
                            check(prefs.edit().putString(storageKey, raw).commit())
                            result.success(null)
                        }
                        else -> result.notImplemented()
                    }
                } catch (_: Exception) {
                    result.error("IDENTITY_VAULT", "Android identity vault unavailable", null)
                }
            }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        registerIdentityVault(flutterEngine)
        val ch = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "whysignage/window_control")
        ch.setMethodCallHandler { call, result ->
            when (call.method) {
                "canStartOverHome" -> result.success(
                    Build.VERSION.SDK_INT < 29 || Settings.canDrawOverlays(this)
                )
                "openBootPermission" -> {
                    val settings = Intent(Settings.ACTION_MANAGE_OVERLAY_PERMISSION)
                    if (Build.VERSION.SDK_INT < 30) settings.data = Uri.parse("package:$packageName")
                    try {
                        startActivity(settings)
                        result.success(true)
                    } catch (_: android.content.ActivityNotFoundException) {
                        result.success(false)
                    } catch (_: SecurityException) {
                        result.success(false)
                    }
                }
                "getDisplayInfo" -> {
                    val metrics = DisplayMetrics()
                    @Suppress("DEPRECATION")
                    windowManager.defaultDisplay.getRealMetrics(metrics)
                    result.success(
                        mapOf(
                            "width" to metrics.widthPixels,
                            "height" to metrics.heightPixels,
                            "scale" to metrics.density.toDouble(),
                            "resolution" to "${metrics.widthPixels}x${metrics.heightPixels}"
                        )
                    )
                }
                "getDisplayOutputs" -> {
                    val dm = getSystemService(Context.DISPLAY_SERVICE) as DisplayManager
                    val list = dm.displays.mapIndexed { idx, disp ->
                        val metrics = DisplayMetrics()
                        @Suppress("DEPRECATION")
                        disp.getRealMetrics(metrics)
                        mapOf(
                            "output_port" to if (idx == 0) "INTERNAL-1" else "HDMI-$idx",
                            "name" to disp.name,
                            "connected" to true,
                            "primary" to (disp.displayId == Display.DEFAULT_DISPLAY),
                            "width" to metrics.widthPixels,
                            "height" to metrics.heightPixels,
                            "detected_resolution" to "${metrics.widthPixels}x${metrics.heightPixels}"
                        )
                    }
                    result.success(list)
                }
                "setWindowMode" -> {
                    val fullscreen = call.argument<Boolean>("fullscreen") ?: false
                    val kiosk = call.argument<Boolean>("kiosk_mode") ?: false
                    runOnUiThread {
                        window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                        applySystemUiMode(fullscreen || kiosk)
                        try {
                            if (kiosk) {
                                startLockTask()
                            } else {
                                stopLockTask()
                            }
                        } catch (_: Throwable) {}
                    }
                    result.success(true)
                }
                "getCurrentLocation" -> {
                    val fineOk = checkSelfPermission(Manifest.permission.ACCESS_FINE_LOCATION) == PackageManager.PERMISSION_GRANTED
                    val coarseOk = checkSelfPermission(Manifest.permission.ACCESS_COARSE_LOCATION) == PackageManager.PERMISSION_GRANTED
                    if (!fineOk && !coarseOk) {
                        result.error("LOCATION_DENIED", "Location permission not granted", null)
                    } else {
                        val lm = getSystemService(Context.LOCATION_SERVICE) as LocationManager
                        val providers = lm.getProviders(true)
                        var bestLoc: android.location.Location? = null
                        for (prov in providers) {
                            val l = try { lm.getLastKnownLocation(prov) } catch (_: SecurityException) { null } ?: continue
                            if (bestLoc == null || l.accuracy < bestLoc.accuracy) {
                                bestLoc = l
                            }
                        }
                        if (bestLoc == null) {
                            result.error("LOCATION_UNAVAILABLE", "No cached GPS/network fix", null)
                        } else {
                            result.success(mapOf(
                                "lat" to bestLoc.latitude,
                                "lng" to bestLoc.longitude,
                                "accuracy" to bestLoc.accuracy.toDouble()
                            ))
                        }
                    }
                }
                "getCodecCapabilities", "supportsHevc" -> {
                    val list = MediaCodecList(MediaCodecList.REGULAR_CODECS)
                    var hevcHw = false
                    var hevcUhd = false
                    var av1Hw = false
                    for (info in list.codecInfos) {
                        if (info.isEncoder) continue
                        val isHw = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                            info.isHardwareAccelerated
                        } else {
                            !info.name.startsWith("OMX.google.") && !info.name.startsWith("c2.android.")
                        }
                        if (!isHw) continue
                        for (t in info.supportedTypes) {
                            if (t.equals("video/hevc", ignoreCase = true)) {
                                hevcHw = true
                                // The server uses supports_hevc for the UHD variant.
                                // A decoder limited to Full HD must not opt in.
                                if (call.method == "supportsHevc" && !hevcUhd) {
                                    hevcUhd = runCatching {
                                        val video = info.getCapabilitiesForType(t).videoCapabilities
                                        video?.areSizeAndRateSupported(3840, 2160, 30.0) == true
                                    }.getOrDefault(false)
                                }
                            }
                            if (t.equals("video/av01", ignoreCase = true)) av1Hw = true
                        }
                    }
                    if (call.method == "supportsHevc") {
                        result.success(hevcUhd)
                    } else {
                        result.success(mapOf("hevc_hw" to hevcHw, "av1_hw" to av1Hw))
                    }
                }
                "getPlatformDetails" -> {
                    val pm = packageManager
                    val uiModeMgr = getSystemService(Context.UI_MODE_SERVICE) as? UiModeManager
                    val isTvMode = (uiModeMgr?.currentModeType == Configuration.UI_MODE_TYPE_TELEVISION)
                    val hasLeanback = pm.hasSystemFeature(PackageManager.FEATURE_LEANBACK)
                    val hasTouch = pm.hasSystemFeature(PackageManager.FEATURE_TOUCHSCREEN)
                    val isFireOs = Build.MANUFACTURER.equals("Amazon", ignoreCase = true) ||
                        pm.hasSystemFeature("amazon.hardware.fire_tv")
                    result.success(
                        mapOf(
                            "is_tv" to (isTvMode || hasLeanback || isFireOs),
                            "is_fire_os" to isFireOs,
                            "has_touchscreen" to hasTouch,
                            "sdk_int" to Build.VERSION.SDK_INT,
                            "manufacturer" to Build.MANUFACTURER,
                            "model" to Build.MODEL,
                        )
                    )
                }
                "setCursorVisible" -> result.success(true)
                "checkMediaPermissions" -> {
                    val camOk = checkSelfPermission(Manifest.permission.CAMERA) == PackageManager.PERMISSION_GRANTED
                    val micOk = checkSelfPermission(Manifest.permission.RECORD_AUDIO) == PackageManager.PERMISSION_GRANTED
                    result.success(mapOf("camera" to camOk, "microphone" to micOk))
                }
                "requestMediaPermissions" -> {
                    val requestedRaw = call.argument<List<String>>("permissions") ?: emptyList()
                    val androidPerms = mutableListOf<String>()
                    for (item in requestedRaw) {
                        when (item.trim().lowercase()) {
                            "camera" -> if (!androidPerms.contains(Manifest.permission.CAMERA)) {
                                androidPerms.add(Manifest.permission.CAMERA)
                            }
                            "microphone", "record_audio", "audio" -> if (!androidPerms.contains(Manifest.permission.RECORD_AUDIO)) {
                                androidPerms.add(Manifest.permission.RECORD_AUDIO)
                            }
                        }
                    }
                    ensureAndroidPermissions(androidPerms) { allOk, camOk, micOk ->
                        result.success(
                            mapOf(
                                "granted" to allOk,
                                "camera" to camOk,
                                "microphone" to micOk,
                            )
                        )
                    }
                }
                "startVoiceRecording" -> {
                    ensureAndroidPermissions(listOf(Manifest.permission.RECORD_AUDIO)) { _, _, micOk ->
                        if (!micOk) {
                            result.error("MIC_PERMISSION_DENIED", "RECORD_AUDIO permission denied", null)
                            return@ensureAndroidPermissions
                        }
                        try {
                            startAndroidVoiceRecorder()
                            result.success(true)
                        } catch (e: Throwable) {
                            stopAndReleaseVoiceRecorder()
                            result.error("MIC_INIT_FAILED", e.message ?: "AudioRecord initialization failed", null)
                        }
                    }
                }
                "stopVoiceRecording" -> {
                    try {
                        val pcm = stopAndReleaseVoiceRecorder()
                        result.success(encodePcm16ToWav(pcm, VOICE_SAMPLE_RATE))
                    } catch (e: Throwable) {
                        result.error("MIC_STOP_FAILED", e.message ?: "Failed stopping AudioRecord", null)
                    }
                }
                else -> result.notImplemented()
            }
        }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "com.whysignage.player/qr")
            .setMethodCallHandler { call, result ->
                if (call.method == "scanQr") startQrScan(result) else result.notImplemented()
            }
        windowChannel = ch
        pendingDeeplink?.let {
            pendingDeeplink = null
            ch.invokeMethod("onDeeplink", it)
        }
    }

    private fun startQrScan(result: MethodChannel.Result) {
        if (pendingQrResult != null) {
            result.error("SCAN_IN_PROGRESS", "A QR scan is already open", null)
            return
        }
        if (!packageManager.hasSystemFeature(PackageManager.FEATURE_CAMERA_ANY)) {
            result.error("NO_CAMERA", "No camera available", null)
            return
        }
        val scan = IntentIntegrator(this)
            .setDesiredBarcodeFormats(IntentIntegrator.QR_CODE)
            .setBeepEnabled(false)
            .setOrientationLocked(false)
            .setPrompt("")
            .createScanIntent()
        pendingQrResult = result
        try {
            @Suppress("DEPRECATION")
            startActivityForResult(scan, QR_REQUEST_CODE)
        } catch (e: RuntimeException) {
            pendingQrResult = null
            result.error("SCAN_FAILED", e.message, null)
        }
    }

    @Deprecated("Deprecated in Java")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (requestCode != QR_REQUEST_CODE) {
            @Suppress("DEPRECATION")
            super.onActivityResult(requestCode, resultCode, data)
            return
        }
        val result = pendingQrResult ?: return
        pendingQrResult = null
        when {
            resultCode == Activity.RESULT_OK -> result.success(data?.getStringExtra(Intents.Scan.RESULT))
            data?.getBooleanExtra(Intents.Scan.MISSING_CAMERA_PERMISSION, false) == true ->
                result.error("CAMERA_DENIED", "Camera permission not granted", null)
            else -> result.success(null)
        }
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode != MEDIA_PERMISSION_REQUEST_CODE) return
        val waiters = synchronized(pendingMediaPermissions) {
            val copy = pendingMediaPermissions.toList()
            pendingMediaPermissions.clear()
            copy
        }
        val camOk = checkSelfPermission(Manifest.permission.CAMERA) == PackageManager.PERMISSION_GRANTED
        val micOk = checkSelfPermission(Manifest.permission.RECORD_AUDIO) == PackageManager.PERMISSION_GRANTED
        for (waiter in waiters) {
            val allOk = waiter.permissions.all {
                checkSelfPermission(it) == PackageManager.PERMISSION_GRANTED
            }
            waiter.onComplete(allOk, camOk, micOk)
        }
    }

    private fun ensureAndroidPermissions(
        androidPerms: List<String>,
        onComplete: (Boolean, Boolean, Boolean) -> Unit,
    ) {
        val camOk = checkSelfPermission(Manifest.permission.CAMERA) == PackageManager.PERMISSION_GRANTED
        val micOk = checkSelfPermission(Manifest.permission.RECORD_AUDIO) == PackageManager.PERMISSION_GRANTED
        val missing = androidPerms.filter {
            checkSelfPermission(it) != PackageManager.PERMISSION_GRANTED
        }
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.M || missing.isEmpty()) {
            val allOk = androidPerms.all {
                checkSelfPermission(it) == PackageManager.PERMISSION_GRANTED
            }
            onComplete(allOk, camOk, micOk)
            return
        }
        synchronized(pendingMediaPermissions) {
            pendingMediaPermissions.add(PendingMediaPermission(androidPerms, onComplete))
        }
        runOnUiThread {
            requestPermissions(missing.toTypedArray(), MEDIA_PERMISSION_REQUEST_CODE)
        }
    }

    private fun startAndroidVoiceRecorder() {
        stopAndReleaseVoiceRecorder()
        val minBuf = AudioRecord.getMinBufferSize(
            VOICE_SAMPLE_RATE,
            AudioFormat.CHANNEL_IN_MONO,
            AudioFormat.ENCODING_PCM_16BIT,
        )
        val bufferSize = maxOf(if (minBuf > 0) minBuf * 2 else 4096, 4096)
        if (checkSelfPermission(Manifest.permission.RECORD_AUDIO) != PackageManager.PERMISSION_GRANTED) {
            throw SecurityException("RECORD_AUDIO permission not granted")
        }
        val recorder = AudioRecord(
            MediaRecorder.AudioSource.MIC,
            VOICE_SAMPLE_RATE,
            AudioFormat.CHANNEL_IN_MONO,
            AudioFormat.ENCODING_PCM_16BIT,
            bufferSize,
        )
        if (recorder.state != AudioRecord.STATE_INITIALIZED) {
            recorder.release()
            throw IllegalStateException("AudioRecord failed to initialize")
        }
        val out = ByteArrayOutputStream()
        synchronized(voicePcmLock) {
            voicePcmOut = out
        }
        voiceAudioRecord = recorder
        voiceRecordingActive.set(true)
        recorder.startRecording()
        val worker = Thread({
            val buf = ByteArray(bufferSize)
            while (voiceRecordingActive.get()) {
                val read = try {
                    recorder.read(buf, 0, buf.size)
                } catch (_: Throwable) {
                    break
                }
                if (read > 0) {
                    synchronized(voicePcmLock) {
                        val stream = voicePcmOut
                        if (stream != null && stream.size() < VOICE_MAX_PCM_BYTES) {
                            val allowed = minOf(read, VOICE_MAX_PCM_BYTES - stream.size())
                            stream.write(buf, 0, allowed)
                        }
                    }
                }
            }
        }, "ws-android-voice-capture")
        voiceCaptureThread = worker
        worker.start()
    }

    private fun stopAndReleaseVoiceRecorder(): ByteArray {
        voiceRecordingActive.set(false)
        val recorder = voiceAudioRecord
        voiceAudioRecord = null
        if (recorder != null) {
            try {
                recorder.stop()
            } catch (_: Throwable) {}
            try {
                recorder.release()
            } catch (_: Throwable) {}
        }
        val worker = voiceCaptureThread
        voiceCaptureThread = null
        if (worker != null && worker != Thread.currentThread()) {
            try {
                worker.join(1500)
            } catch (_: InterruptedException) {}
        }
        return synchronized(voicePcmLock) {
            val bytes = voicePcmOut?.toByteArray() ?: ByteArray(0)
            voicePcmOut = null
            bytes
        }
    }

    private fun encodePcm16ToWav(pcmBytes: ByteArray, sampleRate: Int): ByteArray {
        val byteRate = sampleRate * 2
        val header = ByteBuffer.allocate(44).order(ByteOrder.LITTLE_ENDIAN)
        header.put("RIFF".toByteArray(Charsets.US_ASCII))
        header.putInt(36 + pcmBytes.size)
        header.put("WAVE".toByteArray(Charsets.US_ASCII))
        header.put("fmt ".toByteArray(Charsets.US_ASCII))
        header.putInt(16) // Subchunk1Size for PCM
        header.putShort(1) // AudioFormat = PCM
        header.putShort(1) // NumChannels = Mono
        header.putInt(sampleRate)
        header.putInt(byteRate)
        header.putShort(2) // BlockAlign
        header.putShort(16) // BitsPerSample
        header.put("data".toByteArray(Charsets.US_ASCII))
        header.putInt(pcmBytes.size)
        val out = ByteArrayOutputStream(44 + pcmBytes.size)
        out.write(header.array())
        out.write(pcmBytes)
        return out.toByteArray()
    }

    private companion object {
        const val QR_REQUEST_CODE = 0x5153
        const val MEDIA_PERMISSION_REQUEST_CODE = 0x5154
        const val VOICE_SAMPLE_RATE = 16000
        const val VOICE_MAX_PCM_BYTES = 16000 * 2 * 60
    }

    private fun applySystemUiMode(immersive: Boolean) {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            val ctrl = window.insetsController ?: return
            if (immersive) {
                ctrl.hide(WindowInsets.Type.statusBars() or WindowInsets.Type.navigationBars())
                ctrl.systemBarsBehavior = WindowInsetsController.BEHAVIOR_SHOW_TRANSIENT_BARS_BY_SWIPE
            } else {
                ctrl.show(WindowInsets.Type.statusBars() or WindowInsets.Type.navigationBars())
            }
        } else {
            @Suppress("DEPRECATION")
            window.decorView.systemUiVisibility = if (immersive) {
                (View.SYSTEM_UI_FLAG_IMMERSIVE_STICKY
                    or View.SYSTEM_UI_FLAG_FULLSCREEN
                    or View.SYSTEM_UI_FLAG_HIDE_NAVIGATION)
            } else {
                View.SYSTEM_UI_FLAG_VISIBLE
            }
        }
    }
}
