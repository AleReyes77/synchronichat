package io.github.alereyes77.synchronichat

import android.content.Context
import android.content.Intent
import android.os.Bundle
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine

/** La única pantalla nativa. Muestra Flutter y recibe las respuestas de permisos y archivos. */
class MainActivity : FlutterActivity() {
    private val puente get() = (application as SynchroApp).puente

    override fun provideFlutterEngine(context: Context): FlutterEngine = (application as SynchroApp).motor()

    // El motor pertenece a la aplicación: cerrar la pantalla no lo destruye.
    override fun shouldDestroyEngineWithHost(): Boolean = false

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        puente.actividad = this
    }

    override fun onDestroy() {
        if (puente.actividad === this) puente.actividad = null
        super.onDestroy()
    }

    override fun onRequestPermissionsResult(codigo: Int, permisos: Array<String>, resultados: IntArray) {
        super.onRequestPermissionsResult(codigo, permisos, resultados)
        if (codigo == Sistema.PEDIDO_PERMISOS) puente.sistema.respondieronPermisos()
    }

    @Deprecated("Se usa por compatibilidad con Android 10")
    override fun onActivityResult(codigo: Int, resultado: Int, datos: Intent?) {
        @Suppress("DEPRECATION")
        super.onActivityResult(codigo, resultado, datos)
        puente.sistema.respondieronArchivo(codigo, if (resultado == RESULT_OK) datos?.data else null)
    }
}
