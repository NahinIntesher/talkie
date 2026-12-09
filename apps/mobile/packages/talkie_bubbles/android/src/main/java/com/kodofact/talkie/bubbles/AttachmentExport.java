package com.kodofact.talkie.bubbles;

import android.content.ContentResolver;
import android.content.ContentValues;
import android.content.Context;
import android.media.MediaScannerConnection;
import android.net.Uri;
import android.os.Build;
import android.os.Environment;
import android.provider.MediaStore;
import java.io.File;
import java.io.FileInputStream;
import java.io.FileOutputStream;
import java.io.IOException;
import java.io.OutputStream;

final class AttachmentExport {
    private AttachmentExport() {}

    static void save(Context context, String path, String name, String mime, String type) throws IOException {
        File cache = new File(context.getCacheDir(), "media-v2").getCanonicalFile();
        File source = new File(path).getCanonicalFile();
        if (!cache.equals(source.getParentFile().getParentFile()) || !source.isFile() || source.length() == 0) {
            throw new IOException("Attachment is not in the media cache.");
        }
        String directory;
        switch (type) {
            case "image": directory = Environment.DIRECTORY_PICTURES; break;
            case "video": directory = Environment.DIRECTORY_MOVIES; break;
            case "downloads": directory = Environment.DIRECTORY_DOWNLOADS; break;
            default: throw new IOException("Invalid destination.");
        }
        String displayName = name.replaceAll("[\\\\/:*?\"<>|\\p{Cntrl}]", "_").trim();
        if (displayName.isEmpty() || displayName.startsWith(".")) displayName = "Talkie-" + displayName;
        if (Build.VERSION.SDK_INT >= 29) {
            saveScoped(context.getContentResolver(), source, displayName, mime, type, directory);
        } else {
            saveLegacy(context, source, displayName, mime, type, directory);
        }
    }

    @android.annotation.TargetApi(29)
    private static void saveScoped(ContentResolver resolver, File source, String name, String mime, String type,
            String directory) throws IOException {
        String volume = MediaStore.VOLUME_EXTERNAL_PRIMARY;
        Uri collection;
        switch (type) {
            case "image": collection = MediaStore.Images.Media.getContentUri(volume); break;
            case "video": collection = MediaStore.Video.Media.getContentUri(volume); break;
            default: collection = MediaStore.Downloads.getContentUri(volume);
        }
        ContentValues values = new ContentValues();
        values.put(MediaStore.MediaColumns.DISPLAY_NAME, name);
        values.put(MediaStore.MediaColumns.MIME_TYPE, mime);
        values.put(MediaStore.MediaColumns.RELATIVE_PATH, directory + "/Talkie/");
        values.put(MediaStore.MediaColumns.IS_PENDING, 1);
        Uri output = resolver.insert(collection, values);
        if (output == null) throw new IOException("Could not create attachment.");
        boolean published = false;
        try {
            try (OutputStream stream = resolver.openOutputStream(output, "w")) {
                copy(source, stream);
            }
            ContentValues ready = new ContentValues();
            ready.put(MediaStore.MediaColumns.IS_PENDING, 0);
            published = resolver.update(output, ready, null, null) > 0;
            if (!published) throw new IOException("Could not publish attachment.");
        } finally {
            if (!published) resolver.delete(output, null, null);
        }
    }

    @SuppressWarnings("deprecation")
    private static void saveLegacy(Context context, File source, String name, String mime, String type,
            String directory) throws IOException {
        File folder = new File(Environment.getExternalStoragePublicDirectory(directory), "Talkie");
        if (!folder.isDirectory() && !folder.mkdirs() && !folder.isDirectory()) {
            throw new IOException("Could not create Talkie folder.");
        }
        int dot = name.lastIndexOf('.');
        String stem = dot > 0 ? name.substring(0, dot) : name;
        String extension = dot > 0 ? name.substring(dot) : "";
        File output = new File(folder, name);
        for (int suffix = 1; !output.createNewFile(); suffix++) {
            output = new File(folder, stem + " (" + suffix + ")" + extension);
        }
        boolean complete = false;
        try {
            try (OutputStream stream = new FileOutputStream(output)) {
                copy(source, stream);
            }
            complete = true;
        } finally {
            if (!complete) output.delete();
        }
        if (!"downloads".equals(type)) {
            MediaScannerConnection.scanFile(context, new String[] {output.getPath()}, new String[] {mime}, null);
        }
    }

    private static void copy(File source, OutputStream output) throws IOException {
        if (output == null) throw new IOException("Could not open attachment destination.");
        long expected = source.length();
        long written = 0;
        try (FileInputStream input = new FileInputStream(source)) {
            byte[] buffer = new byte[64 * 1024];
            int count;
            while ((count = input.read(buffer)) != -1) {
                output.write(buffer, 0, count);
                written += count;
            }
        }
        if (expected == 0 || written != expected) throw new IOException("Attachment is incomplete.");
    }
}
