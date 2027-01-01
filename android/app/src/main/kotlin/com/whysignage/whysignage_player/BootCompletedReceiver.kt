package com.whysignage.whysignage_player

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.util.Log

class BootCompletedReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val action = intent.action
        if (action != Intent.ACTION_BOOT_COMPLETED && action != Intent.ACTION_MY_PACKAGE_REPLACED) return

        val app = context.applicationContext
        val prefs = app.getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)
        fun enabled() = prefs.getBoolean("flutter.auto_start_on_boot", true)
        if (!enabled()) return

        val received = SystemClock.elapsedRealtime()
        Log.i("WhyBoot", "Received $action at ${received}ms")
        val pm = app.packageManager
        val launch = pm.getLeanbackLaunchIntentForPackage(app.packageName)
            ?: pm.getLaunchIntentForPackage(app.packageName) ?: return
        launch.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP)

        fun startPlayer() {
            if (!enabled()) return
            try {
                Log.i("WhyBoot", "Launching after ${SystemClock.elapsedRealtime() - received}ms")
                app.startActivity(launch)
            } catch (error: RuntimeException) {
                Log.w("WhyBoot", "Launch unavailable", error)
            }
        }

        if (action != Intent.ACTION_BOOT_COMPLETED ||
            !pm.hasSystemFeature(PackageManager.FEATURE_LEANBACK)) {
            startPlayer()
            return
        }

        // Google TV can restore Home and open its profile chooser just after
        // BOOT_COMPLETED. Give it a short head start without blocking the UI
        // thread. Keep this one-shot delay below the broadcast time budget.
        val pending = goAsync()
        val accepted = Handler(Looper.getMainLooper()).postDelayed({
            try {
                startPlayer()
            } finally {
                pending.finish()
            }
        }, 4_000L)
        if (!accepted) pending.finish()
    }
}
