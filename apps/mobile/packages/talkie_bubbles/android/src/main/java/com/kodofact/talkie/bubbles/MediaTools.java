package com.kodofact.talkie.bubbles;

import android.Manifest;
import android.content.Context;
import android.content.pm.PackageManager;
import android.graphics.Bitmap;
import android.media.AudioManager;
import android.media.MediaMetadataRetriever;
import android.os.Build;
import android.os.Handler;
import android.os.Looper;
import io.flutter.plugin.common.BinaryMessenger;
import io.flutter.plugin.common.MethodCall;
import io.flutter.plugin.common.MethodChannel;
import java.io.ByteArrayOutputStream;
import java.util.HashMap;
import java.util.Map;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;

/** Native chat media operations available in both the main and floating chat. */
final class MediaTools implements MethodChannel.MethodCallHandler {
    private final Context context;
    private final MethodChannel channel;
    private final ExecutorService worker = Executors.newSingleThreadExecutor();
    private final ExecutorService exportWorker = Executors.newSingleThreadExecutor();
    private final Handler main = new Handler(Looper.getMainLooper());

    MediaTools(Context context, BinaryMessenger messenger) {
        this.context = context;
        channel = new MethodChannel(messenger, "talkie/media");
        channel.setMethodCallHandler(this);
    }

    void dispose() {
        channel.setMethodCallHandler(null);
        worker.shutdown();
        exportWorker.shutdown();
    }

    @Override
    public void onMethodCall(MethodCall call, MethodChannel.Result result) {
        if ("mediaMuted".equals(call.method)) {
            AudioManager audio = context.getSystemService(AudioManager.class);
            result.success(audio != null && (audio.getStreamVolume(AudioManager.STREAM_MUSIC) == 0
                    || audio.isStreamMute(AudioManager.STREAM_MUSIC)));
            return;
        }
        if ("saveAttachment".equals(call.method)) {
            if (Build.VERSION.SDK_INT < 29 && context.checkSelfPermission(
                    Manifest.permission.WRITE_EXTERNAL_STORAGE) != PackageManager.PERMISSION_GRANTED) {
                result.error("storage_permission", "Storage permission is required.", null);
                return;
            }
            String path = call.argument("path");
            String name = call.argument("name");
            String mime = call.argument("mime");
            String type = call.argument("destination");
            exportWorker.execute(() -> {
                try {
                    AttachmentExport.save(context, path, name, mime, type);
                    main.post(() -> result.success(null));
                } catch (Exception error) {
                    main.post(() -> result.error("attachment_save", "Could not save the attachment.", null));
                }
            });
            return;
        }
        if (!"videoFrame".equals(call.method)) {
            result.notImplemented();
            return;
        }
        String path = call.argument("path");
        Integer sizeArg = call.argument("size");
        Integer qualityArg = call.argument("quality");
        int size = sizeArg == null ? 640 : Math.max(32, Math.min(sizeArg, 1280));
        int quality = qualityArg == null ? 80 : Math.max(30, Math.min(qualityArg, 95));
        worker.execute(() -> {
            Map<String, Object> out = null;
            MediaMetadataRetriever retriever = new MediaMetadataRetriever();
            try {
                retriever.setDataSource(path);
                Bitmap frame = retriever.getFrameAtTime(0, MediaMetadataRetriever.OPTION_CLOSEST_SYNC);
                if (frame != null) {
                    int w = frame.getWidth(), h = frame.getHeight();
                    float scale = Math.min(1f, (float) size / Math.max(w, h));
                    Bitmap small = scale < 1f
                            ? Bitmap.createScaledBitmap(frame, Math.max(1, Math.round(w * scale)), Math.max(1, Math.round(h * scale)), true)
                            : frame;
                    ByteArrayOutputStream bytes = new ByteArrayOutputStream();
                    small.compress(Bitmap.CompressFormat.JPEG, quality, bytes);
                    out = new HashMap<>();
                    out.put("bytes", bytes.toByteArray());
                    out.put("width", w);
                    out.put("height", h);
                    if (small != frame) small.recycle();
                    frame.recycle();
                }
            } catch (RuntimeException ignored) {
                out = null;
            } finally {
                try {
                    if (Build.VERSION.SDK_INT >= 29) retriever.close(); else retriever.release();
                } catch (Exception ignored) {
                }
            }
            final Map<String, Object> answer = out;
            main.post(() -> result.success(answer));
        });
    }
}
