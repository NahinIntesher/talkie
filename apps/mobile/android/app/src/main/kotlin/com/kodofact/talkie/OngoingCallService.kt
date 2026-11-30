package com.kodofact.talkie

import android.Manifest
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Intent
import android.content.pm.PackageManager
import android.content.pm.ServiceInfo
import android.media.AudioAttributes
import android.media.AudioManager
import android.media.Ringtone
import android.media.RingtoneManager
import android.media.ToneGenerator
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import androidx.core.app.NotificationCompat
import androidx.core.app.Person
import androidx.core.app.ServiceCompat
import java.util.UUID

class OngoingCallService : Service() {
    private var sessionId: String? = null
    private val intentToken = UUID.randomUUID().toString()
    private var activeTypes = 0
    private var sound: String? = null
    private var ringUntil = 0L
    private var ringtone: Ringtone? = null
    private var ringback: ToneGenerator? = null
    private val audio = Handler(Looper.getMainLooper())
    private val repeatSound = object : Runnable {
        override fun run() {
            val remaining = ringUntil - System.currentTimeMillis()
            if (remaining <= 0) {
                stopSound()
                return
            }
            runCatching {
                if (sound == "incoming" && ringtone?.isPlaying == false) ringtone?.play()
                if (sound == "outgoing") ringback?.startTone(ToneGenerator.TONE_SUP_RINGTONE, minOf(remaining, 1_800L).toInt())
            }
            audio.postDelayed(this, minOf(remaining, if (sound == "outgoing") 5_000L else 500L))
        }
    }

    override fun onCreate() {
        super.onCreate()
        current = this
    }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val id = intent?.getStringExtra("id") ?: return START_NOT_STICKY
        if (intent.action == "end" || intent.action == "mute" || intent.action == "decline") {
            if (id == sessionId) {
                val channel = MainActivity.channel
                if (channel != null) channel.invokeMethod(intent.action!!, id) else stopSelf()
            }
            return START_NOT_STICKY
        }
        update(intent)
        return START_NOT_STICKY
    }

    fun update(intent: Intent) {
        val id = intent.getStringExtra("id") ?: return
        if (id != sessionId) stopSound()
        sessionId = id
        val manager = getSystemService(NotificationManager::class.java)
        val channelId = "ongoing_calls"
        val incoming = intent.getBooleanExtra("incoming", false)
        if (Build.VERSION.SDK_INT >= 26) {
            manager.createNotificationChannel(NotificationChannel(channelId, intent.getStringExtra("channel"), NotificationManager.IMPORTANCE_HIGH).apply {
                setSound(null, null)
                enableVibration(false)
            })
        }
        val immutable = PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT
        fun open(action: String): PendingIntent {
            val activity = Intent(this, MainActivity::class.java)
                .setData(Uri.Builder().scheme("talkie").authority("ongoing").appendPath(id).appendPath(action).build())
                .putExtra("ongoingId", id).putExtra("callAction", action).putExtra("callToken", intentToken)
                .addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP)
            return PendingIntent.getActivity(this, 713, activity, immutable)
        }
        fun action(name: String): PendingIntent {
            val command = Intent(this, OngoingCallService::class.java).setAction(name)
                .setData(Uri.Builder().scheme("talkie").authority("ongoing").appendPath(id).appendPath(name).build()).putExtra("id", id)
            return PendingIntent.getService(this, 0, command, immutable)
        }
        val person = Person.Builder().setName(intent.getStringExtra("title") ?: "Talkie").build()
        val since = intent.getLongExtra("since", 0)
        val video = intent.getBooleanExtra("video", false)
        val style = if (incoming) NotificationCompat.CallStyle.forIncomingCall(person, action("decline"), open("answer"))
            else NotificationCompat.CallStyle.forOngoingCall(person, action("end"))
        val builder = NotificationCompat.Builder(this, channelId)
            .setSmallIcon(R.drawable.ic_stat_talkie)
            .setStyle(style.setIsVideo(video))
            .setContentTitle(person.name).setContentText(intent.getStringExtra("status"))
            .setContentIntent(open("open"))
            .setOngoing(true).setOnlyAlertOnce(true).setSilent(true)
            .setCategory(NotificationCompat.CATEGORY_CALL).setVisibility(NotificationCompat.VISIBILITY_PRIVATE)
            .setPriority(NotificationCompat.PRIORITY_HIGH)
            .setWhen(since).setUsesChronometer(since > 0).setShowWhen(since > 0)
            .setForegroundServiceBehavior(NotificationCompat.FOREGROUND_SERVICE_IMMEDIATE)
        if (intent.getBooleanExtra("mediaActive", false)) builder.addAction(0, intent.getStringExtra("muteLabel"), action("mute"))
        val notification = builder.build()
        var types = ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PLAYBACK
        if (Build.VERSION.SDK_INT >= 30 && intent.getBooleanExtra("mediaActive", false)) {
            if (checkSelfPermission(Manifest.permission.RECORD_AUDIO) == PackageManager.PERMISSION_GRANTED)
                types = types or ServiceInfo.FOREGROUND_SERVICE_TYPE_MICROPHONE
            if (intent.getBooleanExtra("camera", false) && checkSelfPermission(Manifest.permission.CAMERA) == PackageManager.PERMISSION_GRANTED)
                types = types or ServiceInfo.FOREGROUND_SERVICE_TYPE_CAMERA
        }
        try {
            if (types != activeTypes) {
                ServiceCompat.startForeground(this, 411, notification, types)
                activeTypes = types
            } else manager.notify(411, notification)
            if (incoming) cancelPushRingtone(manager, id.removePrefix("incoming:"))
            updateSound(intent.getStringExtra("tone"), intent.getLongExtra("ringUntil", 0), intent.getBooleanExtra("audible", true))
        } catch (_: SecurityException) {
            // An activity can leave the foreground while a permission dialog is closing.
            if (activeTypes == 0) stopSelf() else {
                manager.notify(411, notification)
                updateSound(intent.getStringExtra("tone"), intent.getLongExtra("ringUntil", 0), intent.getBooleanExtra("audible", true))
            }
        }
    }

    fun ownsOpenIntent(id: String, token: String?): Boolean = id == sessionId && token == intentToken

    private fun cancelPushRingtone(manager: NotificationManager, id: String) {
        val noticeId = id.fold(19) { hash, char -> (31 * hash + char.code) and 0x7fffffff }
        manager.cancel(id, noticeId)
    }

    private fun updateSound(next: String?, until: Long, audible: Boolean) {
        if (!audible || next == null || until <= System.currentTimeMillis()) {
            stopSound()
            return
        }
        ringUntil = until
        if (next == sound) return
        stopSound()
        sound = next
        runCatching {
            if (next == "outgoing") {
                ringback = ToneGenerator(AudioManager.STREAM_VOICE_CALL, 65)
            } else {
                val manager = getSystemService(AudioManager::class.java)
                val filter = getSystemService(NotificationManager::class.java).currentInterruptionFilter
                if (manager.ringerMode == AudioManager.RINGER_MODE_NORMAL &&
                    filter != NotificationManager.INTERRUPTION_FILTER_NONE && filter != NotificationManager.INTERRUPTION_FILTER_ALARMS) {
                    ringtone = RingtoneManager.getRingtone(this, RingtoneManager.getDefaultUri(RingtoneManager.TYPE_RINGTONE))
                    ringtone?.audioAttributes = AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_NOTIFICATION_RINGTONE).build()
                    if (Build.VERSION.SDK_INT >= 28) ringtone?.isLooping = true
                }
            }
        }
        repeatSound.run()
    }

    private fun stopSound() {
        audio.removeCallbacks(repeatSound)
        ringtone?.stop()
        ringtone = null
        ringback?.release()
        ringback = null
        sound = null
    }

    override fun onDestroy() {
        if (current === this) current = null
        stopSound()
        super.onDestroy()
    }

    companion object {
        var current: OngoingCallService? = null
            private set
    }
}
