package com.kodofact.talkie

import android.app.Activity
import android.content.Intent
import android.net.Uri
import android.provider.OpenableColumns
import android.webkit.MimeTypeMap
import androidx.core.content.IntentCompat
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.IOException
import java.util.Locale
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit

internal class IncomingShare(private val activity: Activity) {
    private data class Share(val text: String?, val uris: List<Uri>, val type: String?, val excess: Int)
    private val pending = ArrayDeque<Share>()
    private var channel: MethodChannel? = null

    fun bind(messenger: BinaryMessenger) {
        channel = MethodChannel(messenger, "talkie/incoming-share")
        channel?.setMethodCallHandler { call, result ->
            if (call.method != "take") {
                result.notImplemented()
                return@setMethodCallHandler
            }
            val share = pending.removeFirstOrNull()
            if (share == null) {
                result.success(null)
                return@setMethodCallHandler
            }
            worker.execute {
                val payload = runCatching { copySharedFiles(share) }.getOrElse {
                    mapOf("text" to share.text, "files" to emptyList<Any>(), "skipped" to share.uris.size + share.excess)
                }
                activity.runOnUiThread { result.success(payload) }
            }
        }
    }

    fun unbind() {
        channel?.setMethodCallHandler(null)
        channel = null
    }

    fun accept(intent: Intent) {
        if (intent.action != Intent.ACTION_SEND && intent.action != Intent.ACTION_SEND_MULTIPLE) return
        val share = runCatching {
            val multiple = intent.action == Intent.ACTION_SEND_MULTIPLE
            val extras = if (multiple) IntentCompat.getParcelableArrayListExtra(intent, Intent.EXTRA_STREAM, Uri::class.java).orEmpty()
                else listOfNotNull(IntentCompat.getParcelableExtra(intent, Intent.EXTRA_STREAM, Uri::class.java))
            val clips = intent.clipData
            val all = linkedSetOf<Uri>()
            all.addAll(extras)
            for (index in 0 until minOf(clips?.itemCount ?: 0, MAX_FILES + 1)) {
                clips?.getItemAt(index)?.uri?.let(all::add)
            }
            val text = (intent.getCharSequenceExtra(Intent.EXTRA_TEXT)?.toString()
                ?: clips?.takeIf { it.itemCount > 0 }?.getItemAt(0)?.text?.toString())
                ?.trim()?.takeIf { it.isNotEmpty() && it.length <= 16000 }
            Share(text, all.take(MAX_FILES), intent.type, (all.size - MAX_FILES).coerceAtLeast(0))
        }.getOrNull() ?: return
        if (share.text == null && share.uris.isEmpty()) return
        if (pending.size >= 5) pending.removeFirst()
        pending.addLast(share)
        intent.removeExtra(Intent.EXTRA_TEXT)
        intent.removeExtra(Intent.EXTRA_STREAM)
        intent.clipData = null
        channel?.invokeMethod("available", null)
    }

    private fun copySharedFiles(share: Share): Map<String, Any?> {
        val folder = File(activity.cacheDir, "incoming-share").apply { mkdirs() }
        val oldest = System.currentTimeMillis() - TimeUnit.DAYS.toMillis(2)
        folder.listFiles()?.forEach { if (it.isFile && it.lastModified() < oldest) it.delete() }
        var remaining = 512L * 1024 * 1024
        var skipped = share.excess
        val files = share.uris.mapNotNull { uri ->
            runCatching { copyFile(uri, share.type, folder, minOf(MAX_FILE_BYTES, remaining)) }.getOrNull()
                ?.also { remaining -= it["size"] as Long } ?: run { skipped++; null }
        }
        return mapOf("text" to share.text, "files" to files, "skipped" to skipped)
    }

    private fun copyFile(uri: Uri, intentType: String?, folder: File, limit: Long): Map<String, Any> {
        if (uri.scheme != "content" || limit <= 0) throw IOException("Unsupported shared file")
        val resolver = activity.contentResolver
        var name: String? = null
        var size: Long? = null
        resolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME, OpenableColumns.SIZE), null, null, null)?.use { cursor ->
            if (cursor.moveToFirst()) {
                val nameIndex = cursor.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                val sizeIndex = cursor.getColumnIndex(OpenableColumns.SIZE)
                if (nameIndex >= 0) name = cursor.getString(nameIndex)
                if (sizeIndex >= 0 && !cursor.isNull(sizeIndex)) size = cursor.getLong(sizeIndex)
            }
        }
        if ((size ?: 0) > limit) throw IOException("Shared file is too large")
        val extension = name?.substringAfterLast('.', "")?.lowercase(Locale.ROOT)
        val mime = sequenceOf(resolver.getType(uri), extension?.let { MimeTypeMap.getSingleton().getMimeTypeFromExtension(it) }, intentType)
            .filterNotNull().map { it.lowercase(Locale.ROOT) }
            .firstOrNull { it == "application/pdf" || (it.startsWith("image/") || it.startsWith("video/")) && !it.endsWith("/*") }
            ?: throw IOException("Unsupported media type")
        val suffix = MimeTypeMap.getSingleton().getExtensionFromMimeType(mime)
        val safeName = name?.substringAfterLast('/')?.substringAfterLast('\\')
            ?.filter { it.code >= 32 && it.code != 127 }?.trim()?.take(200)?.takeIf { it.isNotEmpty() }
            ?: if (suffix != null) "Shared file.$suffix" else "Shared file"
        val file = File.createTempFile("share-", if (suffix != null) ".$suffix" else ".bin", folder)
        try {
            var copied = 0L
            val source = resolver.openInputStream(uri) ?: throw IOException("Shared file could not be read")
            source.use { input ->
                file.outputStream().buffered().use { output ->
                    val buffer = ByteArray(64 * 1024)
                    while (true) {
                        val count = input.read(buffer)
                        if (count < 0) break
                        copied += count
                        if (copied > limit) throw IOException("Shared file is too large")
                        output.write(buffer, 0, count)
                    }
                }
            }
            if (copied == 0L) throw IOException("Empty shared file")
            return mapOf("path" to file.path, "name" to safeName, "mime" to mime, "size" to copied)
        } catch (e: Exception) {
            file.delete()
            throw e
        }
    }

    private companion object {
        val worker = Executors.newSingleThreadExecutor()
        const val MAX_FILES = 10
        const val MAX_FILE_BYTES = 128L * 1024 * 1024
    }
}
