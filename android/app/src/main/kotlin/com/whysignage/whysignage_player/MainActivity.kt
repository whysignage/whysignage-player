package com.whysignage.whysignage_player

import android.content.Context
import android.content.Intent
import android.hardware.display.DisplayManager
import android.os.Build
import android.os.Bundle
import android.util.DisplayMetrics
import android.view.Display
import android.view.View
import android.view.WindowInsets
import android.view.WindowInsetsController
import android.view.WindowManager
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private var windowChannel: MethodChannel? = null
    private var pendingDeeplink: String? = null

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
                    }
                    result.success(true)
                }
                "setCursorVisible" -> result.success(true)
                else -> result.notImplemented()
            }
        }
        windowChannel = ch
        pendingDeeplink?.let {
            pendingDeeplink = null
            ch.invokeMethod("onDeeplink", it)
        }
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
