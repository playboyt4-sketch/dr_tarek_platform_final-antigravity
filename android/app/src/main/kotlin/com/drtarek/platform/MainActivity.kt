package com.drtarek.platform

import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import android.os.Bundle
import android.view.WindowManager

class MainActivity : FlutterFragmentActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        // Strictly prevent screen capture, screen recording, and task-switcher previews
        // for protected educational video and PDF content on the OS level.
        window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "com.drtarek.platform/screen_guard"
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "setBypass" -> {
                    val enabled = (call.arguments as? Boolean) ?: false
                    runOnUiThread {
                        if (enabled) {
                            window.clearFlags(WindowManager.LayoutParams.FLAG_SECURE)
                        } else {
                            window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
                        }
                    }
                    result.success(true)
                }
                "isRecording" -> result.success(false)
                else -> result.notImplemented()
            }
        }
    }
}
