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
import android.media.MediaCodecList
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

class MainActivity : FlutterActivity() {
    private var windowChannel: MethodChannel? = null
    private var pendingDeeplink: String? = null
    private var pendingQrResult: MethodChannel.Result? = null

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

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val ch = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "whysignage/window_control")
        ch.setMethodCallHandler { call, result ->
            when (call.method) {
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
                "getCodecCapabilities" -> {
                    val list = MediaCodecList(MediaCodecList.REGULAR_CODECS)
                    var hevcHw = false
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
                            if (t.equals("video/hevc", ignoreCase = true)) hevcHw = true
                            if (t.equals("video/av01", ignoreCase = true)) av1Hw = true
                        }
                    }
                    result.success(mapOf("hevc_hw" to hevcHw, "av1_hw" to av1Hw))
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

    private companion object {
        const val QR_REQUEST_CODE = 0x5153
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
