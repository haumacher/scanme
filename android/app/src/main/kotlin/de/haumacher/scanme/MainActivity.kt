package de.haumacher.scanme

import android.app.Activity
import android.content.Intent
import android.net.Uri
import android.provider.DocumentsContract
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import kotlin.concurrent.thread

/**
 * Hosts the Flutter application and lets it write scans into folders the user chooses.
 *
 * A folder is chosen with the storage access framework, so that it may be one of the phone, of
 * an SD card or of an online disk whose app is installed. The right to write there is kept
 * across restarts.
 */
class MainActivity : FlutterActivity() {
    private var choosing: MethodChannel.Result? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "de.haumacher.scanme/folders")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "choose" -> choose(result)
                    "write" -> write(call, result)
                    else -> result.notImplemented()
                }
            }
    }

    private fun choose(result: MethodChannel.Result) {
        if (choosing != null) {
            result.error("busy", "A folder is being chosen already.", null)
            return
        }
        choosing = result
        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT_TREE).addFlags(
            Intent.FLAG_GRANT_READ_URI_PERMISSION
                or Intent.FLAG_GRANT_WRITE_URI_PERMISSION
                or Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION
        )
        try {
            startActivityForResult(intent, CHOOSE_FOLDER)
        } catch (error: Exception) {
            choosing = null
            result.error("failed", error.message, null)
        }
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (requestCode != CHOOSE_FOLDER) {
            super.onActivityResult(requestCode, resultCode, data)
            return
        }
        val result = choosing ?: return
        choosing = null
        val tree = data?.data
        if (resultCode != Activity.RESULT_OK || tree == null) {
            result.success(null)
            return
        }
        try {
            contentResolver.takePersistableUriPermission(
                tree,
                Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION
            )
            result.success(mapOf("uri" to tree.toString(), "name" to (nameOf(folderOf(tree)) ?: "Folder")))
        } catch (error: Exception) {
            result.error("failed", error.message, null)
        }
    }

    /** The document that is the folder of a tree the user chose. */
    private fun folderOf(tree: Uri): Uri =
        DocumentsContract.buildDocumentUriUsingTree(tree, DocumentsContract.getTreeDocumentId(tree))

    private fun nameOf(document: Uri): String? =
        contentResolver.query(
            document, arrayOf(DocumentsContract.Document.COLUMN_DISPLAY_NAME), null, null, null
        )?.use { cursor -> if (cursor.moveToFirst()) cursor.getString(0) else null }

    /**
     * Writes a file into a chosen folder and answers the name it got, which is another one than
     * asked for if that name was taken.
     */
    private fun write(call: MethodCall, result: MethodChannel.Result) {
        val tree = Uri.parse(call.argument<String>("uri"))
        val name = call.argument<String>("name")!!
        val mimeType = call.argument<String>("mimeType")!!
        val bytes = call.argument<ByteArray>("bytes")!!
        // An online disk may take its time.
        thread {
            try {
                val document = DocumentsContract.createDocument(contentResolver, folderOf(tree), mimeType, name)
                    ?: throw IllegalStateException("The folder takes no file.")
                val stream = contentResolver.openOutputStream(document)
                    ?: throw IllegalStateException("The file cannot be opened.")
                stream.use { it.write(bytes) }
                val written = nameOf(document) ?: name
                runOnUiThread { result.success(written) }
            } catch (error: SecurityException) {
                runOnUiThread { result.error("gone", error.message, null) }
            } catch (error: Exception) {
                runOnUiThread { result.error("failed", error.message, null) }
            }
        }
    }

    private companion object {
        const val CHOOSE_FOLDER = 4711
    }
}
