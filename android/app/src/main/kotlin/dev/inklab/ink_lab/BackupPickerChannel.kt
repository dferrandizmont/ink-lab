package dev.inklab.ink_lab

import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.Intent
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.provider.OpenableColumns
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.IOException
import java.util.UUID
import java.util.concurrent.Executors

/**
 * Picks the ZIP of a backup and copies it to the cache in small pieces.
 *
 * `file_selector` reads the whole file into the Java heap and encodes it into
 * a second array on the main thread: a big backup runs the app out of memory.
 */
class BackupPickerChannel(
    private val activity: Activity,
    messenger: BinaryMessenger,
) : MethodChannel.MethodCallHandler {
    private val channel = MethodChannel(messenger, NAME)
    private val worker = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())
    private var pending: MethodChannel.Result? = null
    private var maxBytes = 0L

    init {
        channel.setMethodCallHandler(this)
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        if (call.method != "pick") {
            result.notImplemented()
            return
        }
        cancelPending()
        pending = result
        maxBytes = call.argument<Number>("maxBytes")?.toLong() ?: Long.MAX_VALUE
        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT)
            .addCategory(Intent.CATEGORY_OPENABLE)
            .setType("*/*")
            .putExtra(
                Intent.EXTRA_MIME_TYPES,
                arrayOf("application/zip", "application/x-zip-compressed"),
            )
        try {
            @Suppress("DEPRECATION")
            activity.startActivityForResult(intent, REQUEST)
        } catch (error: ActivityNotFoundException) {
            pending = null
            result.error(READ_FAILED, error.javaClass.simpleName, null)
        }
    }

    /** Whether the result was for this picker. */
    fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?): Boolean {
        if (requestCode != REQUEST) return false
        val uri = data?.data
        if (resultCode != Activity.RESULT_OK || uri == null) {
            cancelPending()
            return true
        }
        val result = pending ?: return true
        pending = null
        val limit = maxBytes
        worker.execute {
            try {
                val picked = copy(uri, limit)
                main.post { result.success(picked) }
            } catch (error: Exception) {
                // IOException, or whatever the app that holds the file throws.
                main.post { result.error(READ_FAILED, error.javaClass.simpleName, null) }
            }
        }
        return true
    }

    fun dispose() {
        channel.setMethodCallHandler(null)
        pending = null
        worker.shutdown()
    }

    /**
     * The name, the size and the path of the copy. A file over [limit] is not
     * copied whole: only its size matters then, and it has no path.
     */
    private fun copy(uri: Uri, limit: Long): Map<String, Any?> {
        var name = ""
        var declared = -1L
        activity.contentResolver.query(
            uri,
            arrayOf(OpenableColumns.DISPLAY_NAME, OpenableColumns.SIZE),
            null,
            null,
            null,
        )?.use { cursor ->
            if (cursor.moveToFirst()) {
                val nameAt = cursor.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                val sizeAt = cursor.getColumnIndex(OpenableColumns.SIZE)
                if (nameAt >= 0) name = cursor.getString(nameAt) ?: ""
                if (sizeAt >= 0 && !cursor.isNull(sizeAt)) declared = cursor.getLong(sizeAt)
            }
        }
        if (declared > limit) return mapOf("name" to name, "length" to declared)

        // Copies of an earlier pick that the app was killed in.
        val root = File(activity.cacheDir, FOLDER)
        root.deleteRecursively()
        val folder = File(root, UUID.randomUUID().toString())
        if (!folder.mkdirs()) throw IOException("No folder for the copy")
        val target = File(folder, "backup.zip")
        var total = 0L
        try {
            val input = activity.contentResolver.openInputStream(uri)
                ?: throw IOException("The file cannot be opened")
            input.use {
                target.outputStream().use { output ->
                    val buffer = ByteArray(64 * 1024)
                    while (total <= limit) {
                        val read = input.read(buffer)
                        if (read < 0) break
                        output.write(buffer, 0, read)
                        total += read
                    }
                }
            }
        } catch (error: Exception) {
            root.deleteRecursively()
            throw error
        }
        if (total > limit) {
            root.deleteRecursively()
            return mapOf("name" to name, "length" to total)
        }
        return mapOf("name" to name, "length" to total, "path" to target.path)
    }

    private fun cancelPending() {
        pending?.success(null)
        pending = null
    }

    private companion object {
        const val NAME = "ink_lab/backup_picker"
        const val FOLDER = "picked_backup"
        const val REQUEST = 0x1B2
        const val READ_FAILED = "read_failed"
    }
}
