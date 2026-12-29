package io.github.alereyes77.synchronichat

import android.annotation.SuppressLint
import android.app.PendingIntent
import android.bluetooth.BluetoothManager
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.hardware.usb.UsbManager
import android.os.Build
import com.hoho.android.usbserial.driver.UsbSerialPort
import com.hoho.android.usbserial.driver.UsbSerialProber
import com.hoho.android.usbserial.util.SerialInputOutputManager
import io.flutter.plugin.common.MethodChannel
import java.io.IOException
import java.util.UUID
import java.util.concurrent.Executors
import kotlin.concurrent.thread

/** Cable (USB) o Bluetooth clásico hacia una radio LoRa externa. Solo mueve bytes: el protocolo está en Dart. */
@SuppressLint("MissingPermission")
class RadioSerie(private val contexto: Context, private val avisar: (Map<String, Any?>) -> Unit) {
    private val usb = contexto.getSystemService(UsbManager::class.java)
    private val escritor = Executors.newSingleThreadExecutor()
    private var escribir: ((ByteArray) -> Unit)? = null
    private var soltar: (() -> Unit)? = null

    /** Radios conectadas por USB y aparatos Bluetooth ya emparejados. */
    fun listar(): List<Map<String, String>> {
        val porUsb = UsbSerialProber.getDefaultProber().findAllDrivers(usb).map {
            mapOf("ruta" to "usb:${it.device.deviceName}", "nombre" to (it.device.productName ?: "Radio USB"))
        }
        val porBluetooth = try {
            contexto.getSystemService(BluetoothManager::class.java)?.adapter?.bondedDevices.orEmpty()
                .map { mapOf("ruta" to "bt:${it.address}", "nombre" to (it.name ?: it.address)) }
        } catch (_: SecurityException) {
            emptyList()
        }
        return porUsb + porBluetooth
    }

    fun abrir(ruta: String, r: MethodChannel.Result) {
        cerrar()
        if (ruta.startsWith("bt:")) abrirBluetooth(ruta.substring(3), r) else pedirUsb(ruta.substring(4), r)
    }

    /** Android pregunta a la persona si permite usar el aparato USB. */
    private fun pedirUsb(nombre: String, r: MethodChannel.Result) {
        val aparato = usb.deviceList[nombre] ?: return r.error("fallo", "La radio ya no está conectada", null)
        if (usb.hasPermission(aparato)) return abrirUsb(nombre, r)
        val receptor = object : BroadcastReceiver() {
            override fun onReceive(c: Context, i: Intent) {
                contexto.unregisterReceiver(this)
                if (usb.hasPermission(aparato)) abrirUsb(nombre, r)
                else r.error("permiso", "No diste permiso para usar la radio", null)
            }
        }
        val filtro = IntentFilter(ACCION)
        if (Build.VERSION.SDK_INT >= 33) contexto.registerReceiver(receptor, filtro, Context.RECEIVER_NOT_EXPORTED)
        else contexto.registerReceiver(receptor, filtro)
        val aviso = PendingIntent.getBroadcast(
            contexto, 0, Intent(ACCION).setPackage(contexto.packageName), PendingIntent.FLAG_IMMUTABLE
        )
        usb.requestPermission(aparato, aviso)
    }

    private fun abrirUsb(nombre: String, r: MethodChannel.Result) {
        try {
            val chip = UsbSerialProber.getDefaultProber().findAllDrivers(usb).first { it.device.deviceName == nombre }
            val puerto = chip.ports[0]
            puerto.open(usb.openDevice(chip.device))
            puerto.setParameters(115200, 8, UsbSerialPort.STOPBITS_1, UsbSerialPort.PARITY_NONE)
            val lector = SerialInputOutputManager(puerto, object : SerialInputOutputManager.Listener {
                override fun onNewData(datos: ByteArray) = llegaron(datos)
                override fun onRunError(e: Exception) = cerrar()
            })
            lector.start()
            escribir = { puerto.write(it, 2000) }
            soltar = { lector.stop(); puerto.close() }
            r.success(null)
        } catch (e: Exception) {
            r.error("fallo", "No se pudo abrir la radio: ${e.message}", null)
        }
    }

    private fun abrirBluetooth(direccion: String, r: MethodChannel.Result) {
        thread(name = "radio-bt") {
            try {
                val aparato = contexto.getSystemService(BluetoothManager::class.java).adapter.getRemoteDevice(direccion)
                val s = aparato.createRfcommSocketToServiceRecord(PUERTO_SERIE)
                s.connect()
                escribir = { s.outputStream.write(it) }
                soltar = { s.close() }
                responder { r.success(null) }
                val bufer = ByteArray(1024)
                while (true) {
                    val n = s.inputStream.read(bufer)
                    if (n < 0) break
                    llegaron(bufer.copyOf(n))
                }
                cerrar()
            } catch (e: Exception) {
                if (soltar == null) responder { r.error("fallo", "No se pudo abrir la radio: ${e.message}", null) }
                cerrar()
            }
        }
    }

    private fun responder(f: () -> Unit) = android.os.Handler(android.os.Looper.getMainLooper()).post(f)

    private fun llegaron(datos: ByteArray) = avisar(mapOf("t" to "radio", "e" to "datos", "datos" to datos))

    fun escribir(datos: ByteArray) {
        val f = escribir ?: return
        escritor.execute {
            try {
                f(datos)
            } catch (_: IOException) {
                cerrar()
            }
        }
    }

    @Synchronized
    fun cerrar() {
        val s = soltar ?: return
        soltar = null
        escribir = null
        try {
            s()
        } catch (_: Exception) {
            // La radio se desconectó antes.
        }
        avisar(mapOf("t" to "radio", "e" to "cerrada"))
    }

    private companion object {
        const val ACCION = "io.github.alereyes77.synchronichat.USB"
        val PUERTO_SERIE: UUID = UUID.fromString("00001101-0000-1000-8000-00805f9b34fb")
    }
}
