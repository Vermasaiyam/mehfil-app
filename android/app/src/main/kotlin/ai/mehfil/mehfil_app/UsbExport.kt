package ai.mehfil.mehfil_app

import android.app.Activity
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.os.storage.StorageManager
import android.provider.DocumentsContract
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File

/**
 * SAVING A SONG STRAIGHT ONTO A PENDRIVE.
 *
 * A drive plugged in over OTG is not a folder. Android mounts it as a removable
 * volume that no app may open by path — `/storage/XXXX-XXXX/...` is readable
 * only to the system, and scoped storage closed the last of the old routes. The
 * one way in is the Storage Access Framework: the listener picks the drive once
 * in the system's own picker, that grant is persisted, and files are written
 * through `DocumentsContract` against the tree it returns.
 *
 * Which is why this exists in Kotlin rather than in Dart with a path: there is
 * no path. It is deliberately the whole of the feature's platform side — two
 * calls, no new dependency (DocumentsContract is framework, `DocumentFile` is
 * not), and no permission in the manifest, because SAF's grant IS the
 * permission and the listener gives it by choosing the folder.
 */
class UsbExport(private val activity: Activity) {

    /** The pending `save` call, waiting for the folder picker to come back. */
    private var pending: MethodChannel.Result? = null
    private var pendingFiles: List<String> = emptyList()

    companion object {
        const val CHANNEL = "ai.mehfil/usb"
        const val PICK_TREE = 0x5342 // "SB"
        private const val PREFS = "mehfil.usb"
        private const val KEY_TREE = "tree"
    }

    fun handle(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            // The label of a mounted removable volume ("USB drive", "SD card"),
            // or null when there is nothing plugged in — which is the normal
            // case, and the answer that keeps the download flow exactly as it
            // was for everybody else.
            "drive" -> result.success(removableLabel())
            "save" -> {
                @Suppress("UNCHECKED_CAST")
                val files = (call.argument<List<String>>("paths") ?: emptyList())
                if (files.isEmpty()) {
                    result.success(null)
                    return
                }
                val tree = savedTree()
                if (tree != null) {
                    result.success(copyInto(tree, files))
                    return
                }
                // Nothing chosen yet (or the grant is gone): ask once, and
                // finish this call when the picker comes back.
                pending = result
                pendingFiles = files
                if (!askForFolder()) {
                    pending = null
                    pendingFiles = emptyList()
                    result.success(null)
                }
            }
            else -> result.notImplemented()
        }
    }

    /** Called by MainActivity for our request code. True when it was ours. */
    fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?): Boolean {
        if (requestCode != PICK_TREE) return false
        val result = pending ?: return true
        val files = pendingFiles
        pending = null
        pendingFiles = emptyList()
        val tree = if (resultCode == Activity.RESULT_OK) data?.data else null
        if (tree == null) {
            result.success(null) // they backed out; the caller falls back to the phone
            return true
        }
        try {
            activity.contentResolver.takePersistableUriPermission(
                tree,
                Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION,
            )
            activity.getSharedPreferences(PREFS, Activity.MODE_PRIVATE)
                .edit().putString(KEY_TREE, tree.toString()).apply()
        } catch (_: Exception) {
            // Not persistable (an odd provider) — the grant still holds for
            // this run, so carry on and simply ask again next time.
        }
        result.success(copyInto(tree, files))
        return true
    }

    /**
     * A mounted removable volume's name, or null.
     *
     * `isRemovable` is the whole test: it is true for a pendrive and for an SD
     * card and false for the built-in storage, which is what "somewhere other
     * than this phone" means to the person holding it. StorageVolume is API 24,
     * so an older phone simply never sees the question.
     */
    private fun removableLabel(): String? {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.N) return null
        return try {
            val sm = activity.getSystemService(Activity.STORAGE_SERVICE) as StorageManager
            sm.storageVolumes
                .firstOrNull {
                    it.isRemovable && !it.isPrimary && it.state == Environment.MEDIA_MOUNTED
                }
                ?.let { it.getDescription(activity) ?: "USB drive" }
        } catch (_: Exception) {
            null
        }
    }

    /** The folder chosen last time, if the grant is still ours. */
    private fun savedTree(): Uri? {
        val raw = activity.getSharedPreferences(PREFS, Activity.MODE_PRIVATE)
            .getString(KEY_TREE, null) ?: return null
        val uri = Uri.parse(raw)
        val held = activity.contentResolver.persistedUriPermissions
            .any { it.uri == uri && it.isWritePermission }
        return if (held) uri else null
    }

    /**
     * Open the system folder picker, starting AT the drive where the OS lets us
     * say so (API 29+), so the listener is not hunting for it in a file tree.
     */
    private fun askForFolder(): Boolean = try {
        var intent: Intent? = null
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            val sm = activity.getSystemService(Activity.STORAGE_SERVICE) as StorageManager
            intent = sm.storageVolumes
                .firstOrNull { it.isRemovable && !it.isPrimary && it.state == Environment.MEDIA_MOUNTED }
                ?.createOpenDocumentTreeIntent()
        }
        val pick = intent ?: Intent(Intent.ACTION_OPEN_DOCUMENT_TREE)
        pick.addFlags(
            Intent.FLAG_GRANT_READ_URI_PERMISSION or
                Intent.FLAG_GRANT_WRITE_URI_PERMISSION or
                Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION,
        )
        activity.startActivityForResult(pick, PICK_TREE)
        true
    } catch (_: Exception) {
        false
    }

    /**
     * Copy each staged file into the chosen folder. Returns "<how many>|<where>"
     * — the count and the folder's own name, so the message afterwards can say
     * where the songs actually went rather than guessing.
     */
    private fun copyInto(tree: Uri, files: List<String>): String? {
        val resolver = activity.contentResolver
        val parent = try {
            DocumentsContract.buildDocumentUriUsingTree(tree, DocumentsContract.getTreeDocumentId(tree))
        } catch (_: Exception) {
            return null
        }
        var saved = 0
        for (path in files) {
            val file = File(path)
            if (!file.exists()) continue
            try {
                val mime = if (file.name.endsWith(".mp4", true)) "video/mp4" else "audio/mp4"
                val doc = DocumentsContract.createDocument(resolver, parent, mime, file.name)
                    ?: continue
                resolver.openOutputStream(doc)?.use { out -> file.inputStream().use { it.copyTo(out) } }
                saved++
                // The staged copy has served its purpose. Left behind it would
                // sit in the cache until Android felt like clearing it, which
                // for a set of videos is not a small amount of the phone.
                file.delete()
            } catch (_: Exception) {
                // One file failed — a full drive, a name the filesystem refuses.
                // The rest still go.
            }
        }
        return if (saved == 0) null else "$saved|${folderName(parent)}"
    }

    /** The chosen folder's display name, for the message. Falls back to "the drive". */
    private fun folderName(parent: Uri): String = try {
        activity.contentResolver.query(
            parent,
            arrayOf(DocumentsContract.Document.COLUMN_DISPLAY_NAME),
            null, null, null,
        )?.use { c -> if (c.moveToFirst()) c.getString(0) ?: "the drive" else "the drive" }
            ?: "the drive"
    } catch (_: Exception) {
        "the drive"
    }
}
