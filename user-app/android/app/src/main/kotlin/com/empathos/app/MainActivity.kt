package com.empathos.app

import android.app.Activity
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.provider.DocumentsContract
import com.empathos.app.face.FaceChannels
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private var pendingPick: MethodChannel.Result? = null
    private var face: FaceChannels? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        // Me > Face check: camera, face finding and the emotion model, all on the phone.
        face = FaceChannels(this, this, flutterEngine)
        // Journal export: the person chooses a folder on the phone (Android's own
        // folder picker), and the export's folder of PDFs is made inside it. The
        // picker grants access to that folder only, so no storage permission.
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "empathos/files").setMethodCallHandler { call, result ->
            try {
                when (call.method) {
                    "pickFolder" -> pickFolder(result)
                    "makeFolder" -> result.success(
                        makeFolder(Uri.parse(call.argument<String>("tree")!!), call.argument<String>("folder")!!),
                    )
                    "writeFile" -> {
                        val parent = Uri.parse(call.argument<String>("dir")!!)
                        val bytes = call.argument<ByteArray>("bytes")!!
                        val mime = call.argument<String>("mime") ?: "application/pdf"
                        val uri = DocumentsContract.createDocument(contentResolver, parent, mime, call.argument<String>("name")!!)
                            ?: throw IllegalStateException("Couldn't create the file")
                        contentResolver.openOutputStream(uri)?.use { it.write(bytes) }
                            ?: throw IllegalStateException("Couldn't write the file")
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            } catch (e: Exception) {
                result.error("save-failed", e.message, null)
            }
        }
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        face?.dispose()
        face = null
        super.cleanUpFlutterEngine(flutterEngine)
    }

    private fun pickFolder(result: MethodChannel.Result) {
        pendingPick?.success(null)
        pendingPick = result
        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT_TREE).apply {
            addFlags(Intent.FLAG_GRANT_WRITE_URI_PERMISSION or Intent.FLAG_GRANT_READ_URI_PERMISSION)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                // Start where they saved last time, else in Documents (Android 11 and
                // later don't let apps take the Download folder itself, only folders in it).
                val last = prefs().getString(LAST_FOLDER, null)?.let { Uri.parse(it) }
                val start = last?.let { DocumentsContract.buildDocumentUriUsingTree(it, DocumentsContract.getTreeDocumentId(it)) }
                    ?: Uri.parse("content://com.android.externalstorage.documents/document/primary%3ADocuments")
                putExtra(DocumentsContract.EXTRA_INITIAL_URI, start)
            }
        }
        startActivityForResult(intent, PICK_FOLDER)
    }

    @Deprecated("Deprecated in Java")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode != PICK_FOLDER) return
        val r = pendingPick ?: return
        pendingPick = null
        val tree = data?.data
        if (resultCode == Activity.RESULT_OK && tree != null) {
            prefs().edit().putString(LAST_FOLDER, tree.toString()).apply()
            r.success(tree.toString())
        } else {
            r.success(null)
        }
    }

    /** Makes [folder] inside the picked [tree] and returns its uri and a path
     *  people can read ("Download/Journal/EmpathOS Journal 2026-12-05"). */
    private fun makeFolder(tree: Uri, folder: String): Map<String, String> {
        val treeId = DocumentsContract.getTreeDocumentId(tree)
        val parent = DocumentsContract.buildDocumentUriUsingTree(tree, treeId)
        val dir = DocumentsContract.createDocument(contentResolver, parent, DocumentsContract.Document.MIME_TYPE_DIR, folder)
            ?: throw IllegalStateException("Couldn't make the folder")
        // The provider may rename it ("… (1)") when one with that name is already there.
        var made = folder
        contentResolver.query(dir, arrayOf(DocumentsContract.Document.COLUMN_DISPLAY_NAME), null, null, null)?.use {
            if (it.moveToFirst()) made = it.getString(0) ?: folder
        }
        // "primary:Download/Journal" -> "Download/Journal"; other storage keeps its own name.
        val base = treeId.substringAfter(':', treeId).ifEmpty { "Phone storage" }
        return mapOf("uri" to dir.toString(), "path" to "$base/$made")
    }

    private fun prefs() = getSharedPreferences("journal_export", MODE_PRIVATE)

    companion object {
        private const val PICK_FOLDER = 4711
        private const val LAST_FOLDER = "lastFolder"
    }
}
