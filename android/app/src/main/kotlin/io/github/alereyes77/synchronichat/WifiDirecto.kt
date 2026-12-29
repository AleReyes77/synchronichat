package io.github.alereyes77.synchronichat

import android.annotation.SuppressLint
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.net.wifi.WpsInfo
import android.net.wifi.p2p.WifiP2pConfig
import android.net.wifi.p2p.WifiP2pInfo
import android.net.wifi.p2p.WifiP2pManager
import android.os.Build
import android.os.Looper

/**
 * Wi-Fi Direct: dos teléfonos crean una red Wi-Fi propia sin router. Aquí solo se forma el grupo;
 * una vez unidos, la clase RedLocal (en Dart) los descubre igual que en cualquier red Wi-Fi.
 */
@SuppressLint("MissingPermission") // La app comprueba los permisos antes de llamar aquí.
class WifiDirecto(private val contexto: Context, private val avisar: (Map<String, Any?>) -> Unit) {
    private val gestor = contexto.getSystemService(WifiP2pManager::class.java)
    private var canal: WifiP2pManager.Channel? = null
    private var receptor: BroadcastReceiver? = null

    fun iniciar(): String? {
        val g = gestor ?: return "Este teléfono no tiene Wi-Fi Direct"
        detener()
        val c = g.initialize(contexto, Looper.getMainLooper(), null) ?: return "Wi-Fi Direct no está disponible"
        canal = c
        val r = object : BroadcastReceiver() {
            override fun onReceive(ctx: Context, i: Intent) {
                when (i.action) {
                    WifiP2pManager.WIFI_P2P_PEERS_CHANGED_ACTION -> g.requestPeers(c) { lista ->
                        val vistos = lista.deviceList.map { mapOf("nombre" to it.deviceName, "direccion" to it.deviceAddress) }
                        avisar(mapOf("t" to "wfd", "e" to "vistos", "lista" to vistos))
                    }
                    WifiP2pManager.WIFI_P2P_CONNECTION_CHANGED_ACTION -> g.requestConnectionInfo(c, ::conexion)
                }
            }
        }
        val filtro = IntentFilter().apply {
            addAction(WifiP2pManager.WIFI_P2P_PEERS_CHANGED_ACTION)
            addAction(WifiP2pManager.WIFI_P2P_CONNECTION_CHANGED_ACTION)
        }
        if (Build.VERSION.SDK_INT >= 33) contexto.registerReceiver(r, filtro, Context.RECEIVER_NOT_EXPORTED)
        else contexto.registerReceiver(r, filtro)
        receptor = r
        g.discoverPeers(c, resultado("No se pudo buscar"))
        return null
    }

    private fun conexion(info: WifiP2pInfo?) {
        avisar(mapOf("t" to "wfd", "e" to if (info?.groupFormed == true) "unido" else "suelto"))
    }

    /** Pide unirse a otro teléfono. En el otro aparece un aviso que la persona debe aceptar. */
    fun conectar(direccion: String) {
        val c = canal ?: return
        val ajustes = WifiP2pConfig().apply {
            deviceAddress = direccion
            wps.setup = WpsInfo.PBC
        }
        gestor?.connect(c, ajustes, resultado("No se pudo conectar"))
    }

    fun detener() {
        receptor?.let { contexto.unregisterReceiver(it) }
        receptor = null
        canal?.let {
            gestor?.stopPeerDiscovery(it, null)
            gestor?.removeGroup(it, null)
            it.close()
        }
        canal = null
    }

    private fun resultado(fallo: String) = object : WifiP2pManager.ActionListener {
        override fun onSuccess() = Unit
        override fun onFailure(motivo: Int) = avisar(mapOf("t" to "wfd", "e" to "error", "texto" to "$fallo ($motivo)"))
    }
}
