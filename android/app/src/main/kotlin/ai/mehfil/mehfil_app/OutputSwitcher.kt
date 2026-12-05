package ai.mehfil.mehfil_app

import android.app.Activity
import android.content.Context
import android.content.Intent
import android.media.MediaRouter2
import android.os.Build
import android.os.Bundle
import android.provider.Settings

/**
 * "Play on…" — the phone's own audio-output picker (speaker, Bluetooth, wired).
 *
 * The system owns the real routing, so this only asks it to show its switcher:
 *   1. Android 14+: MediaRouter2.showSystemOutputSwitcher() (the official call)
 *   2. older: the Settings media-output panel for this app's session
 *   3. last resort: the volume panel (Android 10+), then Bluetooth settings.
 * Returns whether any of them opened.
 */
object OutputSwitcher {
    fun show(context: Context): Boolean {
        if (Build.VERSION.SDK_INT >= 34) {
            try {
                if (MediaRouter2.getInstance(context).showSystemOutputSwitcher()) return true
            } catch (_: Exception) {
            }
        }
        val tries = mutableListOf(
            Intent("com.android.settings.panel.action.MEDIA_OUTPUT")
                .putExtra("com.android.settings.panel.extra.PACKAGE_NAME", context.packageName)
        )
        if (Build.VERSION.SDK_INT >= 29) tries.add(Intent(Settings.Panel.ACTION_VOLUME))
        tries.add(Intent(Settings.ACTION_BLUETOOTH_SETTINGS))
        for (i in tries) {
            try {
                i.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                context.startActivity(i)
                return true
            } catch (_: Exception) {
            }
        }
        return false
    }
}

/**
 * Opened by the widget's output button: a see-through activity whose only job is
 * to ask for the switcher from the foreground (a widget cannot call it itself),
 * then close — the person never sees or lands in the app.
 */
class OutputSwitcherActivity : Activity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        OutputSwitcher.show(this)
        finish()
    }
}
