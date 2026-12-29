package io.github.alereyes77.synchronichat

import android.app.Application
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.dart.DartExecutor

/**
 * La aplicación. Guarda un único motor de Flutter que sigue vivo aunque se cierre la pantalla,
 * para que el teléfono pueda seguir retransmitiendo mensajes en segundo plano.
 */
class SynchroApp : Application() {
    private var motor: FlutterEngine? = null
    lateinit var puente: Puente
        private set

    fun motor(): FlutterEngine = motor ?: FlutterEngine(this).also {
        motor = it
        puente = Puente(this, it.dartExecutor.binaryMessenger)
        it.dartExecutor.executeDartEntrypoint(DartExecutor.DartEntrypoint.createDefault())
    }
}
