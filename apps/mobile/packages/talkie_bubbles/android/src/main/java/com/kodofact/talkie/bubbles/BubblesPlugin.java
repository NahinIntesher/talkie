package com.kodofact.talkie.bubbles;

import android.app.Activity;
import android.app.Notification;
import android.app.NotificationManager;
import android.app.PendingIntent;
import android.app.Person;
import android.content.ActivityNotFoundException;
import android.content.Context;
import android.content.Intent;
import android.content.SharedPreferences;
import android.content.pm.PackageInfo;
import android.content.pm.PackageManager;
import android.content.pm.ShortcutInfo;
import android.content.pm.ShortcutManager;
import android.graphics.Bitmap;
import android.graphics.BitmapFactory;
import android.graphics.Canvas;
import android.graphics.Paint;
import android.graphics.Typeface;
import android.graphics.drawable.Icon;
import android.net.Uri;
import android.os.Build;
import android.provider.Settings;
import android.service.notification.StatusBarNotification;
import android.util.Log;
import io.flutter.embedding.engine.plugins.FlutterPlugin;
import io.flutter.embedding.engine.plugins.activity.ActivityAware;
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding;
import io.flutter.plugin.common.MethodCall;
import io.flutter.plugin.common.MethodChannel;
import io.flutter.plugin.common.PluginRegistry;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import java.util.regex.Pattern;

public final class BubblesPlugin implements FlutterPlugin, ActivityAware, MethodChannel.MethodCallHandler,
        PluginRegistry.NewIntentListener {
    static final String DEVICE = "talkie.bubbles.device";
    static final String CONVERSATION = "talkie.bubbles.conversation";
    private static final String PREFIX = "talkie-chat:";
    private static final Pattern ID = Pattern.compile("[1-9][0-9]{0,19}");
    private Context context;
    private MethodChannel channel;
    private MethodChannel appInfoChannel;
    private AudioRoutes audioRoutes;
    private MediaTools mediaTools;
    private ActivityPluginBinding binding;
    private Map<String, String> pending;

    static boolean validId(String value) {
        return value != null && ID.matcher(value).matches();
    }

    @Override
    public void onAttachedToEngine(FlutterPluginBinding engine) {
        context = engine.getApplicationContext();
        channel = new MethodChannel(engine.getBinaryMessenger(), "talkie/bubbles");
        channel.setMethodCallHandler(this);
        // Registered on both the main and floating-chat engines.
        appInfoChannel = new MethodChannel(engine.getBinaryMessenger(), "talkie/app-info");
        appInfoChannel.setMethodCallHandler((call, result) -> {
            if (call.method.equals("versionName")) {
                try {
                    result.success(context.getPackageManager().getPackageInfo(context.getPackageName(), 0).versionName);
                } catch (PackageManager.NameNotFoundException error) {
                    result.success(null);
                }
                return;
            }
            if (!call.method.equals("version")) {
                result.notImplemented();
                return;
            }
            try {
                result.success(installedVersion());
            } catch (PackageManager.NameNotFoundException error) {
                result.error("version_unavailable", "Could not read the installed version.", null);
            }
        });
        audioRoutes = new AudioRoutes(context, engine.getBinaryMessenger());
        mediaTools = new MediaTools(context, engine.getBinaryMessenger());
    }

    @SuppressWarnings("deprecation")
    private long installedVersion() throws PackageManager.NameNotFoundException {
        PackageInfo info = context.getPackageManager().getPackageInfo(context.getPackageName(), 0);
        return Build.VERSION.SDK_INT >= 28 ? info.getLongVersionCode() : info.versionCode;
    }

    @Override
    public void onDetachedFromEngine(FlutterPluginBinding engine) {
        channel.setMethodCallHandler(null);
        appInfoChannel.setMethodCallHandler(null);
        if (audioRoutes != null) audioRoutes.dispose();
        if (mediaTools != null) mediaTools.dispose();
    }

    @Override
    public void onAttachedToActivity(ActivityPluginBinding activity) {
        binding = activity;
        activity.addOnNewIntentListener(this);
        if (!(activity.getActivity() instanceof FloatingChatActivity)) onNewIntent(activity.getActivity().getIntent());
    }

    @Override
    public void onDetachedFromActivity() {
        binding.removeOnNewIntentListener(this);
        binding = null;
    }

    @Override
    public void onDetachedFromActivityForConfigChanges() {
        onDetachedFromActivity();
    }

    @Override
    public void onReattachedToActivityForConfigChanges(ActivityPluginBinding activity) {
        onAttachedToActivity(activity);
    }

    @Override
    public boolean onNewIntent(Intent intent) {
        if (intent == null) return false;
        String device = intent.getStringExtra(DEVICE);
        String conversation = intent.getStringExtra(CONVERSATION);
        if (!validId(device) || !validId(conversation)) return false;
        intent.removeExtra(DEVICE);
        intent.removeExtra(CONVERSATION);
        pending = new HashMap<>();
        pending.put("device", device);
        pending.put("conversation", conversation);
        channel.invokeMethod("openChat", null);
        return true;
    }

    private SharedPreferences preferences() {
        return context.getSharedPreferences("talkie_conversation_bubbles", Context.MODE_PRIVATE);
    }

    private NotificationManager notifications() {
        return context.getSystemService(NotificationManager.class);
    }

    private boolean allowed() {
        if (Build.VERSION.SDK_INT >= 31) {
            return notifications().areBubblesEnabled()
                    && notifications().getBubblePreference() != NotificationManager.BUBBLE_PREFERENCE_NONE;
        }
        return Build.VERSION.SDK_INT >= 30 && notifications().areBubblesAllowed();
    }

    @Override
    public void onMethodCall(MethodCall call, MethodChannel.Result result) {
        String device = call.argument("device");
        try {
            switch (call.method) {
                case "status" -> {
                    Map<String, Boolean> status = new HashMap<>();
                    status.put("supported", Build.VERSION.SDK_INT >= 30);
                    status.put("enabled", validId(device) && device.equals(preferences().getString(DEVICE, null)));
                    status.put("notifications", notifications().areNotificationsEnabled());
                    status.put("allowed", allowed());
                    result.success(status);
                }
                case "enable" -> {
                    if (Build.VERSION.SDK_INT >= 30 && validId(device)) {
                        preferences().edit().putString(DEVICE, device).apply();
                    }
                    result.success(null);
                }
                case "disable" -> {
                    if (validId(device) && device.equals(preferences().getString(DEVICE, null))) disable(device);
                    result.success(null);
                }
                case "settings" -> {
                    if (binding != null && Build.VERSION.SDK_INT >= 30) {
                        Intent settings = new Intent(Settings.ACTION_APP_NOTIFICATION_BUBBLE_SETTINGS)
                                .putExtra(Settings.EXTRA_APP_PACKAGE, context.getPackageName());
                        try {
                            binding.getActivity().startActivity(settings);
                        } catch (ActivityNotFoundException noBubbleSettings) {
                            binding.getActivity().startActivity(settings.setAction(Settings.ACTION_APP_NOTIFICATION_SETTINGS));
                        }
                    }
                    result.success(null);
                }
                case "decorate" -> result.success(decorate(call, device));
                case "updateBubble" -> result.success(updateBubble(call, device));
                case "quietBubble" -> result.success(quietBubble(call.argument("conversation")));
                case "openApp" -> {
                    String conversation = call.argument("conversation");
                    if (binding != null && validId(device) && validId(conversation)) {
                        Activity activity = binding.getActivity();
                        activity.startActivity(fullChat(device, conversation).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK));
                        if (activity instanceof FloatingChatActivity) activity.finish();
                    }
                    result.success(null);
                }
                case "callScreen" -> {
                    // Full-screen incoming calls: Android 14+ asks for the full-screen permission, and showing the
                    // call over other apps (while the phone is in use) needs "Display over other apps".
                    Map<String, Boolean> status = new HashMap<>();
                    status.put("fullScreen", Build.VERSION.SDK_INT < 34 || notifications().canUseFullScreenIntent());
                    result.success(status);
                }
                case "callScreenSettings" -> {
                    Intent settings = Build.VERSION.SDK_INT >= 34
                            ? new Intent(Settings.ACTION_MANAGE_APP_USE_FULL_SCREEN_INTENT, Uri.parse("package:" + context.getPackageName()))
                            : new Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS).putExtra(Settings.EXTRA_APP_PACKAGE, context.getPackageName());
                    settings.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK);
                    try {
                        context.startActivity(settings);
                    } catch (ActivityNotFoundException missing) {
                        context.startActivity(new Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.parse("package:" + context.getPackageName()))
                                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK));
                    }
                    result.success(null);
                }
                case "notificationSettings" -> {
                    Intent settings = Build.VERSION.SDK_INT >= 26
                            ? new Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS).putExtra(Settings.EXTRA_APP_PACKAGE, context.getPackageName())
                            : new Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.parse("package:" + context.getPackageName()));
                    context.startActivity(settings.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK));
                    result.success(null);
                }
                case "loadAvatar" -> {
                    // Fetch the caller's photo once, off the main thread, for the call notifications.
                    String url = call.argument("url");
                    String origin = call.argument("origin");
                    new Thread(() -> Avatars.download(url, origin, 128)).start();
                    result.success(null);
                }
                case "endCall" -> {
                    String id = call.argument("id");
                    if (id != null && id.startsWith("incoming:")) {
                        String callId = id.substring("incoming:".length());
                        notifications().cancel(callId, callNoticeId(callId));
                    }
                    Intent service = new Intent().setClassName(context, context.getPackageName() + ".OngoingCallService")
                            .setAction("cancel").putExtra("id", id);
                    try { context.startService(service); } catch (RuntimeException ignored) { }
                    result.success(null);
                }
                case "pushDevice" -> {
                    var saved = context.getSharedPreferences("talkie_push", Context.MODE_PRIVATE).edit();
                    if (validId(device)) saved.putString("device", device); else saved.remove("device");
                    result.success(saved.commit());
                }
                case "takeOpen" -> {
                    result.success(pending);
                    pending = null;
                }
                default -> result.notImplemented();
            }
        } catch (RuntimeException error) {
            Log.w("TalkieBubbles", "Android bubble operation failed: " + call.method + " (" + error.getClass().getSimpleName() + ")");
            result.error("bubble_unavailable", error.getMessage(), null);
        }
    }

    private Intent fullChat(String device, String conversation) {
        return context.getPackageManager().getLaunchIntentForPackage(context.getPackageName())
                .setAction(Intent.ACTION_VIEW)
                .putExtra(DEVICE, device)
                .putExtra(CONVERSATION, conversation)
                .addFlags(Intent.FLAG_ACTIVITY_CLEAR_TOP | Intent.FLAG_ACTIVITY_SINGLE_TOP);
    }

    private void disable(String device) {
        preferences().edit().remove(DEVICE).apply();
        if (Build.VERSION.SDK_INT < 30) return;
        String prefix = PREFIX + device + ":";
        for (StatusBarNotification item : notifications().getActiveNotifications()) {
            String shortcut = item.getNotification().getShortcutId();
            if (shortcut != null && shortcut.startsWith(prefix)) notifications().cancel(item.getTag(), item.getId());
        }
        ShortcutManager manager = context.getSystemService(ShortcutManager.class);
        List<String> ids = new ArrayList<>();
        for (ShortcutInfo shortcut : manager.getShortcuts(ShortcutManager.FLAG_MATCH_DYNAMIC | ShortcutManager.FLAG_MATCH_CACHED)) {
            if (shortcut.getId().startsWith(prefix)) ids.add(shortcut.getId());
        }
        if (!ids.isEmpty()) {
            manager.removeDynamicShortcuts(ids);
            manager.removeLongLivedShortcuts(ids);
        }
    }

    /**
     * A new message for a chat whose bubble is already on screen: add it to that same notification, so the bubble
     * stays where the person left it (posting a fresh notification first would take the bubble away, as Messenger's
     * chat heads never do). False when there is no such bubble; the caller then posts as usual.
     */
    /** A read chat that lives in a bubble: keep the bubble, take its card out of the shade. */
    private boolean quietBubble(String conversation) {
        if (Build.VERSION.SDK_INT < 30 || !validId(conversation)) return false;
        for (StatusBarNotification item : notifications().getActiveNotifications()) {
            if (!conversation.equals(item.getTag())) continue;
            Notification current = item.getNotification();
            Notification.BubbleMetadata bubble = current.getBubbleMetadata();
            if (bubble == null) continue;
            Notification.Builder builder = Notification.Builder.recoverBuilder(context, current).setOnlyAlertOnce(true);
            builder.setBubbleMetadata(new Notification.BubbleMetadata.Builder(bubble.getIntent(), bubble.getIcon())
                    .setDesiredHeight(640).setAutoExpandBubble(false).setSuppressNotification(true).build());
            notifications().notify(item.getTag(), item.getId(), builder.build());
            return true;
        }
        return false;
    }

    private boolean updateBubble(MethodCall call, String device) {
        if (Build.VERSION.SDK_INT < 30 || !validId(device) || !device.equals(preferences().getString(DEVICE, null))) return false;
        String conversation = call.argument("conversation");
        Integer id = call.argument("notificationId");
        String sender = call.argument("sender");
        String text = call.argument("text");
        if (!validId(conversation) || id == null || text == null) return false;
        for (StatusBarNotification item : notifications().getActiveNotifications()) {
            if (item.getId() != id || !conversation.equals(item.getTag())) continue;
            Notification current = item.getNotification();
            if (current.getBubbleMetadata() == null) return false;
            Notification.Builder builder = Notification.Builder.recoverBuilder(context, current)
                    .setContentText(text).setOnlyAlertOnce(false).setWhen(System.currentTimeMillis()).setShowWhen(true);
            Notification.Style style = builder.getStyle();
            if (style instanceof Notification.MessagingStyle messaging) {
                Person from = new Person.Builder().setName(sender == null || sender.isEmpty() ? String.valueOf(current.extras.getCharSequence(Notification.EXTRA_TITLE)) : sender).build();
                messaging.addMessage(text, System.currentTimeMillis(), from);
            }
            // Keep the bubble as it is: do not pop it open, do not hide its notification.
            Notification.BubbleMetadata bubble = current.getBubbleMetadata();
            builder.setBubbleMetadata(new Notification.BubbleMetadata.Builder(bubble.getIntent(), bubble.getIcon())
                    .setDesiredHeight(640).setAutoExpandBubble(false).setSuppressNotification(false).build());
            notifications().notify(item.getTag(), item.getId(), builder.build());
            return true;
        }
        return false;
    }

    private boolean decorate(MethodCall call, String device) {
        if (Build.VERSION.SDK_INT < 30 || !validId(device) || !device.equals(preferences().getString(DEVICE, null))) return false;
        String conversation = call.argument("conversation");
        String title = call.argument("title");
        Integer id = call.argument("notificationId");
        if (!validId(conversation) || title == null || title.trim().isEmpty() || id == null) return false;
        for (StatusBarNotification item : notifications().getActiveNotifications()) {
            if (item.getId() != id || !conversation.equals(item.getTag())) continue;
            String shortcut = PREFIX + device + ":" + conversation;
            byte[] photo = call.argument("avatar");
            Bitmap bitmap = photo == null ? null : BitmapFactory.decodeByteArray(photo, 0, photo.length);
            Icon icon = bitmap == null ? conversationIcon(title) : Icon.createWithAdaptiveBitmap(bitmap);
            Person person = new Person.Builder().setName(title).setKey(shortcut).setIcon(icon).build();
            ShortcutManager manager = context.getSystemService(ShortcutManager.class);
            manager.pushDynamicShortcut(new ShortcutInfo.Builder(context, shortcut)
                    .setShortLabel(title).setLongLived(true).setIcon(icon).setPerson(person)
                    .setIntent(fullChat(device, conversation)).build());
            Intent target = new Intent(context, FloatingChatActivity.class)
                    .setAction(Intent.ACTION_VIEW)
                    .setData(Uri.parse("talkie://bubble/" + device + "/" + conversation))
                    .putExtra(DEVICE, device)
                    .putExtra(CONVERSATION, conversation);
            // System UI adds launch options when it opens a bubble. Keep the intent scoped to
            // the non-exported activity and the conversation-specific URI.
            int launchFlags = PendingIntent.FLAG_UPDATE_CURRENT;
            if (Build.VERSION.SDK_INT >= 31) launchFlags |= PendingIntent.FLAG_MUTABLE;
            PendingIntent launch = PendingIntent.getActivity(context, 0, target, launchFlags);
            boolean expand = Boolean.TRUE.equals(call.argument("expand"));
            Notification.BubbleMetadata bubble = new Notification.BubbleMetadata.Builder(launch, icon)
                    .setDesiredHeight(640).setAutoExpandBubble(expand).setSuppressNotification(expand).build();
            Notification enriched = Notification.Builder.recoverBuilder(context, item.getNotification())
                    .setShortcutId(shortcut).setAutoCancel(false).setOnlyAlertOnce(true).setBubbleMetadata(bubble).build();
            notifications().notify(conversation, id, enriched);
            return true;
        }
        return false;
    }

    private Icon conversationIcon(String title) {
        // The same placeholder as the app's avatars.
        return Icon.createWithAdaptiveBitmap(Avatars.adaptive(title));
    }

    public static int callNoticeId(String callId) {
        int hash = 19;
        for (int i = 0; i < callId.length(); i++) hash = (31 * hash + callId.charAt(i)) & 0x7fffffff;
        return hash;
    }

    /**
     * When Android does not let the call service start (battery limits on some phones), the call still shows the
     * proper way: full screen, the phone's ringtone, and Decline / Answer on the notification. Never a plain banner.
     */
    public static boolean postCallNotice(Context context, Map<String, Object> args) {
        String id = (String) args.get("id");
        String payload = (String) args.get("payload");
        Intent launch = context.getPackageManager().getLaunchIntentForPackage(context.getPackageName());
        if (id == null || !id.startsWith("incoming:") || payload == null || launch == null) return false;
        String callId = id.substring("incoming:".length());
        String title = String.valueOf(args.getOrDefault("title", "Talkie"));
        String status = String.valueOf(args.getOrDefault("status", ""));
        boolean video = Boolean.TRUE.equals(args.get("video"));
        Object until = args.get("ringUntil");
        long left = until instanceof Number number ? number.longValue() - System.currentTimeMillis() : 45_000L;
        if (left <= 0) return false;
        NotificationManager manager = context.getSystemService(NotificationManager.class);
        String channelId = "incoming_call_ring";
        if (Build.VERSION.SDK_INT >= 26) {
            android.app.NotificationChannel channel = new android.app.NotificationChannel(channelId, String.valueOf(args.getOrDefault("channel", "Calls")), NotificationManager.IMPORTANCE_HIGH);
            channel.setSound(android.media.RingtoneManager.getDefaultUri(android.media.RingtoneManager.TYPE_RINGTONE),
                    new android.media.AudioAttributes.Builder().setUsage(android.media.AudioAttributes.USAGE_NOTIFICATION_RINGTONE).build());
            channel.enableVibration(true);
            channel.setVibrationPattern(new long[] {0, 800, 1000});
            channel.setLockscreenVisibility(Notification.VISIBILITY_PUBLIC);
            manager.createNotificationChannel(channel);
        }
        int immutable = PendingIntent.FLAG_IMMUTABLE | PendingIntent.FLAG_UPDATE_CURRENT;
        Intent open = new Intent(launch).setAction("talkie.INCOMING_CALL").putExtra("payload", payload)
                .setData(Uri.parse("talkie://incoming/" + callId + "/open"))
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK | Intent.FLAG_ACTIVITY_SINGLE_TOP | Intent.FLAG_ACTIVITY_REORDER_TO_FRONT);
        Intent answer = new Intent(open).setData(Uri.parse("talkie://incoming/" + callId + "/answer")).putExtra("callAction", "answer");
        Intent decline = new Intent().setClassName(context, context.getPackageName() + ".OngoingCallService").setAction("decline")
                .setData(Uri.parse("talkie://incoming/" + callId + "/decline")).putExtra("id", id);
        PendingIntent openIntent = PendingIntent.getActivity(context, 801, open, immutable);
        PendingIntent answerIntent = PendingIntent.getActivity(context, 802, answer, immutable);
        PendingIntent declineIntent = PendingIntent.getService(context, 803, decline, immutable);
        Bitmap face = Avatars.cached((String) args.get("avatarUrl"));
        if (face == null) face = Avatars.placeholder(title, 128);
        Notification.Builder builder = (Build.VERSION.SDK_INT >= 26 ? new Notification.Builder(context, channelId) : new Notification.Builder(context))
                .setSmallIcon(context.getResources().getIdentifier("ic_stat_talkie", "drawable", context.getPackageName()))
                .setContentTitle(title).setContentText(status)
                .setCategory(Notification.CATEGORY_CALL).setVisibility(Notification.VISIBILITY_PUBLIC)
                .setOngoing(true).setAutoCancel(false)
                .setContentIntent(openIntent).setFullScreenIntent(openIntent, true)
                .setTimeoutAfter(Math.min(left, 45_000L));
        if (Build.VERSION.SDK_INT < 26) builder.setPriority(Notification.PRIORITY_MAX);
        if (Build.VERSION.SDK_INT >= 31) {
            Person caller = new Person.Builder().setName(title).setIcon(Icon.createWithBitmap(face)).setImportant(true).build();
            builder.setStyle(Notification.CallStyle.forIncomingCall(caller, declineIntent, answerIntent).setIsVideo(video));
        } else {
            builder.setLargeIcon(face)
                    .addAction(new Notification.Action.Builder(null, String.valueOf(args.getOrDefault("declineLabel", "Decline")), declineIntent).build())
                    .addAction(new Notification.Action.Builder(null, String.valueOf(args.getOrDefault("answerLabel", "Answer")), answerIntent).build());
        }
        Notification notice = builder.build();
        notice.flags |= Notification.FLAG_INSISTENT; // Rings until answered, declined or timed out.
        manager.notify(callId, callNoticeId(callId), notice);
        return true;
    }
}
