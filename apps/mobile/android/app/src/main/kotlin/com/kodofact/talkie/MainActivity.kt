package com.kodofact.talkie

import android.app.PictureInPictureParams
import android.content.Intent
import android.content.pm.PackageManager
import android.content.res.Configuration
import android.os.Build
import android.util.Rational
import android.view.WindowManager
import androidx.core.content.ContextCompat
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import org.json.JSONObject

class MainActivity : FlutterActivity() {
    private var pipEnabled = false
    private var openId: String? = null
    private var openAction = "open"
    private var meetCode: String? = null
    private var meetChannel: MethodChannel? = null
    private var shareChannel: MethodChannel? = null
    private val sharedText = ArrayDeque<String>()

    override fun configureFlutterEngine(engine: FlutterEngine) {
        super.configureFlutterEngine(engine)
        readCallIntent(intent, false)
        readMeetIntent(intent)
        takeShareIntent(intent)
        shareChannel = MethodChannel(engine.dartExecutor.binaryMessenger, "talkie/shared-text")
        shareChannel?.setMethodCallHandler { call, result ->
            if (call.method == "take") result.success(sharedText.removeFirstOrNull()) else result.notImplemented()
        }
        meetChannel = MethodChannel(engine.dartExecutor.binaryMessenger, "talkie/meet-link")
        meetChannel?.setMethodCallHandler { call, result ->
            if (call.method == "take") {
                result.success(meetCode)
                meetCode = null
            } else result.notImplemented()
        }
        channel = MethodChannel(engine.dartExecutor.binaryMessenger, "talkie/ongoing")
        channel?.setMethodCallHandler { call, result ->
            when (call.method) {
                "update" -> {
                    val data = call.arguments as Map<*, *>
                    setPip(data["pip"] == true)
                    val service = Intent(this, OngoingCallService::class.java)
                    for ((key, value) in data) when (value) {
                        is String -> service.putExtra(key as String, value)
                        is Boolean -> service.putExtra(key as String, value)
                        is Number -> service.putExtra(key as String, value.toLong())
                    }
                    try {
                        val current = OngoingCallService.current
                        if (current == null) ContextCompat.startForegroundService(this, service) else current.update(service)
                        result.success(null)
                    } catch (e: RuntimeException) {
                        result.error("foreground_service", e.message, null)
                    }
                }
                "stop" -> {
                    setPip(false)
                    setCallWindow(false)
                    stopService(Intent(this, OngoingCallService::class.java))
                    result.success(null)
                }
                "screen" -> {
                    OngoingCallService.sharingScreen = call.arguments == true
                    try {
                        OngoingCallService.current?.refreshTypes()
                        result.success(OngoingCallService.current != null)
                    } catch (e: RuntimeException) {
                        OngoingCallService.sharingScreen = false
                        result.error("foreground_service", e.message, null)
                    }
                }
                "background" -> { if (!enterPip()) moveTaskToBack(true); result.success(null) }
                "callWindow" -> { setCallWindow(call.arguments == true); result.success(null) }
                "keepAwake" -> {
                    if (call.arguments == true) window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                    else window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                    result.success(null)
                }
                "takeDeclined" -> result.success(OngoingCallService.takeDeclined(this))
                "takeOpen" -> {
                    result.success(openId?.let { mapOf("id" to it, "action" to openAction) })
                    openId = null
                }
                else -> result.notImplemented()
            }
        }
    }

    private fun setCallWindow(show: Boolean) {
        if (Build.VERSION.SDK_INT >= 27) {
            setShowWhenLocked(show)
            setTurnScreenOn(show)
        } else {
            @Suppress("DEPRECATION")
            val flags = WindowManager.LayoutParams.FLAG_SHOW_WHEN_LOCKED or WindowManager.LayoutParams.FLAG_TURN_SCREEN_ON
            if (show) window.addFlags(flags) else window.clearFlags(flags)
        }
    }

    private fun readCallIntent(intent: Intent, emit: Boolean) {
        val serviceId = intent.getStringExtra("ongoingId")?.takeIf {
            OngoingCallService.current?.ownsOpenIntent(it, intent.getStringExtra("callToken")) == true
        }
        val payload = if (intent.action == "SELECT_NOTIFICATION" || intent.action == "talkie.INCOMING_CALL") intent.getStringExtra("payload") else null
        val pushId = payload?.let {
            runCatching {
                val item = JSONObject(it)
                item.optString("callId").takeIf { id -> item.optString("type") == "call" && id.matches(Regex("[0-9]{1,20}")) }
            }.getOrNull()
        }
        val id = serviceId ?: pushId?.let { "incoming:$it" } ?: return
        // Opened for an incoming call: show over the lock screen and wake the display, like a phone call.
        if (pushId != null || serviceId?.startsWith("incoming:") == true) setCallWindow(true)
        openId = id
        openAction = if (intent.getStringExtra("callAction") == "answer") "answer" else "open"
        if (openAction == "answer") {
            OngoingCallService.current?.silence()
            // Answered from the plain call notice: stop its ringing at once.
            if (pushId != null) {
                val noticeId = pushId.fold(19) { hash, char -> (31 * hash + char.code) and 0x7fffffff }
                getSystemService(android.app.NotificationManager::class.java).cancel(pushId, noticeId)
            }
        }
        if (emit && channel != null) {
            channel?.invokeMethod(openAction, id)
            openId = null
        }
    }

    private fun canPip() = Build.VERSION.SDK_INT >= 26 && packageManager.hasSystemFeature(PackageManager.FEATURE_PICTURE_IN_PICTURE)

    private fun setPip(enabled: Boolean) {
        if (enabled == pipEnabled) return
        pipEnabled = enabled
        if (canPip() && Build.VERSION.SDK_INT >= 31) {
            setPictureInPictureParams(PictureInPictureParams.Builder().setAspectRatio(Rational(4, 3)).setAutoEnterEnabled(enabled).build())
        }
    }

    private fun enterPip(): Boolean {
        if (!pipEnabled || !canPip() || Build.VERSION.SDK_INT < 26) return false
        return try { enterPictureInPictureMode(PictureInPictureParams.Builder().setAspectRatio(Rational(4, 3)).build()) }
        catch (_: IllegalStateException) { false }
    }

    override fun onUserLeaveHint() {
        super.onUserLeaveHint()
        if (Build.VERSION.SDK_INT < 31) enterPip()
    }

    override fun onPictureInPictureModeChanged(active: Boolean, config: Configuration) {
        super.onPictureInPictureModeChanged(active, config)
        channel?.invokeMethod("pip", active)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        readCallIntent(intent, true)
        readMeetIntent(intent)
        takeShareIntent(intent)
    }

    private fun takeShareIntent(intent: Intent) {
        if (intent.action != Intent.ACTION_SEND || intent.type !in setOf("text/plain", "text/uri-list")) return
        val text = runCatching {
            intent.getCharSequenceExtra(Intent.EXTRA_TEXT)?.toString()?.trim()
                ?: intent.clipData?.takeIf { it.itemCount > 0 }?.getItemAt(0)?.text?.toString()?.trim()
        }.getOrNull()?.takeIf { it.isNotEmpty() && it.length <= 16000 } ?: return
        if (sharedText.size == 5) sharedText.removeFirst()
        sharedText.addLast(text)
        intent.removeExtra(Intent.EXTRA_TEXT)
        intent.clipData = null
        shareChannel?.invokeMethod("available", null)
    }

    private fun readMeetIntent(intent: Intent) {
        val uri = intent.data ?: return
        if (intent.action != Intent.ACTION_VIEW || uri.scheme != "talkie" || uri.host != "meet") return
        val code = uri.pathSegments.singleOrNull() ?: return
        if (!code.matches(Regex("[a-z]{3}-[a-z]{4}-[a-z]{3}"))) return
        meetCode = code
        meetChannel?.invokeMethod("available", null)
    }

    override fun cleanUpFlutterEngine(engine: FlutterEngine) {
        meetChannel?.setMethodCallHandler(null)
        meetChannel = null
        shareChannel?.setMethodCallHandler(null)
        shareChannel = null
        channel?.setMethodCallHandler(null)
        channel = null
        // A call in progress ends with the app, but an incoming call keeps ringing until it is answered or declined.
        if (OngoingCallService.current?.incomingId == null) stopService(Intent(this, OngoingCallService::class.java))
        super.cleanUpFlutterEngine(engine)
    }

    /**
     * Back on the first screen would close Talkie, and with it a call or meeting in progress. During a call it only
     * sends Talkie to the background (as WhatsApp does); the call ends only from its own End button, the
     * notification, or by swiping Talkie away from recent apps.
     */
    override fun popSystemNavigator(): Boolean {
        val service = OngoingCallService.current
        if (service != null && service.inCall) {
            moveTaskToBack(true)
            return true
        }
        return super.popSystemNavigator()
    }

    override fun onResume() {
        super.onResume()
        visible = true
    }

    override fun onPause() {
        visible = false
        super.onPause()
    }

    companion object {
        var channel: MethodChannel? = null
            private set

        /** Whether Talkie is on screen (the call service uses it to tell if the call screen really opened). */
        @Volatile var visible = false
            private set
    }
}
