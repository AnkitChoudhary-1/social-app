package com.ankitchoudhary.socialapp

import android.content.Intent
import android.os.Bundle
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private val channelName = "com.ankitchoudhary.socialapp/notifications"
    private var notificationChannel: MethodChannel? = null
    private var pendingTap: Map<String, String>? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        ZinoMessagingService.ensureChannel(this)
        captureTap(intent)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        notificationChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, channelName).also { ch ->
            ch.setMethodCallHandler { call, result ->
                if (call.method == "takePendingTap") {
                    result.success(pendingTap)
                    pendingTap = null
                } else {
                    result.notImplemented()
                }
            }
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        val payload = extractTap(intent) ?: return
        notificationChannel?.invokeMethod("onNotificationTap", payload) ?: run {
            pendingTap = payload
        }
    }

    override fun onResume() {
        super.onResume()
        ZinoMessagingService.isAppInForeground = true
    }

    override fun onPause() {
        ZinoMessagingService.isAppInForeground = false
        super.onPause()
    }

    private fun captureTap(intent: Intent?) {
        pendingTap = extractTap(intent)
    }

    private fun extractTap(intent: Intent?): Map<String, String>? {
        val type = intent?.getStringExtra(ZinoMessagingService.EXTRA_TYPE) ?: return null
        val conversationId = intent.getStringExtra(ZinoMessagingService.EXTRA_CONVERSATION_ID).orEmpty()
        return mapOf(
            "type" to type,
            "conversation_id" to conversationId,
        )
    }
}
