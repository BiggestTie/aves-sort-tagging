package deckers.thibault.aves.channel.calls

import android.app.Activity
import android.content.ContentValues
import android.content.Intent
import android.media.MediaScannerConnection
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.provider.MediaStore
import android.provider.OpenableColumns
import android.util.Log
import deckers.thibault.aves.MainActivity
import deckers.thibault.aves.channel.calls.Coresult.Companion.safe
import deckers.thibault.aves.channel.calls.Coresult.Companion.safeSuspend
import deckers.thibault.aves.utils.LogUtils
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.MethodChannel.MethodCallHandler
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.launch
import kotlinx.coroutines.suspendCancellableCoroutine
import java.io.File
import java.util.zip.ZipInputStream
import kotlin.coroutines.resume

// Imports comics from zip files (e.g. downloaded with a `meta.json` describing the comic):
// - picks several zip files at once
// - reads the metadata and the list of pages of a zip
// - extracts the pages into `Pictures/Comics/<folder>/`, named in reading order
class ComicImportHandler(private val activity: Activity) : MethodCallHandler {
    private val ioScope = CoroutineScope(SupervisorJob() + Dispatchers.IO)

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "pickZips" -> pickZips(result)
            "readZipInfo" -> ioScope.launch { safe(call, result, ::readZipInfo) }
            "extractZip" -> ioScope.launch { safeSuspend(call, result, ::extractZip) }
            else -> result.notImplemented()
        }
    }

    private fun pickZips(result: MethodChannel.Result) {
        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
            addCategory(Intent.CATEGORY_OPENABLE)
            type = "*/*"
            putExtra(Intent.EXTRA_MIME_TYPES, arrayOf("application/zip", "application/x-zip-compressed", "application/x-zip", "application/octet-stream"))
            putExtra(Intent.EXTRA_ALLOW_MULTIPLE, true)
        }
        MainActivity.pendingZipPickHandler = { uris -> result.success(uris.map { it.toString() }) }
        try {
            @Suppress("DEPRECATION")
            activity.startActivityForResult(intent, MainActivity.PICK_ZIPS_REQUEST)
        } catch (e: Exception) {
            Log.w(LOG_TAG, "failed to pick zip files", e)
            MainActivity.pendingZipPickHandler = null
            result.success(emptyList<String>())
        }
    }

    private fun displayName(uri: Uri): String? {
        return try {
            activity.contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use { cursor ->
                if (cursor.moveToFirst()) cursor.getString(0) else null
            }
        } catch (e: Exception) {
            null
        }
    }

    private fun readZipInfo(call: MethodCall, result: MethodChannel.Result) {
        val uri = call.argument<String>("uri")?.let(Uri::parse)
        if (uri == null) {
            result.error("readZipInfo-args", "missing arguments", null)
            return
        }

        var meta: String? = null
        val images = ArrayList<String>()
        activity.contentResolver.openInputStream(uri)?.use { input ->
            ZipInputStream(input.buffered()).use { zip ->
                var zipEntry = zip.nextEntry
                while (zipEntry != null) {
                    if (!zipEntry.isDirectory) {
                        val name = zipEntry.name
                        val fileName = name.substringAfterLast('/')
                        if (fileName.equals("meta.json", ignoreCase = true) || (meta == null && fileName.endsWith(".json", ignoreCase = true))) {
                            if (zipEntry.size <= MAX_META_SIZE) {
                                val bytes = zip.readBytes()
                                if (bytes.size <= MAX_META_SIZE) meta = String(bytes, Charsets.UTF_8)
                            }
                        } else if (mimeTypeOf(fileName) != null && !fileName.startsWith(".")) {
                            images.add(name)
                        }
                    }
                    zipEntry = zip.nextEntry
                }
            }
        }
        result.success(
            hashMapOf(
                "name" to displayName(uri),
                "meta" to meta,
                "images" to images,
            )
        )
    }

    private suspend fun extractZip(call: MethodCall, result: MethodChannel.Result) {
        val uri = call.argument<String>("uri")?.let(Uri::parse)
        val folder = call.argument<String>("folder")
        // zip entry name -> file name to write
        val names = call.argument<Map<String, String>>("names")
        if (uri == null || folder == null || names == null) {
            result.error("extractZip-args", "missing arguments", null)
            return
        }

        val written = ArrayList<String>()
        val legacyPaths = ArrayList<String>()
        activity.contentResolver.openInputStream(uri)?.use { input ->
            ZipInputStream(input.buffered()).use { zip ->
                var zipEntry = zip.nextEntry
                while (zipEntry != null) {
                    val fileName = names[zipEntry.name]
                    val mimeType = fileName?.let(::mimeTypeOf)
                    if (!zipEntry.isDirectory && fileName != null && mimeType != null) {
                        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                            writeWithMediaStore(zip, folder, fileName, mimeType)?.let { written.add(it.toString()) }
                        } else {
                            val dir = File(Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_PICTURES), "$COMICS_DIR/$folder")
                            dir.mkdirs()
                            val file = File(dir, fileName)
                            file.outputStream().use { zip.copyTo(it) }
                            legacyPaths.add(file.path)
                        }
                    }
                    zipEntry = zip.nextEntry
                }
            }
        }

        if (legacyPaths.isNotEmpty()) {
            written.addAll(scan(legacyPaths))
        }
        result.success(written)
    }

    private fun writeWithMediaStore(zip: ZipInputStream, folder: String, fileName: String, mimeType: String): Uri? {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) return null
        val resolver = activity.contentResolver
        val values = ContentValues().apply {
            put(MediaStore.MediaColumns.DISPLAY_NAME, fileName)
            put(MediaStore.MediaColumns.MIME_TYPE, mimeType)
            put(MediaStore.MediaColumns.RELATIVE_PATH, "${Environment.DIRECTORY_PICTURES}/$COMICS_DIR/$folder/")
            put(MediaStore.MediaColumns.IS_PENDING, 1)
        }
        val collection = MediaStore.Images.Media.getContentUri(MediaStore.VOLUME_EXTERNAL_PRIMARY)
        val itemUri = resolver.insert(collection, values) ?: return null
        try {
            resolver.openOutputStream(itemUri)?.use { zip.copyTo(it) }
            values.clear()
            values.put(MediaStore.MediaColumns.IS_PENDING, 0)
            resolver.update(itemUri, values, null, null)
        } catch (e: Exception) {
            Log.w(LOG_TAG, "failed to write page=$fileName", e)
            resolver.delete(itemUri, null, null)
            return null
        }
        return itemUri
    }

    private suspend fun scan(paths: List<String>): List<String> = suspendCancellableCoroutine { continuation ->
        val uris = ArrayList<String>()
        var remaining = paths.size
        MediaScannerConnection.scanFile(activity, paths.toTypedArray(), null) { _, uri ->
            synchronized(uris) {
                if (uri != null) uris.add(uri.toString())
                remaining--
                if (remaining == 0 && continuation.isActive) continuation.resume(uris)
            }
        }
    }

    companion object {
        private val LOG_TAG = LogUtils.createTag<ComicImportHandler>()
        const val CHANNEL = "deckers.thibault/aves/comic_import"
        const val COMICS_DIR = "Comics"
        private const val MAX_META_SIZE = 1024 * 1024

        fun mimeTypeOf(fileName: String): String? = when (fileName.substringAfterLast('.', "").lowercase()) {
            "jpg", "jpeg" -> "image/jpeg"
            "png" -> "image/png"
            "webp" -> "image/webp"
            "gif" -> "image/gif"
            "avif" -> "image/avif"
            else -> null
        }
    }
}
