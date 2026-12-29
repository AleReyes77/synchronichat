package io.github.alereyes77.synchronichat

import android.app.Activity
import android.content.Context
import android.os.Handler
import android.os.Looper
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/** Comunica Flutter (Dart) con las funciones propias de Android (Kotlin). */
class Puente(private val contexto: Context, mensajero: BinaryMessenger) :
    MethodChannel.MethodCallHandler, EventChannel.StreamHandler {

    var actividad: Activity? = null
    private val principal = Handler(Looper.getMainLooper())
    private var salida: EventChannel.EventSink? = null

    private val boveda = Boveda(contexto)
    private val bluetooth = BluetoothMesh(contexto, ::avisar)
    private val wifi = WifiDirecto(contexto, ::avisar)
    private val radio = RadioSerie(contexto, ::avisar)
    val sistema = Sistema(contexto, this)

    init {
        MethodChannel(mensajero, "synchronichat/sistema").setMethodCallHandler(this)
        EventChannel(mensajero, "synchronichat/eventos").setStreamHandler(this)
    }

    /** Manda un evento a Dart. Flutter exige hacerlo desde el hilo principal. */
    fun avisar(evento: Map<String, Any?>) {
        principal.post { salida?.success(evento) }
    }

    override fun onListen(argumentos: Any?, eventos: EventChannel.EventSink?) {
        salida = eventos
    }

    override fun onCancel(argumentos: Any?) {
        salida = null
    }

    override fun onMethodCall(c: MethodCall, r: MethodChannel.Result) {
        try {
            when (c.method) {
                "boveda.clave" -> r.success(boveda.clave())
                "boveda.destruir" -> { boveda.destruir(); r.success(null) }

                "ble.iniciar" -> r.success(bluetooth.iniciar(c.argument("id")!!, c.argument("modo")!!))
                "ble.detener" -> { bluetooth.detener(); r.success(null) }
                "ble.enviar" -> { bluetooth.enviar(c.argument("con")!!, c.argument("datos")!!); r.success(null) }
                "ble.identificar" -> { bluetooth.identificar(c.argument("con")!!, c.argument("id")!!); r.success(null) }
                "ble.cerrar" -> { bluetooth.cerrar(c.argument("con")!!); r.success(null) }

                "wfd.iniciar" -> r.success(wifi.iniciar())
                "wfd.conectar" -> { wifi.conectar(c.argument("direccion")!!); r.success(null) }
                "wfd.detener" -> { wifi.detener(); r.success(null) }

                "radio.listar" -> r.success(radio.listar())
                "radio.abrir" -> radio.abrir(c.argument("ruta")!!, r)
                "radio.escribir" -> { radio.escribir(c.argument("datos")!!); r.success(null) }
                "radio.cerrar" -> { radio.cerrar(); r.success(null) }

                else -> if (!sistema.atender(c, r)) r.notImplemented()
            }
        } catch (e: SecurityException) {
            r.error("permiso", "Falta un permiso de Android", null)
        } catch (e: Exception) {
            r.error("fallo", e.message ?: e.javaClass.simpleName, null)
        }
    }
}
