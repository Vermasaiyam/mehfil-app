package ai.mehfil.mehfil_app

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.widget.RemoteViews
import es.antonborri.home_widget.HomeWidgetLaunchIntent

/**
 * The home-screen PLAYLISTS widget — a scrollable list of the library (Liked
 * Songs, then Mixes, then the rest), each row tappable to play it. The rows come
 * from [MehfilPlaylistsFactory] (fed the JSON Flutter saves via home_widget); a
 * row tap launches the app with `mehfil://widget/play?t=<id>`, which the running
 * player handles — the widget cannot make sound itself.
 */
class MehfilPlaylistsProvider : AppWidgetProvider() {
    override fun onUpdate(
        context: Context,
        appWidgetManager: AppWidgetManager,
        appWidgetIds: IntArray
    ) {
        for (widgetId in appWidgetIds) {
            val views = RemoteViews(context.packageName, R.layout.mehfil_playlists_widget)

            // The list's data source. A UNIQUE data uri per widget id, so Android
            // keeps a separate factory per placed widget.
            val serviceIntent = Intent(context, MehfilPlaylistsService::class.java)
            serviceIntent.data = Uri.parse(serviceIntent.toUri(Intent.URI_INTENT_SCHEME))
            views.setRemoteAdapter(R.id.widget_list, serviceIntent)
            views.setEmptyView(R.id.widget_list, R.id.widget_empty)

            // One template for every row tap; each row fills in its own play uri
            // (see the factory). MUTABLE so the fill-in's data can be merged in.
            val template = Intent(context, MainActivity::class.java).apply {
                action = HomeWidgetLaunchIntent.HOME_WIDGET_LAUNCH_ACTION
            }
            var flags = PendingIntent.FLAG_UPDATE_CURRENT
            flags = flags or PendingIntent.FLAG_MUTABLE
            views.setPendingIntentTemplate(
                R.id.widget_list,
                PendingIntent.getActivity(context, 0, template, flags)
            )

            // Tapping the header opens the app.
            views.setOnClickPendingIntent(
                R.id.widget_header,
                HomeWidgetLaunchIntent.getActivity(context, MainActivity::class.java)
            )

            appWidgetManager.updateAppWidget(widgetId, views)
        }
        // Data may have changed (Flutter just pushed a new list) — reload the rows.
        appWidgetManager.notifyAppWidgetViewDataChanged(appWidgetIds, R.id.widget_list)
    }
}
