package com.kodofact.talkie

import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import androidx.core.app.NotificationCompat
import androidx.core.content.ContextCompat
import com.google.firebase.messaging.RemoteMessage
import com.kodofact.talkie.bubbles.BubblesPlugin
import io.flutter.plugins.firebase.messaging.FlutterFirebaseMessagingService
import org.json.JSONObject

/** Posts an alert without waiting for Flutter, decryption, or an avatar download. */
class TalkieMessagingService : FlutterFirebaseMessagingService() {
    override fun onMessageReceived(message: RemoteMessage) {
        val data = message.data
        val device = data["deviceId"]?.takeIf(idPattern::matches) ?: return
        val preferences = getSharedPreferences("talkie_push", MODE_PRIVATE)
        if (device != preferences.getString("device", null)) return
        val notifications = getSystemService(NotificationManager::class.java)
        when (data["type"]) {
            "call-ended", "missed-call" -> {
                val id = data["callId"]?.takeIf(idPattern::matches) ?: return
                rememberEnded(id)
                notifications.cancel(id, BubblesPlugin.callNoticeId(id))
                Handler(Looper.getMainLooper()).post {
                    OngoingCallService.current?.cancelIncoming("incoming:$id")
                }
            }
            "call" -> if (!MainActivity.visible && notifications.areNotificationsEnabled()) ring(message)
            "message" -> if (!MainActivity.visible && notifications.areNotificationsEnabled()) postMessage(message, device, notifications)
            // You read this chat somewhere: its card leaves the shade (a bubble keeps its own).
            "read" -> {
                val conversation = data["conversationId"]?.takeIf(idPattern::matches) ?: return
                val id = conversation.hashCode() and Int.MAX_VALUE
                val bubbled = Build.VERSION.SDK_INT >= 30 && notifications.activeNotifications.any {
                    it.id == id && it.tag == conversation && it.notification.bubbleMetadata != null
                }
                if (!bubbled) notifications.cancel(conversation, id)
            }
        }
    }

    private fun ring(message: RemoteMessage) {
        val data = message.data
        val id = data["callId"]?.takeIf(idPattern::matches) ?: return
        val now = System.currentTimeMillis()
        val sent = message.sentTime.takeIf { it > 0 } ?: now
        val deadline = minOf(data["expiresAt"]?.toLongOrNull() ?: sent + ringMillis, now + ringMillis)
        if (deadline <= now || wasEnded(id) || OngoingCallService.current?.inCall == true) return
        val english = data["locale"] == "en"
        val video = data["media"] == "video"
        val arguments = mutableMapOf<String, Any>(
            "id" to "incoming:$id", "title" to (data["title"] ?: "Talkie"),
            "status" to (data["body"] ?: if (english) "Incoming call" else "কল আসছে"),
            "channel" to if (english) "Incoming calls" else "আসা কল",
            "video" to video, "incoming" to true, "tone" to "incoming", "ringUntil" to deadline,
            "payload" to JSONObject(data).toString(),
            "declineLabel" to if (english) "Decline" else "কেটে দিন",
            "answerLabel" to if (english) "Answer" else "ধরুন",
        )
        val host = data["link"]?.let(Uri::parse)
        val avatar = data["avatarUrl"]
        if (host?.scheme == "https" && host.host != null && avatar?.startsWith("/api/media/avatars/") == true) {
            val origin = "${host.scheme}://${host.authority}"
            arguments["origin"] = origin
            arguments["avatarUrl"] = "$origin$avatar"
        }
        // Use the system call notification if Android won't start a foreground service from this push.
        val service = Intent(this, OngoingCallService::class.java)
        for ((key, value) in arguments) when (value) {
            is String -> service.putExtra(key, value)
            is Boolean -> service.putExtra(key, value)
            is Long -> service.putExtra(key, value)
        }
        runCatching { ContextCompat.startForegroundService(this, service) }
            .onFailure { BubblesPlugin.postCallNotice(this, arguments) }
    }

    private fun postMessage(message: RemoteMessage, device: String, manager: NotificationManager) {
        val data = message.data
        val conversation = data["conversationId"]?.takeIf(idPattern::matches) ?: return
        val id = conversation.hashCode() and Int.MAX_VALUE
        val whenSent = message.sentTime.takeIf { it > 0 } ?: System.currentTimeMillis()
        if (manager.activeNotifications.any { it.id == id && it.tag == conversation && it.notification.`when` >= whenSent }) return
        val english = data["locale"] == "en"
        if (Build.VERSION.SDK_INT >= 26) manager.createNotificationChannel(NotificationChannel(
            "messages", if (english) "Messages" else "মেসেজ", NotificationManager.IMPORTANCE_HIGH,
        ))
        val intent = Intent(this, MainActivity::class.java)
            .setData(Uri.parse("talkie://notification/$conversation"))
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP)
            .putExtra("talkie.bubbles.device", device)
            .putExtra("talkie.bubbles.conversation", conversation)
        val open = PendingIntent.getActivity(this, 0, intent, PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
        val notice = NotificationCompat.Builder(this, "messages")
            .setSmallIcon(R.drawable.ic_stat_talkie).setCategory(NotificationCompat.CATEGORY_MESSAGE)
            .setPriority(NotificationCompat.PRIORITY_HIGH).setVisibility(NotificationCompat.VISIBILITY_PRIVATE)
            .setContentTitle(data["title"] ?: "Talkie")
            .setContentText(data["body"] ?: if (english) "New message" else "নতুন মেসেজ")
            .setAutoCancel(true).setContentIntent(open).setWhen(whenSent)
            .setDefaults(NotificationCompat.DEFAULT_SOUND or NotificationCompat.DEFAULT_VIBRATE)
            .build()
        manager.notify(conversation, id, notice)
    }

    companion object {
        private val idPattern = Regex("[1-9][0-9]{0,19}")
        private const val ringMillis = 45_000L
        private val ended = mutableMapOf<String, Long>()

        @Synchronized private fun rememberEnded(id: String) {
            val now = System.currentTimeMillis()
            ended.values.removeAll { it <= now }
            ended[id] = now + ringMillis
        }

        @Synchronized private fun wasEnded(id: String): Boolean = (ended[id] ?: 0L) > System.currentTimeMillis()
    }
}
