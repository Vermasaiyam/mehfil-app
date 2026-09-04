package ai.mehfil.mehfil_app

import android.content.BroadcastReceiver
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.support.v4.media.MediaBrowserCompat
import android.support.v4.media.session.MediaControllerCompat

/**
 * Runs a now-playing widget button on the LIVE player WITHOUT opening the app.
 *
 * The transport buttons (prev/pause/next) already do this by broadcasting media
 * keys to audio_service's MediaButtonReceiver. Like and "play this upcoming song"
 * aren't media keys, so this connects a MediaController to the same running
 * MediaSession (audio_service's MediaBrowserService) and sends:
 *   - like       → the session's "like" custom action (the exact one the
 *                  notification's heart uses → the app's toggleLikeCurrent)
 *   - playIndex  → skipToQueueItem(index) → the handler's playAt(index)
 *
 * So the widget stays a widget: nothing here launches an Activity.
 */
class WidgetActionReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val action = intent.getStringExtra(EXTRA_ACTION) ?: return
        val index = intent.getIntExtra(EXTRA_INDEX, -1)
        val app = context.applicationContext
        // Connecting is async; keep the broadcast alive until it lands.
        val pending = goAsync()
        var browser: MediaBrowserCompat? = null

        fun done() {
            try {
                browser?.disconnect()
            } catch (_: Exception) {
            }
            pending.finish()
        }

        val callback = object : MediaBrowserCompat.ConnectionCallback() {
            override fun onConnected() {
                try {
                    val controller = MediaControllerCompat(app, browser!!.sessionToken)
                    when (action) {
                        "like" -> controller.transportControls.sendCustomAction("like", null)
                        "playIndex" ->
                            if (index >= 0) controller.transportControls.skipToQueueItem(index.toLong())
                    }
                } catch (_: Exception) {
                } finally {
                    done()
                }
            }

            override fun onConnectionFailed() = done()
        }

        browser = MediaBrowserCompat(
            app,
            ComponentName(app, "com.ryanheise.audioservice.AudioService"),
            callback,
            null,
        )
        try {
            browser.connect()
        } catch (e: Exception) {
            done()
        }
    }

    companion object {
        const val EXTRA_ACTION = "mehfil.action"
        const val EXTRA_INDEX = "mehfil.index"
    }
}
