package app.medtime.med_time

import android.app.Activity
import android.content.Intent
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream

/** The Storage Access Framework grants one URI for the user's selection.
 * Keep bytes in memory only while the picker is active. Process death abandons
 * the operation, so the next launch always loads the last committed household.
 */
internal class BackupDocuments(private val activity: Activity) : MethodChannel.MethodCallHandler {
    // The pending request ties the picker result to its original Dart Future.
    // Exports hold the snapshot until a destination is chosen. Imports carry
    // only the byte limit and read from the URI returned by the provider.
    private data class Request(val result: MethodChannel.Result, val bytes: ByteArray?, val limit: Int)
    private var pending: Request? = null
    private val requestCode = 8402

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        if (pending != null) {
            result.error("busy", "A file picker is already open.", null)
            return
        }
        val intent = when (call.method) {
            "save" -> {
                val bytes = call.argument<ByteArray>("bytes")
                    ?: return result.error("invalid", "Missing export.", null)
                pending = Request(result, bytes, 0)
                Intent(Intent.ACTION_CREATE_DOCUMENT).apply {
                    type = "application/json"
                    putExtra(Intent.EXTRA_TITLE, call.argument<String>("name"))
                }
            }
            "pick" -> {
                pending = Request(result, null, call.arguments as Int)
                Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                    // Some providers report JSON files as text or binary data.
                    // The Dart decoder checks the contents before any write.
                    type = "*/*"
                }
            }
            else -> return result.notImplemented()
        }
        try {
            activity.startActivityForResult(intent.addCategory(Intent.CATEGORY_OPENABLE), requestCode)
        } catch (_: Exception) {
            pending = null
            result.error("picker", "Could not open the document picker.", null)
        }
    }

    /** Stream on a worker because a document provider may be slow or remote.
     * Check actual bytes instead of trusting a provider-supplied file size.
     */
    fun handle(code: Int, resultCode: Int, data: Intent?): Boolean {
        if (code != requestCode) return false
        // A recreated activity can receive a picker result after losing its
        // in-memory callback. Consume that result without opening the URI.
        // Clear the pending slot before handing the request to the worker.
        val request = pending ?: return true
        pending = null
        val uri = data?.data
        if (resultCode != Activity.RESULT_OK || uri == null) {
            request.result.success(null)
            return true
        }
        val resolver = activity.contentResolver
        Thread {
            try {
                val bytes = request.bytes
                if (bytes != null) {
                    // Truncate a reused destination so a shorter backup cannot
                    // leave trailing JSON from an earlier export. Report success
                    // only after the provider has closed the stream.
                    checkNotNull(resolver.openOutputStream(uri, "wt")).use { it.write(bytes) }
                    request.result.success(true)
                } else {
                    val output = ByteArrayOutputStream()
                    checkNotNull(resolver.openInputStream(uri)).use { input ->
                        val buffer = ByteArray(32768)
                        while (true) {
                            val count = input.read(buffer)
                            if (count < 0) break
                            // Reject the first chunk that would exceed the limit
                            // before copying any of it into the in-memory buffer.
                            if (count > request.limit - output.size()) {
                                request.result.error("too_large", "File too large.", null)
                                return@Thread
                            }
                            output.write(buffer, 0, count)
                        }
                    }
                    request.result.success(output.toByteArray())
                }
            } catch (_: Exception) {
                request.result.error("io", "Document access failed.", null)
            }
        }.start()
        return true
    }
}
