package ai.mehfil.mehfil_app

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.SharedPreferences
import android.graphics.BitmapFactory
import android.net.Uri
import android.view.KeyEvent
import android.view.View
import android.widget.RemoteViews
import es.antonborri.home_widget.HomeWidgetLaunchIntent
import es.antonborri.home_widget.HomeWidgetProvider

/**
 * The home-screen "now playing" widget — album art, title/artist, and
 * play/pause · previous · next controls (Spotify-style). Reads what Flutter
 * saved via home_widget; tapping the art/text opens the app, while the control
 * buttons send media-button events to the same MediaSession audio_service runs,
 * so they work exactly like the lock-screen / headset controls.
 */
class MehfilWidgetProvider : HomeWidgetProvider() {
    override fun onUpdate(
        context: Context,
        appWidgetManager: AppWidgetManager,
        appWidgetIds: IntArray,
        widgetData: SharedPreferences
    ) {
        appWidgetIds.forEach { widgetId ->
            val views = RemoteViews(context.packageName, R.layout.mehfil_widget).apply {
                val title = widgetData.getString("title", "Nothing playing") ?: "Nothing playing"
                val artist = widgetData.getString("artist", "") ?: ""
                val playing = widgetData.getBoolean("playing", false)
                val liked = widgetData.getBoolean("liked", false)
                val suggest = widgetData.getBoolean("suggest", false)
                // False once the app has been swiped out of recents: playback
                // is over and the media session with it, so a transport key
                // would land nowhere. Defaults to true, which is how every
                // widget that has never seen this flag keeps behaving.
                val alive = widgetData.getBoolean("alive", true)
                val artPath = widgetData.getString("artPath", null)

                setTextViewText(R.id.widget_title, title)
                setTextViewText(R.id.widget_artist, artist)
                setViewVisibility(R.id.widget_artist, if (artist.isEmpty()) View.GONE else View.VISIBLE)
                setViewVisibility(R.id.widget_dot, if (playing) View.VISIBLE else View.GONE)

                // Filled + gold when liked, outline + cream when not.
                setImageViewResource(R.id.widget_like, if (liked) R.drawable.ic_liked else R.drawable.ic_like)
                setInt(R.id.widget_like, "setColorFilter", if (liked) 0xFFE7C46A.toInt() else 0xFFA9A296.toInt())

                // Album art from the file Flutter downloaded, else the app icon.
                val bmp = if (!artPath.isNullOrEmpty()) decodeArt(artPath) else null
                // NOT R.mipmap.launcher_icon: it is an adaptive icon on API 26+,
                // which a RemoteViews ImageView cannot render — use the plain
                // placeholder drawable (see widget_art_placeholder.xml).
                if (bmp != null) setImageViewBitmap(R.id.widget_art, bmp)
                else setImageViewResource(R.id.widget_art, R.drawable.widget_art_placeholder)

                setImageViewResource(
                    R.id.widget_playpause,
                    if (playing) R.drawable.widget_ic_pause else R.drawable.widget_ic_play
                )

                // Tapping the art / text opens the app.
                val open = HomeWidgetLaunchIntent.getActivity(context, MainActivity::class.java)
                setOnClickPendingIntent(R.id.widget_art, open)
                setOnClickPendingIntent(R.id.widget_title, open)
                setOnClickPendingIntent(R.id.widget_artist, open)

                // Like toggles the CURRENT song on the running MediaSession — the
                // same "like" custom action the notification's heart uses — so it
                // does NOT open the app, and stays consistent with the notification.
                setOnClickPendingIntent(
                    R.id.widget_like, widgetAction(context, 100, "like", -1)
                )

                // "Play on…": the system audio-output picker, via a see-through activity.
                setOnClickPendingIntent(
                    R.id.widget_output,
                    PendingIntent.getActivity(
                        context, 101, Intent(context, OutputSwitcherActivity::class.java),
                        PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT
                    )
                )

                // Controls → the media session audio_service already owns.
                setOnClickPendingIntent(
                    R.id.widget_prev,
                    if (alive) mediaButton(context, KeyEvent.KEYCODE_MEDIA_PREVIOUS)
                    else HomeWidgetLaunchIntent.getActivity(
                        context, MainActivity::class.java, Uri.parse("mehfil://widget/open")
                    )
                )
                // Idle suggestion: a media key does nothing with no queue, so the
                // play button instead launches the app to START the suggestion.
                // When a song is loaded it's the normal play/pause media key.
                if (suggest) {
                    setOnClickPendingIntent(
                        R.id.widget_playpause,
                        HomeWidgetLaunchIntent.getActivity(
                            context, MainActivity::class.java, Uri.parse("mehfil://widget/play-recommended")
                        )
                    )
                } else if (!alive) {
                    // Nothing is running to receive a media key — the app was
                    // swiped away. Bring it back and let it pick the song up
                    // where it stopped, rather than leaving a button that
                    // looks live and does nothing.
                    setOnClickPendingIntent(
                        R.id.widget_playpause,
                        HomeWidgetLaunchIntent.getActivity(
                            context, MainActivity::class.java, Uri.parse("mehfil://widget/resume")
                        )
                    )
                } else {
                    setOnClickPendingIntent(
                        R.id.widget_playpause, mediaButton(context, KeyEvent.KEYCODE_MEDIA_PLAY_PAUSE)
                    )
                }
                setOnClickPendingIntent(
                    R.id.widget_next,
                    if (alive) mediaButton(context, KeyEvent.KEYCODE_MEDIA_NEXT)
                    else HomeWidgetLaunchIntent.getActivity(
                        context, MainActivity::class.java, Uri.parse("mehfil://widget/open")
                    )
                )

                // "Up next" strip: one square thumbnail per upcoming song (Flutter
                // saved their file paths under "queueArt"). Show the ones we have,
                // hide the rest — so whatever the widget's width holds is shown.
                val slots = intArrayOf(
                    R.id.widget_next0, R.id.widget_next1, R.id.widget_next2,
                    R.id.widget_next3, R.id.widget_next4, R.id.widget_next5
                )
                // Each item is {art, i}: the cover file and the song's ABSOLUTE
                // queue index, so a tap plays exactly that upcoming song.
                val queue = try {
                    org.json.JSONArray(widgetData.getString("queueArt", "[]") ?: "[]")
                } catch (e: Exception) {
                    org.json.JSONArray()
                }
                var anyNext = false
                for (i in slots.indices) {
                    val o = queue.optJSONObject(i)
                    val p = o?.optString("art", "") ?: ""
                    val idx = o?.optInt("i", -1) ?: -1
                    // 96px: six thumbnails plus the cover must fit one RemoteViews
                    // binder transaction, so keep each small.
                    val b = if (p.isNotEmpty()) decodeArt(p, 96) else null
                    if (b != null) {
                        setImageViewBitmap(slots[i], b)
                        setViewVisibility(slots[i], View.VISIBLE)
                        // Tap → play this song on the live session, no app open.
                        if (idx >= 0) {
                            setOnClickPendingIntent(
                                slots[i], widgetAction(context, 200 + i, "playIndex", idx)
                            )
                        }
                        anyNext = true
                    } else {
                        setViewVisibility(slots[i], View.GONE)
                    }
                }
                setViewVisibility(R.id.widget_strip, if (anyNext) View.VISIBLE else View.GONE)
            }
            appWidgetManager.updateAppWidget(widgetId, views)
        }
    }

    /** Decode the cover downsampled to ~240px — a RemoteViews bitmap is capped by
     *  the binder transaction size, so a full-res cover would silently fail. */
    private fun decodeArt(path: String, max: Int = 240): android.graphics.Bitmap? {
        return try {
            val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
            BitmapFactory.decodeFile(path, bounds)
            if (bounds.outWidth <= 0) return null
            var sample = 1
            while (bounds.outWidth / sample > max || bounds.outHeight / sample > max) sample *= 2
            BitmapFactory.decodeFile(path, BitmapFactory.Options().apply { inSampleSize = sample })
        } catch (e: Exception) {
            null
        }
    }

    /** A broadcast to [WidgetActionReceiver] that runs a like / play-this-song on
     *  the live session without opening the app. [req] keeps each button's
     *  PendingIntent distinct; [index] is the queue index for "playIndex", else -1. */
    private fun widgetAction(context: Context, req: Int, action: String, index: Int): PendingIntent {
        val intent = Intent(context, WidgetActionReceiver::class.java).apply {
            putExtra(WidgetActionReceiver.EXTRA_ACTION, action)
            if (index >= 0) putExtra(WidgetActionReceiver.EXTRA_INDEX, index)
        }
        val flags = PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        return PendingIntent.getBroadcast(context, req, intent, flags)
    }

    /** A media-button broadcast to audio_service's receiver — the same route the
     *  lock screen / headset use, so it controls the running playback. */
    private fun mediaButton(context: Context, keyCode: Int): PendingIntent {
        val intent = Intent(Intent.ACTION_MEDIA_BUTTON).apply {
            component = ComponentName(
                context.packageName, "com.ryanheise.audioservice.MediaButtonReceiver"
            )
            putExtra(Intent.EXTRA_KEY_EVENT, KeyEvent(KeyEvent.ACTION_DOWN, keyCode))
        }
        val flags = PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        return PendingIntent.getBroadcast(context, keyCode, intent, flags)
    }
}
