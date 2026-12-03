package com.kodofact.talkie.bubbles;

import android.animation.ValueAnimator;
import android.app.Activity;
import io.flutter.embedding.android.FlutterActivity;
import io.flutter.embedding.android.FlutterActivityLaunchConfigs;
import android.app.Application;
import android.content.Context;
import android.content.Intent;
import android.content.SharedPreferences;
import android.graphics.Bitmap;
import android.graphics.BitmapFactory;
import android.graphics.Color;
import android.graphics.PixelFormat;
import android.graphics.Typeface;
import android.graphics.drawable.GradientDrawable;
import android.os.Build;
import android.os.Bundle;
import android.os.Handler;
import android.os.Looper;
import android.provider.Settings;
import android.text.TextUtils;
import android.util.DisplayMetrics;
import android.util.TypedValue;
import android.view.Gravity;
import android.view.HapticFeedbackConstants;
import android.view.MotionEvent;
import android.view.View;
import android.view.ViewConfiguration;
import android.view.WindowManager;
import android.view.animation.OvershootInterpolator;
import android.widget.FrameLayout;
import android.widget.HorizontalScrollView;
import android.widget.ImageView;
import android.widget.LinearLayout;
import android.widget.TextView;
import java.util.ArrayList;
import java.util.List;

/**
 * Messenger-style chat heads: round photos that float over other apps when a message arrives.
 *
 * <p>Drag a head anywhere; let go and it glides to the nearest edge. Drop it on the ✕ at the bottom to
 * close them all. Tap it to open that chat (several chats spread into a row first). A short preview of the
 * new message shows beside the head for a few seconds. Heads hide while Talkie itself is on screen.
 *
 * <p>Drawn with Android's "display over other apps" permission, which the person grants in settings when they
 * turn chat heads on. Nothing here ever reads message content on its own: Talkie hands it the name, photo and
 * the text it already shows in the notification.
 */
final class ChatHeads implements Application.ActivityLifecycleCallbacks {
    static final String PREFS = "talkie_chat_heads";
    static final String ENABLED_DEVICE = "device";
    private static final int MAX_STACK = 4;
    private static ChatHeads instance;

    static synchronized ChatHeads get(Context context) {
        if (instance == null) instance = new ChatHeads(context.getApplicationContext());
        return instance;
    }

    static boolean canDraw(Context context) {
        return Build.VERSION.SDK_INT < 23 || Settings.canDrawOverlays(context);
    }

    static SharedPreferences prefs(Context context) {
        return context.getSharedPreferences(PREFS, Context.MODE_PRIVATE);
    }

    /** Turned on for this signed-in device, and Android still lets Talkie draw over other apps. */
    static boolean active(Context context, String device) {
        return BubblesPlugin.validId(device) && device.equals(prefs(context).getString(ENABLED_DEVICE, null)) && canDraw(context);
    }

    private static final class Head {
        String conversation;
        String device;
        String title;
        Bitmap photo;
        int unread;
    }

    private final Context context;
    private final WindowManager windows;
    private final Handler main = new Handler(Looper.getMainLooper());
    private final List<Head> heads = new ArrayList<>();
    private int visibleActivities;
    private boolean registered;

    private FrameLayout stack;
    private WindowManager.LayoutParams stackParams;
    private View closeTarget;
    private WindowManager.LayoutParams closeParams;
    private View preview;
    private View expanded;
    private final Runnable hidePreview = this::removePreview;

    private ChatHeads(Context context) {
        this.context = context;
        this.windows = (WindowManager) context.getSystemService(Context.WINDOW_SERVICE);
    }

    /** Watches Talkie's own screens so the heads step aside while the app is open. */
    void watchApp() {
        if (registered || !(context instanceof Application application)) return;
        application.registerActivityLifecycleCallbacks(this);
        registered = true;
    }

    // ───────── What Talkie asks for ─────────

    boolean show(String device, String conversation, String title, String text, byte[] avatar, boolean unread) {
        if (!canDraw(context) || (visibleActivities > 0 && panelConversation == null)) return false;
        heads.removeIf(head -> !device.equals(head.device));
        Head head = find(conversation);
        if (head == null) {
            head = new Head();
            head.conversation = conversation;
        } else {
            heads.remove(head);
        }
        heads.add(head);
        if (heads.size() > MAX_STACK) heads.remove(0);
        head.device = device;
        head.title = title == null || title.trim().isEmpty() ? "Talkie" : title.trim();
        if (unread && !conversation.equals(panelConversation)) head.unread++;
        Bitmap decoded = avatar == null ? null : BitmapFactory.decodeByteArray(avatar, 0, avatar.length);
        if (decoded != null) head.photo = Avatars.round(decoded, dp(112));
        else if (head.photo == null) head.photo = Avatars.placeholder(head.title, dp(112));
        if (visibleActivities > 0) return true;
        if (expanded != null) collapse();
        drawStack(true);
        if (stack != null && text != null && !text.trim().isEmpty()) showPreview(head, text.trim());
        return stack != null;
    }

    java.util.List<java.util.Map<String, Object>> list(String device) {
        var result = new java.util.ArrayList<java.util.Map<String, Object>>();
        for (int i = heads.size() - 1; i >= 0; i--) {
            Head head = heads.get(i);
            if (!device.equals(head.device)) continue;
            var entry = new java.util.HashMap<String, Object>();
            entry.put("id", head.conversation);
            entry.put("title", head.title);
            if (head.photo != null) {
                var bytes = new java.io.ByteArrayOutputStream();
                if (head.photo.compress(Bitmap.CompressFormat.PNG, 100, bytes)) entry.put("photo", bytes.toByteArray());
            }
            result.add(entry);
        }
        return result;
    }

    boolean select(String device, String conversation) {
        Head head = find(conversation);
        if (head != null && device.equals(head.device)) {
            head.unread = 0;
            panelConversation = conversation;
            heads.remove(head);
            heads.add(head);
            return true;
        }
        return false;
    }

    void hide(String conversation) {
        main.post(() -> {
            Head head = find(conversation);
            if (head == null) return;
            heads.remove(head);
            if (heads.isEmpty()) removeAll();
            else drawStack(false);
        });
    }

    void clear() {
        heads.clear();
        panelConversation = null;
        removeAll();
    }

    private Head find(String conversation) {
        for (Head head : heads) if (head.conversation.equals(conversation)) return head;
        return null;
    }

    // ───────── The stack of heads ─────────

    private int overlayType() {
        return Build.VERSION.SDK_INT >= 26 ? WindowManager.LayoutParams.TYPE_APPLICATION_OVERLAY : WindowManager.LayoutParams.TYPE_PHONE;
    }

    private int dp(float value) {
        return Math.round(TypedValue.applyDimension(TypedValue.COMPLEX_UNIT_DIP, value, context.getResources().getDisplayMetrics()));
    }

    private DisplayMetrics screen() {
        return context.getResources().getDisplayMetrics();
    }

    private void drawStack(boolean bounce) {
        int size = dp(60);
        int box = size + dp(14);
        if (stack == null) {
            stack = new FrameLayout(context);
            stack.setClipChildren(false);
            stack.setClipToPadding(false);
            stackParams = new WindowManager.LayoutParams(box, box, overlayType(),
                    WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE | WindowManager.LayoutParams.FLAG_LAYOUT_IN_SCREEN,
                    PixelFormat.TRANSLUCENT);
            stackParams.gravity = Gravity.TOP | Gravity.START;
            int saved = prefs(context).getInt("y", -1);
            stackParams.x = prefs(context).getBoolean("left", false) ? edgeLeft() : edgeRight(box);
            stackParams.y = saved >= 0 ? Math.min(saved, screen().heightPixels - box - dp(80)) : screen().heightPixels / 4;
            stack.setOnTouchListener(new Drag());
            try {
                windows.addView(stack, stackParams);
            } catch (RuntimeException denied) {
                stack = null;
                return;
            }
        }
        stack.removeAllViews();
        // Older chats peek out behind the newest one, like Messenger's stack.
        int shown = Math.min(heads.size(), 3);
        for (int i = shown - 1; i >= 0; i--) {
            Head head = heads.get(heads.size() - 1 - i);
            ImageView photo = new ImageView(context);
            photo.setImageBitmap(head.photo);
            photo.setScaleType(ImageView.ScaleType.CENTER_CROP);
            GradientDrawable ring = new GradientDrawable();
            ring.setShape(GradientDrawable.OVAL);
            ring.setColor(Color.WHITE);
            photo.setBackground(ring);
            photo.setPadding(dp(2), dp(2), dp(2), dp(2));
            photo.setElevation(dp(6 - i));
            FrameLayout.LayoutParams lp = new FrameLayout.LayoutParams(size, size);
            lp.leftMargin = dp(7) + (onLeft() ? -i * dp(5) : i * dp(5));
            lp.topMargin = dp(7) + i * dp(3);
            photo.setAlpha(i == 0 ? 1f : 0.92f);
            stack.addView(photo, lp);
        }
        int unread = 0;
        for (Head head : heads) unread += head.unread;
        if (unread > 0) {
            TextView badge = new TextView(context);
            badge.setText(unread > 99 ? "99+" : String.valueOf(unread));
            badge.setTextColor(Color.WHITE);
            badge.setTextSize(TypedValue.COMPLEX_UNIT_SP, 11.5f);
            badge.setTypeface(Typeface.DEFAULT_BOLD);
            badge.setGravity(Gravity.CENTER);
            badge.setMinWidth(dp(22));
            badge.setPadding(dp(6), 0, dp(6), 0);
            GradientDrawable pill = new GradientDrawable();
            pill.setCornerRadius(dp(11));
            pill.setColor(0xFFEF4444);
            pill.setStroke(dp(2), Color.WHITE);
            badge.setBackground(pill);
            badge.setElevation(dp(10));
            FrameLayout.LayoutParams lp = new FrameLayout.LayoutParams(FrameLayout.LayoutParams.WRAP_CONTENT, dp(22));
            lp.gravity = Gravity.TOP | Gravity.END;
            stack.addView(badge, lp);
        }
        stack.setContentDescription(heads.isEmpty() ? "" : heads.get(heads.size() - 1).title);
        if (bounce) {
            stack.setScaleX(0.6f);
            stack.setScaleY(0.6f);
            stack.animate().scaleX(1f).scaleY(1f).setInterpolator(new OvershootInterpolator(2.2f)).setDuration(320).start();
        }
    }

    private boolean onLeft() {
        return stackParams != null && stackParams.x < screen().widthPixels / 2;
    }

    private int edgeLeft() {
        return 0;
    }

    private int edgeRight(int box) {
        return screen().widthPixels - box;
    }

    /** Moves, snaps to the side, and closes when dropped on the ✕. */
    private final class Drag implements View.OnTouchListener {
        private float downX, downY;
        private int startX, startY;
        private boolean dragging, overClose;
        private final int slop = ViewConfiguration.get(context).getScaledTouchSlop();

        @Override
        public boolean onTouch(View view, MotionEvent event) {
            switch (event.getActionMasked()) {
                case MotionEvent.ACTION_DOWN -> {
                    downX = event.getRawX();
                    downY = event.getRawY();
                    startX = stackParams.x;
                    startY = stackParams.y;
                    dragging = false;
                    overClose = false;
                    view.animate().scaleX(0.92f).scaleY(0.92f).setDuration(90).start();
                    return true;
                }
                case MotionEvent.ACTION_MOVE -> {
                    float dx = event.getRawX() - downX, dy = event.getRawY() - downY;
                    if (!dragging && Math.hypot(dx, dy) > slop) {
                        dragging = true;
                        removePreview();
                        showCloseTarget();
                    }
                    if (!dragging) return true;
                    int[] target = closeCenter();
                    double distance = Math.hypot(event.getRawX() - target[0], event.getRawY() - target[1]);
                    boolean near = distance < dp(96);
                    if (near != overClose) {
                        overClose = near;
                        view.performHapticFeedback(HapticFeedbackConstants.VIRTUAL_KEY);
                        if (closeTarget != null) closeTarget.animate().scaleX(near ? 1.25f : 1f).scaleY(near ? 1.25f : 1f).setDuration(120).start();
                    }
                    if (near) {
                        // Pulled onto the ✕ like a magnet.
                        stackParams.x = target[0] - stackParams.width / 2;
                        stackParams.y = target[1] - stackParams.height / 2 - statusBar();
                    } else {
                        stackParams.x = startX + Math.round(dx);
                        stackParams.y = Math.max(0, startY + Math.round(dy));
                    }
                    update();
                    return true;
                }
                case MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL -> {
                    view.animate().scaleX(1f).scaleY(1f).setDuration(120).start();
                    removeCloseTarget();
                    if (overClose) {
                        heads.clear();
                        removeAll();
                    } else if (dragging) {
                        snap();
                    } else if (event.getActionMasked() == MotionEvent.ACTION_UP) {
                        tap();
                    }
                    return true;
                }
                default -> {
                    return false;
                }
            }
        }
    }

    private int statusBar() {
        int id = context.getResources().getIdentifier("status_bar_height", "dimen", "android");
        return id > 0 ? context.getResources().getDimensionPixelSize(id) : dp(24);
    }

    private void update() {
        if (stack == null) return;
        try {
            windows.updateViewLayout(stack, stackParams);
        } catch (RuntimeException ignored) {
        }
    }

    private void snap() {
        int box = stackParams.width;
        boolean left = stackParams.x + box / 2 < screen().widthPixels / 2;
        int fromX = stackParams.x;
        int toX = left ? edgeLeft() : edgeRight(box);
        int maxY = screen().heightPixels - box - dp(48);
        stackParams.y = Math.min(Math.max(stackParams.y, dp(24)), maxY);
        prefs(context).edit().putBoolean("left", left).putInt("y", stackParams.y).apply();
        ValueAnimator glide = ValueAnimator.ofInt(fromX, toX);
        glide.setDuration(260);
        glide.setInterpolator(new OvershootInterpolator(1.1f));
        glide.addUpdateListener(a -> {
            stackParams.x = (int) a.getAnimatedValue();
            update();
        });
        glide.start();
        main.postDelayed(() -> {
            if (stack != null) drawStack(false);
        }, 280);
    }

    private void tap() {
        if (heads.isEmpty()) return;
        if (heads.size() == 1) open(heads.get(0));
        else expand();
    }

    private void open(Head head) {
        head.unread = 0;
        removePreview();
        drawStack(false);
        collapse();
        launch(head);
    }

    private String panelConversation;

    private void launch(Head head) {
        Intent launch = new FlutterActivity.NewEngineIntentBuilder(FloatingChatActivity.class)
                .backgroundMode(FlutterActivityLaunchConfigs.BackgroundMode.transparent)
                .build(context)
                .putExtra(BubblesPlugin.DEVICE, head.device)
                .putExtra(BubblesPlugin.CONVERSATION, head.conversation)
                .putExtra(FloatingChatActivity.CHAT_HEAD, true)
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK | Intent.FLAG_ACTIVITY_MULTIPLE_TASK | Intent.FLAG_ACTIVITY_EXCLUDE_FROM_RECENTS);
        try {
            context.startActivity(launch);
        } catch (RuntimeException ignored) {
        }
    }

    // ───────── Several chats: spread them out ─────────

    private void expand() {
        removePreview();
        if (expanded != null) return;
        FrameLayout shade = new FrameLayout(context);
        shade.setBackgroundColor(0xB3000000);
        shade.setOnClickListener(v -> collapse());
        HorizontalScrollView scroll = new HorizontalScrollView(context);
        scroll.setHorizontalScrollBarEnabled(false);
        LinearLayout row = new LinearLayout(context);
        row.setOrientation(LinearLayout.HORIZONTAL);
        row.setPadding(dp(12), 0, dp(12), 0);
        for (int i = heads.size() - 1; i >= 0; i--) {
            Head head = heads.get(i);
            LinearLayout item = new LinearLayout(context);
            item.setOrientation(LinearLayout.VERTICAL);
            item.setGravity(Gravity.CENTER_HORIZONTAL);
            item.setPadding(dp(8), 0, dp(8), 0);
            FrameLayout frame = new FrameLayout(context);
            ImageView photo = new ImageView(context);
            photo.setImageBitmap(head.photo);
            GradientDrawable ring = new GradientDrawable();
            ring.setShape(GradientDrawable.OVAL);
            ring.setColor(Color.WHITE);
            photo.setBackground(ring);
            photo.setPadding(dp(2), dp(2), dp(2), dp(2));
            photo.setElevation(dp(6));
            frame.addView(photo, new FrameLayout.LayoutParams(dp(62), dp(62)));
            if (head.unread > 0) {
                TextView badge = new TextView(context);
                badge.setText(head.unread > 99 ? "99+" : String.valueOf(head.unread));
                badge.setTextColor(Color.WHITE);
                badge.setTextSize(TypedValue.COMPLEX_UNIT_SP, 11);
                badge.setTypeface(Typeface.DEFAULT_BOLD);
                badge.setGravity(Gravity.CENTER);
                badge.setMinWidth(dp(20));
                GradientDrawable pill = new GradientDrawable();
                pill.setCornerRadius(dp(10));
                pill.setColor(0xFFEF4444);
                pill.setStroke(dp(2), Color.WHITE);
                badge.setBackground(pill);
                badge.setElevation(dp(8));
                FrameLayout.LayoutParams lp = new FrameLayout.LayoutParams(FrameLayout.LayoutParams.WRAP_CONTENT, dp(20));
                lp.gravity = Gravity.TOP | Gravity.END;
                frame.addView(badge, lp);
            }
            item.addView(frame, new LinearLayout.LayoutParams(dp(66), dp(66)));
            TextView name = new TextView(context);
            name.setText(head.title);
            name.setTextColor(Color.WHITE);
            name.setTextSize(TypedValue.COMPLEX_UNIT_SP, 12.5f);
            name.setTypeface(Typeface.DEFAULT_BOLD);
            name.setMaxWidth(dp(78));
            name.setSingleLine(true);
            name.setEllipsize(TextUtils.TruncateAt.END);
            name.setPadding(0, dp(6), 0, 0);
            item.addView(name);
            item.setOnClickListener(v -> open(head));
            row.addView(item);
            item.setAlpha(0f);
            item.setTranslationY(-dp(16));
            item.animate().alpha(1f).translationY(0).setStartDelay(30L * (heads.size() - 1 - i)).setDuration(200).start();
        }
        scroll.addView(row);
        FrameLayout.LayoutParams top = new FrameLayout.LayoutParams(FrameLayout.LayoutParams.MATCH_PARENT, FrameLayout.LayoutParams.WRAP_CONTENT);
        top.topMargin = statusBar() + dp(18);
        shade.addView(scroll, top);
        TextView close = new TextView(context);
        close.setText("✕");
        close.setTextColor(Color.WHITE);
        close.setTextSize(TypedValue.COMPLEX_UNIT_SP, 20);
        close.setGravity(Gravity.CENTER);
        GradientDrawable circle = new GradientDrawable();
        circle.setShape(GradientDrawable.OVAL);
        circle.setColor(0x33FFFFFF);
        circle.setStroke(dp(2), 0x80FFFFFF);
        close.setBackground(circle);
        close.setContentDescription("Close all");
        close.setOnClickListener(v -> {
            heads.clear();
            removeAll();
        });
        FrameLayout.LayoutParams bottom = new FrameLayout.LayoutParams(dp(60), dp(60));
        bottom.gravity = Gravity.BOTTOM | Gravity.CENTER_HORIZONTAL;
        bottom.bottomMargin = dp(56);
        shade.addView(close, bottom);
        WindowManager.LayoutParams params = new WindowManager.LayoutParams(WindowManager.LayoutParams.MATCH_PARENT, WindowManager.LayoutParams.MATCH_PARENT,
                overlayType(), WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE | WindowManager.LayoutParams.FLAG_LAYOUT_IN_SCREEN, PixelFormat.TRANSLUCENT);
        try {
            windows.addView(shade, params);
            expanded = shade;
            shade.setAlpha(0f);
            shade.animate().alpha(1f).setDuration(160).start();
            if (stack != null) stack.setVisibility(View.INVISIBLE);
        } catch (RuntimeException ignored) {
        }
    }

    private void collapse() {
        if (expanded == null) return;
        View gone = expanded;
        expanded = null;
        safeRemove(gone);
        if (stack != null) stack.setVisibility(View.VISIBLE);
    }

    // ───────── The new message beside the head ─────────

    private void showPreview(Head head, String text) {
        removePreview();
        if (stack == null) return;
        LinearLayout card = new LinearLayout(context);
        card.setOrientation(LinearLayout.VERTICAL);
        card.setPadding(dp(14), dp(10), dp(14), dp(11));
        GradientDrawable shape = new GradientDrawable();
        shape.setColor(Color.WHITE);
        shape.setCornerRadius(dp(18));
        card.setBackground(shape);
        card.setElevation(dp(8));
        TextView title = new TextView(context);
        title.setText(head.title);
        title.setTextColor(0xFF0F172A);
        title.setTypeface(Typeface.DEFAULT_BOLD);
        title.setTextSize(TypedValue.COMPLEX_UNIT_SP, 13.5f);
        title.setSingleLine(true);
        title.setEllipsize(TextUtils.TruncateAt.END);
        TextView body = new TextView(context);
        body.setText(text);
        body.setTextColor(0xFF334155);
        body.setTextSize(TypedValue.COMPLEX_UNIT_SP, 13.5f);
        body.setMaxLines(2);
        body.setEllipsize(TextUtils.TruncateAt.END);
        card.addView(title);
        card.addView(body);
        card.setOnClickListener(v -> open(head));
        int width = Math.min(dp(250), screen().widthPixels - stackParams.width - dp(24));
        WindowManager.LayoutParams params = new WindowManager.LayoutParams(width, WindowManager.LayoutParams.WRAP_CONTENT, overlayType(),
                WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE | WindowManager.LayoutParams.FLAG_LAYOUT_IN_SCREEN, PixelFormat.TRANSLUCENT);
        params.gravity = Gravity.TOP | Gravity.START;
        boolean left = onLeft();
        params.x = left ? stackParams.x + stackParams.width + dp(4) : stackParams.x - width - dp(4);
        params.y = stackParams.y + dp(8);
        try {
            windows.addView(card, params);
            preview = card;
            card.setAlpha(0f);
            card.setTranslationX(left ? -dp(12) : dp(12));
            card.animate().alpha(1f).translationX(0).setDuration(180).start();
            main.removeCallbacks(hidePreview);
            main.postDelayed(hidePreview, 4000);
        } catch (RuntimeException ignored) {
        }
    }

    private void removePreview() {
        main.removeCallbacks(hidePreview);
        if (preview == null) return;
        View gone = preview;
        preview = null;
        gone.animate().alpha(0f).setDuration(150).withEndAction(() -> safeRemove(gone)).start();
    }

    // ───────── The ✕ to close them all ─────────

    private int[] closeCenter() {
        return new int[] {screen().widthPixels / 2, screen().heightPixels - dp(110)};
    }

    private void showCloseTarget() {
        if (closeTarget != null) return;
        TextView close = new TextView(context);
        close.setText("✕");
        close.setTextColor(Color.WHITE);
        close.setTextSize(TypedValue.COMPLEX_UNIT_SP, 22);
        close.setGravity(Gravity.CENTER);
        GradientDrawable circle = new GradientDrawable();
        circle.setShape(GradientDrawable.OVAL);
        circle.setColor(0xCC111827);
        circle.setStroke(dp(2), 0x66FFFFFF);
        close.setBackground(circle);
        int size = dp(64);
        closeParams = new WindowManager.LayoutParams(size, size, overlayType(),
                WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE | WindowManager.LayoutParams.FLAG_NOT_TOUCHABLE | WindowManager.LayoutParams.FLAG_LAYOUT_IN_SCREEN,
                PixelFormat.TRANSLUCENT);
        closeParams.gravity = Gravity.TOP | Gravity.START;
        int[] center = closeCenter();
        closeParams.x = center[0] - size / 2;
        closeParams.y = center[1] - size / 2 - statusBar();
        try {
            windows.addView(close, closeParams);
            closeTarget = close;
            close.setAlpha(0f);
            close.setTranslationY(dp(30));
            close.animate().alpha(1f).translationY(0).setDuration(160).start();
        } catch (RuntimeException ignored) {
        }
    }

    private void removeCloseTarget() {
        if (closeTarget == null) return;
        View gone = closeTarget;
        closeTarget = null;
        gone.animate().alpha(0f).setDuration(120).withEndAction(() -> safeRemove(gone)).start();
    }

    private void removeAll() {
        removePreview();
        removeCloseTarget();
        collapse();
        if (stack != null) {
            View gone = stack;
            stack = null;
            gone.animate().scaleX(0.4f).scaleY(0.4f).alpha(0f).setDuration(160).withEndAction(() -> safeRemove(gone)).start();
        }
    }

    private void safeRemove(View view) {
        try {
            windows.removeView(view);
        } catch (RuntimeException ignored) {
        }
    }

    // ───────── Step aside while Talkie is open ─────────

    private void setHidden(boolean hidden) {
        if (hidden) {
            removePreview();
            collapse();
        }
        if (stack != null) stack.setVisibility(hidden ? View.GONE : View.VISIBLE);
    }

    @Override
    public void onActivityResumed(Activity activity) {
        if (activity instanceof FloatingChatActivity panel && panel.isChatHead()) {
            panelConversation = panel.getIntent().getStringExtra(BubblesPlugin.CONVERSATION);
        }
        visibleActivities++;
        setHidden(true);
    }

    @Override
    public void onActivityPaused(Activity activity) {
        if (activity instanceof FloatingChatActivity panel && panel.isChatHead()) panelConversation = null;
        visibleActivities = Math.max(0, visibleActivities - 1);
        main.postDelayed(() -> {
            if (visibleActivities == 0 && !heads.isEmpty() && canDraw(context)) {
                drawStack(false);
                setHidden(false);
            }
        }, 500);
    }

    @Override
    public void onActivityCreated(Activity activity, Bundle state) {}

    @Override
    public void onActivityStarted(Activity activity) {}

    @Override
    public void onActivityStopped(Activity activity) {}

    @Override
    public void onActivitySaveInstanceState(Activity activity, Bundle state) {}

    @Override
    public void onActivityDestroyed(Activity activity) {}
}
