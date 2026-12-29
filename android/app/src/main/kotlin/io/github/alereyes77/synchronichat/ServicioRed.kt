package io.github.alereyes77.synchronichat

import android.Manifest
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.content.pm.ServiceInfo
import android.os.IBinder
import android.os.PowerManager

/**
 * Servicio visible: mantiene viva la red mientras la app está en segundo plano.
 * Android obliga a mostrar un aviso fijo, así la persona siempre sabe que está encendida.
 */
class ServicioRed : Service() {
    private var despierto: PowerManager.WakeLock? = null

    override fun onBind(i: Intent?): IBinder? = null

    override fun onCreate() {
        super.onCreate()
        (application as SynchroApp).motor()
    }

    override fun onStartCommand(i: Intent?, marcas: Int, id: Int): Int {
        val conUbicacion = i?.getBooleanExtra(UBICACION, false) == true &&
            checkSelfPermission(Manifest.permission.ACCESS_FINE_LOCATION) == PackageManager.PERMISSION_GRANTED
        val tipo = ServiceInfo.FOREGROUND_SERVICE_TYPE_CONNECTED_DEVICE or
            (if (conUbicacion) ServiceInfo.FOREGROUND_SERVICE_TYPE_LOCATION else 0)
        startForeground(1, aviso(this, "red", "Red activa", "Buscando dispositivos cercanos"), tipo)
        if (i?.getBooleanExtra(DESPIERTO, false) == true) mantenerDespierto() else soltar()
        return START_STICKY
    }

    @Suppress("WakelockTimeout") // Lo suelta la app al cambiar de modo o al apagar la red.
    private fun mantenerDespierto() {
        if (despierto != null) return
        despierto = getSystemService(PowerManager::class.java)
            .newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "synchronichat:red").apply { acquire() }
    }

    private fun soltar() {
        despierto?.release()
        despierto = null
    }

    override fun onDestroy() {
        soltar()
        super.onDestroy()
    }

    companion object {
        private const val DESPIERTO = "despierto"
        private const val UBICACION = "ubicacion"

        fun iniciar(c: Context, despierto: Boolean, ubicacion: Boolean) {
            c.startForegroundService(Intent(c, ServicioRed::class.java).putExtra(DESPIERTO, despierto).putExtra(UBICACION, ubicacion))
        }

        fun detener(c: Context) {
            c.stopService(Intent(c, ServicioRed::class.java))
        }

        /** El aviso no dice quién escribe ni qué: la pantalla bloqueada la puede ver cualquiera. */
        fun avisarMensaje(c: Context, sos: Boolean) {
            val n = if (sos) aviso(c, "sos", "Alerta SOS", "Alguien cerca pide ayuda. Toca para ver.")
            else aviso(c, "mensajes", "Synchronichat", "Tienes un mensaje nuevo")
            c.getSystemService(NotificationManager::class.java).notify(if (sos) 3 else 2, n)
        }

        private fun aviso(c: Context, canal: String, titulo: String, texto: String): Notification {
            val importancia = when (canal) {
                "red" -> NotificationManager.IMPORTANCE_LOW
                else -> NotificationManager.IMPORTANCE_HIGH
            }
            val nombre = when (canal) {
                "red" -> "Estado de la red"
                "sos" -> "Emergencias"
                else -> "Mensajes"
            }
            c.getSystemService(NotificationManager::class.java)
                .createNotificationChannel(NotificationChannel(canal, nombre, importancia))
            val abrir = PendingIntent.getActivity(
                c, 0, Intent(c, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP), PendingIntent.FLAG_IMMUTABLE
            )
            return Notification.Builder(c, canal)
                .setSmallIcon(R.drawable.ic_aviso)
                .setContentTitle(titulo)
                .setContentText(texto)
                .setContentIntent(abrir)
                .setOngoing(canal == "red")
                .setAutoCancel(canal != "red")
                .build()
        }
    }
}
