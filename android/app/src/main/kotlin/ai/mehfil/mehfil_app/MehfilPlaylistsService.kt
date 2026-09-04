package ai.mehfil.mehfil_app

import android.content.Intent
import android.widget.RemoteViewsService

/** Hosts the factory that builds the playlists widget's list rows. */
class MehfilPlaylistsService : RemoteViewsService() {
    override fun onGetViewFactory(intent: Intent): RemoteViewsFactory =
        MehfilPlaylistsFactory(applicationContext)
}
