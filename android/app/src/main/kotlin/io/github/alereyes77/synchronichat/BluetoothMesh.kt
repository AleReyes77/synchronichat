package io.github.alereyes77.synchronichat

import android.annotation.SuppressLint
import android.bluetooth.BluetoothAdapter
import android.bluetooth.BluetoothDevice
import android.bluetooth.BluetoothManager
import android.bluetooth.BluetoothServerSocket
import android.bluetooth.BluetoothSocket
import android.bluetooth.le.AdvertiseCallback
import android.bluetooth.le.AdvertiseData
import android.bluetooth.le.AdvertiseSettings
import android.bluetooth.le.ScanCallback
import android.bluetooth.le.ScanFilter
import android.bluetooth.le.ScanResult
import android.bluetooth.le.ScanSettings
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.location.LocationManager
import android.os.Build
import android.os.Handler
import android.os.HandlerThread
import android.os.ParcelUuid
import android.os.SystemClock
import java.io.IOException
import java.util.UUID
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.LinkedBlockingQueue
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicInteger
import kotlin.concurrent.thread

/**
 * Red por Bluetooth de bajo consumo. Cada teléfono hace tres cosas a la vez:
 * se anuncia, busca a otros que se anuncian y acepta conexiones. Los datos van por canales L2CAP,
 * que se comportan como un cable: lo que entra por un lado sale en orden por el otro.
 */
@SuppressLint("MissingPermission") // La app comprueba los permisos antes de llamar aquí.
class BluetoothMesh(private val contexto: Context, private val avisar: (Map<String, Any?>) -> Unit) {
    private class Conexion(val socket: BluetoothSocket, @Volatile var direccion: String) {
        val cola = LinkedBlockingQueue<ByteArray>(256)
        @Volatile var viva = true
    }

    private val adaptador get() = contexto.getSystemService(BluetoothManager::class.java)?.adapter
    private val conexiones = ConcurrentHashMap<Int, Conexion>()
    private val siguiente = AtomicInteger(1)
    private val intentos = ConcurrentHashMap<String, Long>()
    private val primeraVez = ConcurrentHashMap<String, Long>()
    private var servidor: BluetoothServerSocket? = null
    private var hilo: HandlerThread? = null
    private var miId = ByteArray(0)
    private var modo = 1
    @Volatile private var encendido = false
    @Volatile private var conectando = false

    /** La persona puede apagar y encender el Bluetooth en cualquier momento, por ejemplo con el modo avión. */
    private val alCambiar = object : BroadcastReceiver() {
        override fun onReceive(c: Context, i: Intent) {
            when (i.getIntExtra(BluetoothAdapter.EXTRA_STATE, -1)) {
                BluetoothAdapter.STATE_ON -> avisar(mapOf("t" to "ble", "e" to "disponible"))
                BluetoothAdapter.STATE_TURNING_OFF, BluetoothAdapter.STATE_OFF -> {
                    detener()
                    avisar(mapOf("t" to "ble", "e" to "apagado"))
                }
            }
        }
    }

    init {
        // Este aviso solo puede mandarlo Android. Se marca como exportado para recibirlo en todas las versiones.
        val filtro = IntentFilter(BluetoothAdapter.ACTION_STATE_CHANGED)
        if (Build.VERSION.SDK_INT >= 33) contexto.registerReceiver(alCambiar, filtro, Context.RECEIVER_EXPORTED)
        else contexto.registerReceiver(alCambiar, filtro)
    }

    /** Android 10 y 11 no dejan buscar por Bluetooth con la ubicación apagada, y no avisan. */
    private fun faltaUbicacion() = Build.VERSION.SDK_INT < 31 &&
        contexto.getSystemService(LocationManager::class.java)?.isLocationEnabled == false

    /** Devuelve null si todo salió bien, o el motivo por el que no se pudo encender. */
    fun iniciar(id: ByteArray, modoEnergia: Int): String? {
        if (encendido && id.contentEquals(miId)) {
            // Ya funciona: solo cambia el ritmo, sin cortar las conexiones abiertas.
            if (modoEnergia != modo) {
                callar()
                modo = modoEnergia
                emitir()
            }
            return null
        }
        detener()
        val a = adaptador ?: return "Este teléfono no tiene Bluetooth"
        if (!a.isEnabled) return "El Bluetooth está apagado"
        if (faltaUbicacion()) return "Enciende la ubicación: Android la exige para buscar por Bluetooth"
        if (a.bluetoothLeAdvertiser == null) return "Este teléfono no puede anunciarse por Bluetooth"
        miId = id
        modo = modoEnergia
        encendido = true
        val s = a.listenUsingInsecureL2capChannel().also { servidor = it }
        thread(name = "ble-aceptar") { aceptar(s) }
        emitir()
        return null
    }

    /** Empieza a anunciarse y a buscar. */
    private fun emitir() {
        val s = servidor ?: return
        adaptador?.bluetoothLeAdvertiser?.startAdvertising(ajustesAnuncio(), anuncio(), respuesta(s.psm, miId), alAnunciar)
        hilo = HandlerThread("ble-buscar").apply { start() }
        buscar()
    }

    /** Deja de anunciarse y de buscar. Las conexiones abiertas siguen. */
    private fun callar() {
        try {
            adaptador?.bluetoothLeAdvertiser?.stopAdvertising(alAnunciar)
            adaptador?.bluetoothLeScanner?.stopScan(alEncontrar)
        } catch (_: Exception) {
            // Si el Bluetooth ya se apagó no hay nada que detener.
        }
        hilo?.quitSafely()
        hilo = null
    }

    fun detener() {
        encendido = false
        callar()
        servidor?.close()
        servidor = null
        conexiones.keys.toList().forEach(::cerrar)
        intentos.clear()
        primeraVez.clear()
    }

    // ---------- Anunciarse ----------

    private fun ajustesAnuncio() = AdvertiseSettings.Builder()
        .setAdvertiseMode(if (modo == 0) AdvertiseSettings.ADVERTISE_MODE_LOW_POWER else AdvertiseSettings.ADVERTISE_MODE_BALANCED)
        .setTxPowerLevel(if (modo == 2) AdvertiseSettings.ADVERTISE_TX_POWER_HIGH else AdvertiseSettings.ADVERTISE_TX_POWER_MEDIUM)
        .setConnectable(true)
        .build()

    /** El anuncio solo lleva el identificador del servicio: ni el nombre del teléfono ni el de la persona. */
    private fun anuncio() = AdvertiseData.Builder().addServiceUuid(SERVICIO).setIncludeDeviceName(false).build()

    /** Segunda parte del anuncio: el número de canal (2 bytes) y el identificador temporal (8 bytes). */
    private fun respuesta(psm: Int, id: ByteArray) = AdvertiseData.Builder()
        .addServiceData(SERVICIO, byteArrayOf((psm shr 8).toByte(), psm.toByte()) + id)
        .setIncludeDeviceName(false)
        .build()

    private val alAnunciar = object : AdvertiseCallback() {
        override fun onStartFailure(codigo: Int) = avisar(mapOf("t" to "ble", "e" to "error", "texto" to "No se pudo anunciar ($codigo)"))
    }

    // ---------- Buscar ----------

    /** En ahorro busca 8 segundos y descansa 40. En los otros modos busca siempre. */
    private fun buscar() {
        val h = Handler(hilo?.looper ?: return)
        val lector = adaptador?.bluetoothLeScanner ?: return
        val filtro = listOf(ScanFilter.Builder().setServiceUuid(SERVICIO).build())
        val fuerza = when (modo) {
            0 -> ScanSettings.SCAN_MODE_LOW_POWER
            1 -> ScanSettings.SCAN_MODE_BALANCED
            else -> ScanSettings.SCAN_MODE_LOW_LATENCY
        }
        lector.startScan(filtro, ScanSettings.Builder().setScanMode(fuerza).build(), alEncontrar)
        // Android detiene en silencio las búsquedas muy largas: se reinicia cada 10 minutos.
        val turno = if (modo == 0) 8_000L else 600_000L
        h.postDelayed({
            if (!encendido) return@postDelayed
            try {
                lector.stopScan(alEncontrar)
            } catch (_: Exception) {
                return@postDelayed
            }
            h.postDelayed({ if (encendido) buscar() }, if (modo == 0) 40_000L else 1_000L)
        }, turno)
    }

    private val alEncontrar = object : ScanCallback() {
        override fun onScanResult(tipo: Int, r: ScanResult) {
            val datos = r.scanRecord?.getServiceData(SERVICIO) ?: return
            if (datos.size != 10) return
            val psm = (datos[0].toInt() and 0xff shl 8) or (datos[1].toInt() and 0xff)
            quizasConectar(r.device, psm, datos.copyOfRange(2, 10))
        }

        override fun onScanFailed(codigo: Int) = avisar(mapOf("t" to "ble", "e" to "error", "texto" to "No se pudo buscar ($codigo)"))
    }

    private fun quizasConectar(d: BluetoothDevice, psm: Int, suId: ByteArray) {
        val ahora = SystemClock.elapsedRealtime()
        val clave = hex(suId)
        if (!encendido || conectando || conexiones.size >= MAXIMO) return
        if (conexiones.values.any { it.direccion == d.address || it.direccion == clave }) return
        // Para no llamarse los dos a la vez, llama el de identificador menor; el otro espera 15 segundos.
        val visto = primeraVez.putIfAbsent(clave, ahora) ?: ahora
        if (hex(miId) > clave && ahora - visto < 15_000) return
        if (ahora - (intentos[clave] ?: -60_000L) < 30_000) return
        intentos[clave] = ahora
        conectando = true
        thread(name = "ble-conectar") {
            try {
                val s = d.createInsecureL2capChannel(psm)
                s.connect()
                atender(s, clave)
            } catch (_: IOException) {
                // El otro teléfono se alejó o está ocupado: se reintenta en 30 segundos.
            } catch (_: SecurityException) {
                avisar(mapOf("t" to "ble", "e" to "error", "texto" to "Falta el permiso de Bluetooth"))
            } finally {
                conectando = false
            }
        }
    }

    // ---------- Conexiones ----------

    private fun aceptar(s: BluetoothServerSocket) {
        while (encendido) {
            val c = try {
                s.accept()
            } catch (_: IOException) {
                break
            }
            if (conexiones.size >= MAXIMO) c.close() else atender(c, c.remoteDevice.address)
        }
    }

    /** Dos hilos por conexión: uno lee lo que llega y otro escribe lo que está en la cola. */
    private fun atender(s: BluetoothSocket, direccion: String) {
        val n = siguiente.getAndIncrement()
        val c = Conexion(s, direccion)
        conexiones[n] = c
        avisar(mapOf("t" to "ble", "e" to "abierta", "con" to n))
        thread(name = "ble-leer-$n") {
            val bufer = ByteArray(8192)
            try {
                while (c.viva) {
                    val leidos = s.inputStream.read(bufer)
                    if (leidos < 0) break
                    avisar(mapOf("t" to "ble", "e" to "datos", "con" to n, "datos" to bufer.copyOf(leidos)))
                }
            } catch (_: IOException) {
                // Conexión perdida.
            }
            cerrar(n)
        }
        thread(name = "ble-escribir-$n") {
            try {
                while (c.viva) c.cola.poll(1, TimeUnit.SECONDS)?.let { s.outputStream.write(it) }
            } catch (_: IOException) {
                cerrar(n)
            }
        }
    }

    /** Dart ya sabe quién está al otro lado: se anota para no abrir una segunda conexión con el mismo teléfono. */
    fun identificar(n: Int, id: String) {
        conexiones[n]?.direccion = id
    }

    fun enviar(n: Int, datos: ByteArray) {
        // Si la cola se llena, el otro lado no está leyendo: se corta para no gastar memoria.
        if (conexiones[n]?.cola?.offer(datos) == false) cerrar(n)
    }

    fun cerrar(n: Int) {
        val c = conexiones.remove(n) ?: return
        c.viva = false
        try {
            c.socket.close()
        } catch (_: IOException) {
            // Ya estaba cerrada.
        }
        avisar(mapOf("t" to "ble", "e" to "cerrada", "con" to n))
    }

    private fun hex(b: ByteArray) = b.joinToString("") { "%02x".format(it) }

    private companion object {
        /** Identificador del servicio: así los teléfonos con Synchronichat se reconocen entre sí. */
        val SERVICIO = ParcelUuid(UUID.fromString("7a1e5c40-53d1-4c8e-9b7a-53594e434852"))
        const val MAXIMO = 7
    }
}
