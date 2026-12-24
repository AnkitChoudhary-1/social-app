package com.ankitchoudhary.socialapp

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.os.Build
import com.google.firebase.messaging.RemoteMessage
import io.flutter.plugins.firebase.messaging.FlutterFirebaseMessagingService

class ZinoMessagingService : FlutterFirebaseMessagingService() {

    companion object {
        const val CHANNEL_ID = "zino_default"
        private const val NOTIFICATION_ID = 1001
        private const val CORAL_COLOR = 0xFFDC3054.toInt()
        const val EXTRA_TYPE = "zino_type"
        const val EXTRA_CONVERSATION_ID = "zino_conversation_id"

        @Volatile
        var isAppInForeground: Boolean = false

        fun ensureChannel(context: Context) {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                val manager = context.getSystemService(NotificationManager::class.java) ?: return
                if (manager.getNotificationChannel(CHANNEL_ID) != null) return
                val channel = NotificationChannel(
                    CHANNEL_ID,
                    "Zino notifications",
                    NotificationManager.IMPORTANCE_HIGH,
                ).apply {
                    description = "Messages, likes, comments, and follows"
                }
                manager.createNotificationChannel(channel)
            }
        }
    }

    override fun onMessageReceived(remoteMessage: RemoteMessage) {
        val data = remoteMessage.data
        if (data["type"] == "message") {
            val action = data["action"] ?: "new"
            val messageId = data["message_id"].orEmpty()
            val conversationId = data["conversation_id"].orEmpty()
            val title = data["title"].orEmpty().ifBlank { "New message" }
            val body = data["body"].orEmpty()

            if (messageId.isNotEmpty()) {
                val tag = "zino_msg_$messageId"
                val manager = getSystemService(NotificationManager::class.java)
                if (manager != null) {
                    when (action) {
                        "delete" -> manager.cancel(tag, NOTIFICATION_ID)
                        "edit" -> {
                            val isActive = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                                manager.activeNotifications.any {
                                    it.tag == tag && it.id == NOTIFICATION_ID
                                }
                            } else {
                                true
                            }
                            if (isActive) {
                                ensureChannel(this)
                                val updated = buildNotification(
                                    title = title,
                                    body = body.ifBlank { "Message edited" },
                                    conversationId = conversationId,
                                    edited = true,
                                )
                                manager.notify(tag, NOTIFICATION_ID, updated)
                            }
                        }
                        else -> {
                            if (!isAppInForeground) {
                                ensureChannel(this)
                                val posted = buildNotification(
                                    title = title,
                                    body = body.ifBlank { "New message" },
                                    conversationId = conversationId,
                                    edited = false,
                                )
                                manager.notify(tag, NOTIFICATION_ID, posted)
                            }
                        }
                    }
                }
            }
        }
        super.onMessageReceived(remoteMessage)
    }

    @Suppress("DEPRECATION")
    private fun buildNotification(
        title: String,
        body: String,
        conversationId: String,
        edited: Boolean,
    ): Notification {
        val launchIntent = Intent(this, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP
            putExtra(EXTRA_TYPE, "message")
            putExtra(EXTRA_CONVERSATION_ID, conversationId)
        }
        val pendingFlags = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        } else {
            PendingIntent.FLAG_UPDATE_CURRENT
        }
        val requestCode = conversationId.hashCode()
        val pendingIntent = PendingIntent.getActivity(this, requestCode, launchIntent, pendingFlags)

        val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Notification.Builder(this, CHANNEL_ID)
        } else {
            Notification.Builder(this)
        }
        builder
            .setSmallIcon(applicationInfo.icon)
            .setContentTitle(title)
            .setContentText(body)
            .setStyle(Notification.BigTextStyle().bigText(body))
            .setAutoCancel(true)
            .setOnlyAlertOnce(true)
            .setColor(CORAL_COLOR)
            .setContentIntent(pendingIntent)

        if (edited) {
            builder.setSubText("Edited")
        }
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) {
            builder.setPriority(Notification.PRIORITY_HIGH)
        }
        return builder.build()
    }
}
