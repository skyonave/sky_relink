package dev.skyonet.sky_relink

import android.content.Intent
import android.net.VpnService
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.service.quicksettings.Tile
import android.service.quicksettings.TileService

class RelinkVpnTile : TileService() {
    private val main = Handler(Looper.getMainLooper())
    private val refresh = Runnable { render() }
    private val changed: () -> Unit = { main.post(refresh) }

    override fun onStartListening() {
        super.onStartListening()
        RelinkVpnService.tileChanged = changed
        render()
    }

    override fun onStopListening() {
        RelinkVpnService.tileChanged = null
        main.removeCallbacks(refresh)
        super.onStopListening()
    }

    private fun render() {
        val tile = qsTile ?: return
        val phase = RelinkVpnService.status.phase
        val ready = VpnShortcutStore.exists(this) && VpnService.prepare(this) == null
        tile.state = when {
            phase in listOf("connected", "recovering") -> Tile.STATE_ACTIVE
            phase in listOf("starting", "stopping") || !ready -> Tile.STATE_UNAVAILABLE
            else -> Tile.STATE_INACTIVE
        }
        if (Build.VERSION.SDK_INT >= 29) {
            tile.subtitle = if (!ready && phase in listOf("idle", "error")) getString(R.string.tile_setup) else null
        }
        tile.updateTile()
    }

    override fun onClick() {
        super.onClick()
        try {
            when (RelinkVpnService.status.phase) {
                "connected", "recovering" -> startService(Intent(this, RelinkVpnService::class.java).setAction(RelinkVpnService.STOP))
                "idle", "error" -> RelinkVpnService.start(this, VpnShortcutStore.load(this), fromTile = true)
            }
        } catch (error: Exception) {
            android.util.Log.w("RelinkVPN", "Quick Settings: " + error.javaClass.simpleName)
        }
        render()
    }
}
