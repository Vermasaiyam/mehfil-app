package ai.mehfil.mehfil_app

import android.content.Context
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.net.Uri
import android.widget.RemoteViews
import android.widget.RemoteViewsService
import org.json.JSONArray
import org.json.JSONObject

/**
 * Builds the playlists widget's rows from the JSON Flutter saved under the
 * "playlists" key (see HomeWidgetService.updatePlaylists) — each row is
 * {title, kind, artPath, target}. A tap fills in `mehfil://widget/play?t=<id>`,
 * completed by the provider's launch template, so the running app plays the list.
 */
class MehfilPlaylistsFactory(private val context: Context) :
    RemoteViewsService.RemoteViewsFactory {

    private var rows = JSONArray()

    private var alive = true

    override fun onCreate() {}

    override fun onDataSetChanged() {
        val prefs = context.getSharedPreferences("HomeWidgetPreferences", Context.MODE_PRIVATE)
        val json = prefs.getString("playlists", "[]") ?: "[]"
        // False once the app has been swiped out of recents: nothing is playing
        // any more, so no row may keep claiming it is. Defaults to true.
        alive = prefs.getBoolean("alive", true)
        rows = try {
            JSONArray(json)
        } catch (e: Exception) {
            JSONArray()
        }
    }

    override fun getCount(): Int = rows.length()

    override fun getViewAt(position: Int): RemoteViews {
        val row = rows.optJSONObject(position) ?: JSONObject()
        val views = RemoteViews(context.packageName, R.layout.mehfil_playlists_row)

        views.setTextViewText(R.id.row_title, row.optString("title", ""))

        // The list playing right now gets a gold "playing" glyph in place of the
        // play triangle — kept in step with the now-playing widget.
        if (alive && row.optString("state", "") == "playing") {
            views.setImageViewResource(R.id.row_play, R.drawable.widget_ic_pause)
            views.setInt(R.id.row_play, "setColorFilter", 0xFFE7C46A.toInt())
        } else {
            views.setImageViewResource(R.id.row_play, R.drawable.widget_row_play)
            views.setInt(R.id.row_play, "setColorFilter", 0xFFA9A296.toInt())
        }

        // The cover if we have one on disk, else an icon for the kind of list.
        val artPath = row.optString("artPath", "")
        val bmp = if (artPath.isNotEmpty()) decode(artPath) else null
        if (bmp != null) {
            views.setViewPadding(R.id.row_art, 0, 0, 0, 0)
            views.setImageViewBitmap(R.id.row_art, bmp)
        } else {
            views.setImageViewResource(R.id.row_art, kindIcon(row.optString("kind", "list")))
        }

        // The tap: play THIS list. The provider's template supplies the activity
        // and the LAUNCH action; this fills in which list.
        val target = row.optString("target", "")
        val fillIn = Intent().apply {
            data = Uri.parse("mehfil://widget/play?t=" + Uri.encode(target))
        }
        views.setOnClickFillInIntent(R.id.row_root, fillIn)
        return views
    }

    private fun kindIcon(kind: String): Int = when (kind) {
        "liked" -> R.drawable.widget_pl_liked
        "mixes" -> R.drawable.widget_pl_mixes
        else -> R.drawable.widget_pl_list
    }

    /** Decode a cover downsampled to ~120px — a RemoteViews bitmap is bounded by
     *  the binder transaction size, and a list of full-res covers would blow it. */
    private fun decode(path: String): Bitmap? {
        return try {
            val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
            BitmapFactory.decodeFile(path, bounds)
            if (bounds.outWidth <= 0) return null
            var sample = 1
            while (bounds.outWidth / sample > 120 || bounds.outHeight / sample > 120) sample *= 2
            BitmapFactory.decodeFile(path, BitmapFactory.Options().apply { inSampleSize = sample })
        } catch (e: Exception) {
            null
        }
    }

    override fun getLoadingView(): RemoteViews? = null
    override fun getViewTypeCount(): Int = 1
    override fun getItemId(position: Int): Long = position.toLong()
    override fun hasStableIds(): Boolean = false
    override fun onDestroy() {}
}
