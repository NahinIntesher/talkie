package com.kodofact.talkie

import android.Manifest
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.content.pm.ServiceInfo
import android.media.AudioAttributes
import android.media.AudioManager
import android.media.MediaPlayer
import android.media.RingtoneManager
import android.media.ToneGenerator
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.VibrationEffect
import android.os.Vibrator
import android.os.VibratorManager
import androidx.core.app.NotificationCompat
import androidx.core.app.Person
import androidx.core.app.ServiceCompat
import androidx.core.graphics.drawable.IconCompat
import com.kodofact.talkie.bubbles.Avatars
import java.util.UUID

/**
 * The one owner of a call's notification and sound, for the whole life of the call.
 *
 * An incoming call is started here straight from the push (before Flutter runs), and later updates from the app
 * for the same call change nothing that is already right: the ringtone is started once and plays on through
 * opening the app, locking and unlocking, or the app being swiped away, like WhatsApp's ringing.
 */
class OngoingCallService : Service() {
    private var sessionId: String? = null
    private val intentToken = UUID.randomUUID().toString()
    private var activeTypes = 0
    private var shown: String? = null
    private var sound: String? = null
    private var silenced: String? = null
    private var lastIntent: Intent? = null
    private var loud = false
    /** The call screen was asked to open by itself; if Android kept it closed, fall back to the alerting notice. */
    private val escalate = Runnable {
        if (incomingId != null && !loud && !MainActivity.visible) lastIntent?.let { it.putExtra("quiet", false); shown = null; update(it) }
    }
    private var missed: Pair<String, String>? = null
    private var ringUntil = 0L
    private var player: MediaPlayer? = null
    private var vibrating = false
    private var ringback: ToneGenerator? = null
    private val handler = Handler(Looper.getMainLooper())
    private val ringbackLoop = object : Runnable {
        override fun run() {
            val remaining = ringUntil - System.currentTimeMillis()
            if (remaining <= 0 || sound != "outgoing") return
            runCatching { ringback?.startTone(ToneGenerator.TONE_SUP_RINGTONE, minOf(remaining, 1_800L).toInt()) }
            handler.postDelayed(this, minOf(remaining, 5_000L))
        }
    }
    private val ringTimeout = Runnable {
        stopSound()
        // Nobody answered here: say so at once, like WhatsApp ("Missed voice call" from whom). The server's push
        // notice for the same call uses the same tag and id, so the two never show twice.
        val id = sessionId
        if (id?.startsWith("incoming:") == true) {
            missed?.let { (title, text) -> postMissed(id.removePrefix("incoming:"), title, text) }
            finish()
        }
    }

    val incomingId: String? get() = sessionId?.takeIf { it.startsWith("incoming:") }

    fun cancelIncoming(id: String) {
        if (incomingId == id) finish()
    }

    /** A call or meeting is in progress (not just ringing). */
    val inCall: Boolean get() = sessionId?.let { it.startsWith("call:") || it.startsWith("meet:") } == true

    override fun onCreate() {
        super.onCreate()
        current = this
    }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val id = intent?.getStringExtra("id")
        if (id == null) {
            if (sessionId == null) stopSelf()
            return START_NOT_STICKY
        }
        when (intent.action) {
            "end", "mute" -> {
                if (id == sessionId) MainActivity.channel?.invokeMethod(intent.action!!, id) ?: run { if (intent.action == "end") finish() }
            }
            // From the plain call notice (the service was not running when the call came).
            "decline" -> if (id != sessionId) {
                rememberDeclined(this, id.removePrefix("incoming:"))
                MainActivity.channel?.invokeMethod("decline", id)
                cancelPushNotice(getSystemService(NotificationManager::class.java), id.removePrefix("incoming:"))
                if (sessionId == null) stopSelf()
            } else {
                // Quiet at once; the app tells the server now, or on its next start if it is not running.
                silenced = id
                stopSound()
                val channel = MainActivity.channel
                if (channel != null) channel.invokeMethod("decline", id) else {
                    rememberDeclined(this, id.removePrefix("incoming:"))
                    finish()
                }
            }
            // The caller hung up or someone answered elsewhere (from the push handler).
            "cancel" -> if (id == sessionId) finish()
            else -> update(intent)
        }
        return START_NOT_STICKY
    }

    fun update(intent: Intent) {
        val id = intent.getStringExtra("id") ?: return
        val incoming = intent.getBooleanExtra("incoming", false)
        if (id != sessionId) {
            stopSound()
            shown = null
            loud = false
        }
        sessionId = id
        val manager = getSystemService(NotificationManager::class.java)
        // While the full-screen call is on screen (like WhatsApp), the notice stays quiet: no banner on top of it.
        // When the screen could not open, the notice alerts with Answer / Decline instead.
        val quiet = incoming && intent.getBooleanExtra("quiet", false) && !(id == sessionId && loud)
        if (incoming && !quiet) loud = true
        val channelId = if (!incoming) "ongoing_calls" else if (quiet) "incoming_call_quiet" else "incoming_call_screen"
        if (Build.VERSION.SDK_INT >= 26) {
            val name = intent.getStringExtra("channel") ?: "Calls"
            val importance = if (quiet) NotificationManager.IMPORTANCE_LOW else NotificationManager.IMPORTANCE_HIGH
            manager.createNotificationChannel(NotificationChannel(channelId, name, importance).apply {
                // The service plays the ringtone itself, so the notification stays silent.
                setSound(null, null)
                enableVibration(false)
                lockscreenVisibility = android.app.Notification.VISIBILITY_PUBLIC
            })
        }
        handler.removeCallbacks(escalate)
        if (quiet) handler.postDelayed(escalate, 2_500)
        val title = intent.getStringExtra("title") ?: "Talkie"
        val status = intent.getStringExtra("status")
        val video = intent.getBooleanExtra("video", false)
        val since = intent.getLongExtra("since", 0)
        val mediaActive = intent.getBooleanExtra("mediaActive", false)
        val muteLabel = intent.getStringExtra("muteLabel")
        val signature = listOf(id, channelId, Avatars.cached(intent.getStringExtra("avatarUrl")) != null, title, status, video, since, mediaActive, muteLabel, intent.getBooleanExtra("camera", false)).joinToString("|")

        val immutable = PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT
        fun open(action: String, code: Int): PendingIntent {
            val activity = Intent(this, MainActivity::class.java)
                .setData(Uri.Builder().scheme("talkie").authority("ongoing").appendPath(id).appendPath(action).build())
                .putExtra("ongoingId", id).putExtra("callAction", action).putExtra("callToken", intentToken)
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_REORDER_TO_FRONT)
            return PendingIntent.getActivity(this, code, activity, immutable)
        }
        fun action(name: String): PendingIntent {
            val command = Intent(this, OngoingCallService::class.java).setAction(name)
                .setData(Uri.Builder().scheme("talkie").authority("ongoing").appendPath(id).appendPath(name).build()).putExtra("id", id)
            return PendingIntent.getService(this, 0, command, immutable)
        }
        lastIntent = intent
        missed = intent.getStringExtra("missedText")?.let { title to it }
        // The other person's photo, or the same initials placeholder as in the app; the photo loads in the background.
        val avatarUrl = intent.getStringExtra("avatarUrl")
        val photo = Avatars.cached(avatarUrl)
        if (photo == null && avatarUrl != null) {
            val origin = intent.getStringExtra("origin")
            Thread {
                if (Avatars.download(avatarUrl, origin, 128) != null) handler.post {
                    if (sessionId == id) lastIntent?.let { shown = null; update(it) }
                }
            }.start()
        }
        val face = photo ?: Avatars.placeholder(title, 128)
        val person = Person.Builder().setName(title).setIcon(IconCompat.createWithBitmap(face)).setImportant(true).build()
        val style = if (incoming) NotificationCompat.CallStyle.forIncomingCall(person, action("decline"), open("answer", 714))
            else NotificationCompat.CallStyle.forOngoingCall(person, action("end"))
        val builder = NotificationCompat.Builder(this, channelId)
            .setSmallIcon(R.drawable.ic_stat_talkie)
            .setStyle(style.setIsVideo(video))
            .setContentTitle(title).setContentText(status)
            .setContentIntent(open("open", 713))
            .setOngoing(true).setOnlyAlertOnce(true).setSilent(!incoming || quiet)
            .setCategory(NotificationCompat.CATEGORY_CALL)
            .setVisibility(NotificationCompat.VISIBILITY_PUBLIC)
            .setPriority(if (incoming) NotificationCompat.PRIORITY_MAX else NotificationCompat.PRIORITY_HIGH)
            .setWhen(since).setUsesChronometer(since > 0).setShowWhen(since > 0)
            .setForegroundServiceBehavior(NotificationCompat.FOREGROUND_SERVICE_IMMEDIATE)
        // Over the lock screen and while the phone is idle, Android opens the call screen itself.
        if (incoming && !quiet) builder.setFullScreenIntent(open("open", 715), true)
        if (mediaActive && muteLabel != null) builder.addAction(0, muteLabel, action("mute"))
        val notification = builder.build()
        var types = ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PLAYBACK
        if (Build.VERSION.SDK_INT >= 30 && mediaActive) {
            if (checkSelfPermission(Manifest.permission.RECORD_AUDIO) == PackageManager.PERMISSION_GRANTED)
                types = types or ServiceInfo.FOREGROUND_SERVICE_TYPE_MICROPHONE
            if (intent.getBooleanExtra("camera", false) && checkSelfPermission(Manifest.permission.CAMERA) == PackageManager.PERMISSION_GRANTED)
                types = types or ServiceInfo.FOREGROUND_SERVICE_TYPE_CAMERA
        }
        if (Build.VERSION.SDK_INT >= 29 && mediaActive && sharingScreen)
            types = types or ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PROJECTION
        try {
            if (types != activeTypes) {
                ServiceCompat.startForeground(this, NOTICE, notification, types)
                activeTypes = types
                shown = signature
            } else if (signature != shown) {
                manager.notify(NOTICE, notification)
                shown = signature
            }
        } catch (_: SecurityException) {
            // An activity can leave the foreground while a permission dialog is closing.
            if (activeTypes == 0) { stopSelf(); return }
            manager.notify(NOTICE, notification)
            shown = signature
        } catch (_: RuntimeException) {
            // Not allowed to run in the foreground from here.
            if (activeTypes == 0) { stopSelf(); return }
        }
        if (incoming) cancelPushNotice(manager, id.removePrefix("incoming:"))
        updateSound(intent.getStringExtra("tone"), intent.getLongExtra("ringUntil", 0), intent.getBooleanExtra("audible", true))
    }

    /** Answer was tapped: quiet at once, while the app connects the call. */
    /** Re-shows the current notice so the service's types follow [sharingScreen]. */
    fun refreshTypes() {
        lastIntent?.let { shown = null; update(it) }
    }

    fun silence() {
        silenced = sessionId
        stopSound()
    }

    fun ownsOpenIntent(id: String, token: String?): Boolean = id == sessionId && token == intentToken

    /** Stops whatever is showing and ends the service. */
    fun finish() {
        stopSound()
        sharingScreen = false
        sessionId = null
        shown = null
        activeTypes = 0
        ServiceCompat.stopForeground(this, ServiceCompat.STOP_FOREGROUND_REMOVE)
        stopSelf()
    }

    private fun postMissed(callId: String, title: String, text: String) {
        val manager = getSystemService(NotificationManager::class.java)
        val launch = packageManager.getLaunchIntentForPackage(packageName) ?: return
        val open = PendingIntent.getActivity(this, 716, launch.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK), PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
        val face = Avatars.cached(lastIntent?.getStringExtra("avatarUrl")) ?: Avatars.placeholder(title, 128)
        val notice = NotificationCompat.Builder(this, "messages")
            .setSmallIcon(R.drawable.ic_stat_talkie)
            .setContentTitle(title).setContentText(text).setLargeIcon(face)
            .setCategory(NotificationCompat.CATEGORY_MISSED_CALL)
            .setPriority(NotificationCompat.PRIORITY_HIGH)
            .setAutoCancel(true).setContentIntent(open)
            .build()
        runCatching { manager.notify(callId, 0, notice) }
    }

    private fun cancelPushNotice(manager: NotificationManager, id: String) {
        val noticeId = id.fold(19) { hash, char -> (31 * hash + char.code) and 0x7fffffff }
        manager.cancel(id, noticeId)
    }

    private fun updateSound(next: String?, until: Long, audible: Boolean) {
        if (!audible || next == null || until <= System.currentTimeMillis()) {
            stopSound()
            return
        }
        handler.removeCallbacks(ringTimeout)
        handler.postDelayed(ringTimeout, until - System.currentTimeMillis())
        ringUntil = until
        if (next == "incoming" && silenced == sessionId) return
        // Already playing this sound: leave it alone, never restart it.
        if (next == sound) return
        stopSound()
        sound = next
        if (next == "outgoing") {
            // The caller hears a ringback (like a SIM or WhatsApp call) through the call's own route: earpiece,
            // speaker or headset. A looping file keeps playing when the call switches the audio mode, unlike ToneGenerator.
            runCatching {
                player = MediaPlayer().apply {
                    setAudioAttributes(AudioAttributes.Builder()
                        .setUsage(AudioAttributes.USAGE_VOICE_COMMUNICATION_SIGNALLING)
                        .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION).build())
                    resources.openRawResourceFd(R.raw.ringback).use { setDataSource(it.fileDescriptor, it.startOffset, it.length) }
                    isLooping = true
                    prepare()
                    start()
                }
            }.onFailure {
                player?.release()
                player = null
                runCatching { ringback = ToneGenerator(AudioManager.STREAM_VOICE_CALL, 80) }
                ringbackLoop.run()
            }
            return
        }
        val audio = getSystemService(AudioManager::class.java)
        val filter = getSystemService(NotificationManager::class.java).currentInterruptionFilter
        val quiet = filter == NotificationManager.INTERRUPTION_FILTER_NONE || filter == NotificationManager.INTERRUPTION_FILTER_ALARMS
        if (quiet) return
        if (audio.ringerMode == AudioManager.RINGER_MODE_NORMAL) {
            runCatching {
                val uri = RingtoneManager.getActualDefaultRingtoneUri(this, RingtoneManager.TYPE_RINGTONE)
                    ?: RingtoneManager.getDefaultUri(RingtoneManager.TYPE_RINGTONE)
                player = MediaPlayer().apply {
                    setAudioAttributes(AudioAttributes.Builder()
                        .setUsage(AudioAttributes.USAGE_NOTIFICATION_RINGTONE)
                        .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION).build())
                    setDataSource(this@OngoingCallService, uri)
                    isLooping = true
                    prepare()
                    start()
                }
            }.onFailure { player?.release(); player = null }
        }
        if (audio.ringerMode != AudioManager.RINGER_MODE_SILENT) vibrate()
    }

    private fun vibrator(): Vibrator? = if (Build.VERSION.SDK_INT >= 31)
        getSystemService(VibratorManager::class.java)?.defaultVibrator
    else @Suppress("DEPRECATION") getSystemService(Context.VIBRATOR_SERVICE) as? Vibrator

    private fun vibrate() {
        val vibrator = vibrator() ?: return
        if (!vibrator.hasVibrator()) return
        val pattern = longArrayOf(0, 800, 1_000)
        runCatching {
            if (Build.VERSION.SDK_INT >= 26) {
                val attributes = AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_NOTIFICATION_RINGTONE).build()
                @Suppress("DEPRECATION")
                vibrator.vibrate(VibrationEffect.createWaveform(pattern, 1), attributes)
            } else @Suppress("DEPRECATION") vibrator.vibrate(pattern, 1)
            vibrating = true
        }
    }

    private fun stopSound() {
        handler.removeCallbacks(ringbackLoop)
        handler.removeCallbacks(ringTimeout)
        runCatching { player?.stop() }
        player?.release()
        player = null
        if (vibrating) runCatching { vibrator()?.cancel() }
        vibrating = false
        ringback?.release()
        ringback = null
        sound = null
    }

    override fun onTaskRemoved(rootIntent: Intent?) {
        // Swiping Talkie away ends a call in progress (its media lives in the app), but an incoming call keeps ringing.
        if (incomingId == null) finish()
        super.onTaskRemoved(rootIntent)
    }

    override fun onDestroy() {
        if (current === this) current = null
        stopSound()
        super.onDestroy()
    }

    companion object {
        private const val NOTICE = 411
        private const val PREFS = "talkie_calls"

        var current: OngoingCallService? = null
            private set

        /** The person is sharing their screen: Android needs the service to say so before capture starts. */
        var sharingScreen = false

        fun rememberDeclined(context: Context, callId: String) {
            context.getSharedPreferences(PREFS, Context.MODE_PRIVATE).edit().putString("declined", callId).apply()
        }

        fun takeDeclined(context: Context): String? {
            val prefs = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
            val id = prefs.getString("declined", null)
            if (id != null) prefs.edit().remove("declined").apply()
            return id
        }
    }
}
