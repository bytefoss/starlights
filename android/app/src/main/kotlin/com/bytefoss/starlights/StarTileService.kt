package com.bytefoss.starlights

import android.os.Build
import android.service.quicksettings.Tile
import android.service.quicksettings.TileService
import kotlin.concurrent.thread
import org.json.JSONObject

/** The quick-settings tile: shows whether the star is on, and a tap switches it. */
class StarTileService : TileService() {
    override fun onStartListening() {
        thread { showState(StarRemote.sendState(this, JSONObject())) }
    }

    override fun onClick() {
        thread { showState(StarRemote.sendState(this, JSONObject().put("on", "t"))) } // "t" toggles
    }

    private fun showState(isOn: Boolean?) {
        val tile = qsTile ?: return // the panel was closed while the star answered
        tile.label = StarRemote.readStarName(this)
        // a star that did not answer stays tappable, to try again
        tile.state = if (isOn == true) Tile.STATE_ACTIVE else Tile.STATE_INACTIVE
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) tile.subtitle = if (isOn == null) "No answer" else null
        tile.updateTile()
    }
}
