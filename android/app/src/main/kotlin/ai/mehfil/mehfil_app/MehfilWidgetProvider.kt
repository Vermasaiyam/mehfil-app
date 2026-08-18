package ai.mehfil.mehfil_app

import android.appwidget.AppWidgetManager
import android.content.Context
import android.content.SharedPreferences
import android.view.View
import android.widget.RemoteViews
import es.antonborri.home_widget.HomeWidgetLaunchIntent
import es.antonborri.home_widget.HomeWidgetProvider

/** The home-screen "now playing" widget. Reads the data Flutter saved via
 *  home_widget and renders title + artist; tapping it opens the app. */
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

                setTextViewText(R.id.widget_title, title)
                setTextViewText(R.id.widget_artist, artist)
                setViewVisibility(R.id.widget_artist, if (artist.isEmpty()) View.GONE else View.VISIBLE)
                setViewVisibility(R.id.widget_dot, if (playing) View.VISIBLE else View.GONE)

                val pendingIntent =
                    HomeWidgetLaunchIntent.getActivity(context, MainActivity::class.java)
                setOnClickPendingIntent(R.id.widget_root, pendingIntent)
            }
            appWidgetManager.updateAppWidget(widgetId, views)
        }
    }
}
