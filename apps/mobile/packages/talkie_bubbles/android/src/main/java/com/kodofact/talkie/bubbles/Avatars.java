package com.kodofact.talkie.bubbles;

import android.graphics.Bitmap;
import android.graphics.BitmapFactory;
import android.graphics.BitmapShader;
import android.graphics.Canvas;
import android.graphics.LinearGradient;
import android.graphics.Paint;
import android.graphics.Shader;
import android.graphics.Typeface;
import java.io.ByteArrayOutputStream;
import java.io.InputStream;
import java.net.HttpURLConnection;
import java.net.URL;
import java.util.Locale;
import java.util.Map;
import java.util.concurrent.ConcurrentHashMap;

/**
 * Profile pictures for notifications: the person's photo when they set one, otherwise the same placeholder
 * as everywhere in Talkie (two initials on one of six gradients, chosen from the name).
 */
public final class Avatars {
    private Avatars() {}

    private static final int[][] TONES = {
            {0xFF6366F1, 0xFF8B5CF6},
            {0xFFD946EF, 0xFFEC4899},
            {0xFF0EA5E9, 0xFF6366F1},
            {0xFF10B981, 0xFF14B8A6},
            {0xFFF59E0B, 0xFFF97316},
            {0xFFF43F5E, 0xFFEF4444},
    };
    private static final Map<String, Bitmap> cache = new ConcurrentHashMap<>();

    /** Up to two initials, as the app's Avatar widget writes them. */
    public static String initials(String name) {
        StringBuilder out = new StringBuilder();
        int taken = 0;
        for (String part : name.trim().split("\\s+")) {
            if (part.isEmpty()) continue;
            out.append(new String(Character.toChars(part.codePointAt(0))).toUpperCase(Locale.ROOT));
            if (++taken == 2) break;
        }
        return out.length() == 0 ? "?" : out.toString();
    }

    public static Bitmap placeholder(String name, int size) {
        int sum = 0;
        for (int i = 0; i < name.length(); ) {
            int point = name.codePointAt(i);
            sum += point;
            i += Character.charCount(point);
        }
        int[] tone = TONES[Math.abs(sum) % TONES.length];
        Bitmap bitmap = Bitmap.createBitmap(size, size, Bitmap.Config.ARGB_8888);
        Canvas canvas = new Canvas(bitmap);
        Paint fill = new Paint(Paint.ANTI_ALIAS_FLAG);
        fill.setShader(new LinearGradient(0, 0, size, size, tone[0], tone[1], Shader.TileMode.CLAMP));
        canvas.drawCircle(size / 2f, size / 2f, size / 2f, fill);
        Paint letter = new Paint(Paint.ANTI_ALIAS_FLAG);
        letter.setTypeface(Typeface.create(Typeface.DEFAULT, Typeface.BOLD));
        letter.setColor(0xFFFFFFFF);
        letter.setTextAlign(Paint.Align.CENTER);
        letter.setTextSize(size * 0.38f);
        canvas.drawText(initials(name), size / 2f, size / 2f - (letter.ascent() + letter.descent()) / 2, letter);
        return bitmap;
    }

    /** Full-bleed version for adaptive icons (the launcher or bubble crops it to its own shape). */
    public static Bitmap adaptive(String name) {
        Bitmap round = placeholder(name, 72);
        Bitmap out = Bitmap.createBitmap(108, 108, Bitmap.Config.ARGB_8888);
        Canvas canvas = new Canvas(out);
        int sum = 0;
        for (int i = 0; i < name.length(); ) {
            int point = name.codePointAt(i);
            sum += point;
            i += Character.charCount(point);
        }
        int[] tone = TONES[Math.abs(sum) % TONES.length];
        Paint fill = new Paint(Paint.ANTI_ALIAS_FLAG);
        fill.setShader(new LinearGradient(0, 0, 108, 108, tone[0], tone[1], Shader.TileMode.CLAMP));
        canvas.drawRect(0, 0, 108, 108, fill);
        canvas.drawBitmap(round, 18, 18, null);
        return out;
    }

    /** A round crop of a downloaded photo. */
    public static Bitmap round(Bitmap source, int size) {
        Bitmap scaled = Bitmap.createScaledBitmap(source, size, size, true);
        Bitmap out = Bitmap.createBitmap(size, size, Bitmap.Config.ARGB_8888);
        Paint paint = new Paint(Paint.ANTI_ALIAS_FLAG);
        paint.setShader(new BitmapShader(scaled, Shader.TileMode.CLAMP, Shader.TileMode.CLAMP));
        new Canvas(out).drawCircle(size / 2f, size / 2f, size / 2f, paint);
        return out;
    }

    public static Bitmap cached(String url) {
        return url == null ? null : cache.get(url);
    }

    /**
     * Downloads a profile photo (Talkie's own avatar URLs only, at most 512 KB, short timeouts). Blocking: call it off the
     * main thread. Returns null when there is no photo or it can't be fetched.
     */
    public static Bitmap download(String url, String allowedOrigin, int size) {
        if (url == null || allowedOrigin == null || !url.startsWith(allowedOrigin + "/api/media/avatars/")) return null;
        Bitmap hit = cache.get(url);
        if (hit != null) return hit;
        HttpURLConnection connection = null;
        try {
            connection = (HttpURLConnection) new URL(url).openConnection();
            connection.setConnectTimeout(2500);
            connection.setReadTimeout(2500);
            connection.setInstanceFollowRedirects(false);
            if (connection.getResponseCode() != 200) return null;
            try (InputStream in = connection.getInputStream(); ByteArrayOutputStream bytes = new ByteArrayOutputStream()) {
                byte[] buffer = new byte[8192];
                int read;
                while ((read = in.read(buffer)) != -1) {
                    bytes.write(buffer, 0, read);
                    if (bytes.size() > 512 * 1024) return null;
                }
                Bitmap decoded = BitmapFactory.decodeByteArray(bytes.toByteArray(), 0, bytes.size());
                if (decoded == null) return null;
                Bitmap round = round(decoded, size);
                if (cache.size() > 32) cache.clear();
                cache.put(url, round);
                return round;
            }
        } catch (Exception ignored) {
            return null;
        } finally {
            if (connection != null) connection.disconnect();
        }
    }
}
