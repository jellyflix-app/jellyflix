package com.ambark.jellyflix

import android.os.StatFs
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity: FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        // Free disk space, checked before a download starts.
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "jellyflix/storage")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "getFreeDiskSpace" -> {
                        val path = call.argument<String>("path") ?: filesDir.path
                        try {
                            result.success(StatFs(path).availableBytes)
                        } catch (e: IllegalArgumentException) {
                            result.error("unavailable", e.message, null)
                        }
                    }
                    else -> result.notImplemented()
                }
            }
    }
}
