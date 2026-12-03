package com.kodofact.talkie.bubbles;

import android.content.Context;
import android.content.SharedPreferences;
import android.os.Bundle;
import android.util.Log;
import android.view.Gravity;
import android.view.WindowManager;
import androidx.annotation.NonNull;
import io.flutter.embedding.android.FlutterActivity;
import io.flutter.embedding.engine.FlutterEngine;
import io.flutter.embedding.engine.plugins.FlutterPlugin;

public final class FloatingChatActivity extends FlutterActivity {
    static final String CHAT_HEAD = "talkie.chat_head";
    private SharedPreferences preferences;
    private final SharedPreferences.OnSharedPreferenceChangeListener featureChanged =
            (prefs, name) -> { if (!isEnabled()) finish(); };

    @Override
    protected void onCreate(Bundle state) {
        if (isChatHead()) setTheme(R.style.TalkieChatHeadPanel);
        super.onCreate(state);
        preferences = isChatHead() ? ChatHeads.prefs(this) : getSharedPreferences("talkie_conversation_bubbles", Context.MODE_PRIVATE);
        preferences.registerOnSharedPreferenceChangeListener(featureChanged);
        if (!isEnabled()) finish();
    }

    @Override
    protected void onDestroy() {
        if (preferences != null) preferences.unregisterOnSharedPreferenceChangeListener(featureChanged);
        super.onDestroy();
    }

    private boolean isEnabled() {
        String device = getIntent().getStringExtra(BubblesPlugin.DEVICE);
        if (isChatHead()) return BubblesPlugin.validId(device) && ChatHeads.active(this, device);
        return BubblesPlugin.validId(device) && device.equals(preferences.getString(BubblesPlugin.DEVICE, null));
    }

    boolean isChatHead() {
        return getIntent().getBooleanExtra(CHAT_HEAD, false);
    }

    @Override
    public void onResume() {
        super.onResume();
        if (!isChatHead()) return;
        if (!isEnabled()) { finish(); return; }
        sizePanel();
    }

    @Override
    public void onConfigurationChanged(@NonNull android.content.res.Configuration config) {
        super.onConfigurationChanged(config);
        if (isChatHead()) sizePanel();
    }

    private void sizePanel() {
        var metrics = getResources().getDisplayMetrics();
        var window = getWindow();
        int width = Math.min(metrics.widthPixels - Math.round(24 * metrics.density), Math.round(560 * metrics.density));
        int height = Math.min(Math.round(metrics.heightPixels * 0.82f), Math.round(760 * metrics.density));
        window.setGravity(Gravity.CENTER);
        window.setLayout(width, height);
        window.setSoftInputMode(WindowManager.LayoutParams.SOFT_INPUT_ADJUST_RESIZE);
        setFinishOnTouchOutside(true);
    }

    /**
     * The bubble runs its own Flutter engine. It must not load the call plugins (WebRTC, LiveKit): when the bubble
     * closes, the WebRTC plugin's detach stops Android's shared audio routing, which silenced a call running in the
     * main app. So every generated plugin is registered here except those two.
     */
    private static final String[] PLUGINS = {
            "com.mr.flutter.plugin.filepicker.FilePickerPlugin",
            "com.ryanheise.audio_session.AudioSessionPlugin",
            "dev.fluttercommunity.plus.connectivity.ConnectivityPlugin",
            "dev.fluttercommunity.plus.device_info.DeviceInfoPlusPlugin",
            "io.flutter.plugins.firebase.core.FlutterFirebaseCorePlugin",
            "io.flutter.plugins.firebase.messaging.FlutterFirebaseMessagingPlugin",
            "com.dexterous.flutterlocalnotifications.FlutterLocalNotificationsPlugin",
            "io.flutter.plugins.flutter_plugin_android_lifecycle.FlutterAndroidLifecyclePlugin",
            "com.it_nomads.fluttersecurestorage.FlutterSecureStoragePlugin",
            "io.flutter.plugins.imagepicker.ImagePickerPlugin",
            "com.github.dart_lang.jni.JniPlugin",
            "com.github.dart_lang.jni_flutter.JniFlutterPlugin",
            "com.ryanheise.just_audio.JustAudioPlugin",
            "com.crazecoder.openfile.OpenFilePlugin",
            "com.baseflow.permissionhandler.PermissionHandlerPlugin",
            "com.llfbandit.record.RecordPlugin",
            "de.skycoder42.sodium_libs.SodiumLibsPlugin",
            "com.tekartik.sqflite.SqflitePlugin",
            "com.kodofact.talkie.bubbles.BubblesPlugin",
            "io.flutter.plugins.urllauncher.UrlLauncherPlugin",
            "io.flutter.plugins.videoplayer.VideoPlayerPlugin",
    };

    @Override
    public void configureFlutterEngine(@NonNull FlutterEngine engine) {
        // Deliberately not super: that would register every plugin, the call plugins included.
        for (String name : PLUGINS) {
            try {
                engine.getPlugins().add((FlutterPlugin) Class.forName(name).getDeclaredConstructor().newInstance());
            } catch (Exception | LinkageError missing) {
                Log.w("TalkieBubbles", "Plugin not available in the chat bubble: " + name);
            }
        }
    }

    @Override
    public String getInitialRoute() {
        String device = getIntent().getStringExtra(BubblesPlugin.DEVICE);
        String conversation = getIntent().getStringExtra(BubblesPlugin.CONVERSATION);
        return BubblesPlugin.validId(device) && BubblesPlugin.validId(conversation)
                ? "/floating-chat/" + device + "/" + conversation + (isChatHead() ? "/head" : "")
                : "/floating-chat";
    }
}
