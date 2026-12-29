package io.github.alereyes77.synchronichat

import android.Manifest
import android.annotation.SuppressLint
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.graphics.ImageDecoder
import android.hardware.biometrics.BiometricManager
import android.hardware.biometrics.BiometricPrompt
import android.location.Location
import android.location.LocationManager
import android.media.MediaDataSource
import android.media.MediaPlayer
import android.media.MediaRecorder
import android.net.Uri
import android.net.wifi.WifiManager
import android.os.BatteryManager
import android.os.Build
import android.os.CancellationSignal
import android.os.Handler
import android.os.Looper
import android.provider.OpenableColumns
import android.view.WindowManager
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.IOException
import java.util.concurrent.atomic.AtomicBoolean
import kotlin.concurrent.thread

/** Funciones del teléfono: permisos, GPS, voz, archivos, bloqueo de la app, avisos y batería. */
class Sistema(private val contexto: Context, private val puente: Puente) {
    private val principal = Handler(Looper.getMainLooper())
    private var esperaPermisos: Pair<Array<String>, MethodChannel.Result>? = null
    private var esperaArchivo: Pair<Int, MethodChannel.Result>? = null
    private var porGuardar: ByteArray? = null
    private var grabadora: MediaRecorder? = null
    private var reproductor: MediaPlayer? = null
    private val candadoWifi by lazy {
        contexto.getSystemService(WifiManager::class.java).createMulticastLock("synchronichat").apply { setReferenceCounted(false) }
    }

    /** Devuelve false si el pedido no es de esta clase. */
    fun atender(c: MethodCall, r: MethodChannel.Result): Boolean {
        when (c.method) {
            "permisos.pedir" -> pedirPermisos(c.argument("grupo")!!, r)
            "gps.actual" -> gps(r)
            "voz.grabar" -> { grabar(); r.success(null) }
            "voz.parar" -> r.success(pararGrabacion())
            "voz.reproducir" -> { reproducir(c.argument("datos")!!); r.success(null) }
            "archivo.elegir" -> elegirArchivo(ELEGIR, r)
            "archivo.mapa" -> elegirArchivo(MAPA, r)
            "archivo.guardar" -> guardarArchivo(c.argument("nombre")!!, c.argument("datos")!!, r)
            "bloqueo.pedir" -> pedirBloqueo(r)
            "pantalla.segura" -> { pantallaSegura(c.argument("si")!!); r.success(null) }
            "servicio.iniciar" -> { ServicioRed.iniciar(contexto, c.argument("despierto")!!, c.argument("ubicacion")!!); r.success(null) }
            "servicio.detener" -> { ServicioRed.detener(contexto); r.success(null) }
            "aviso.mostrar" -> { ServicioRed.avisarMensaje(contexto, c.argument("sos")!!); r.success(null) }
            "wifi.escuchar" -> { if (c.argument<Boolean>("si")!!) candadoWifi.acquire() else candadoWifi.release(); r.success(null) }
            "bateria.nivel" -> r.success(contexto.getSystemService(BatteryManager::class.java).getIntProperty(BatteryManager.BATTERY_PROPERTY_CAPACITY))
            "carpeta" -> r.success(contexto.filesDir.absolutePath)
            else -> return false
        }
        return true
    }

    // ---------- Permisos ----------

    /** Cada función pide solo lo que necesita y en el momento de usarla. */
    private fun permisosDe(grupo: String): Array<String> = when (grupo) {
        "cerca" -> when {
            Build.VERSION.SDK_INT >= 31 -> arrayOf(Manifest.permission.BLUETOOTH_SCAN, Manifest.permission.BLUETOOTH_CONNECT, Manifest.permission.BLUETOOTH_ADVERTISE)
            else -> arrayOf(Manifest.permission.ACCESS_FINE_LOCATION)
        }
        "wifi" -> if (Build.VERSION.SDK_INT >= 33) arrayOf(Manifest.permission.NEARBY_WIFI_DEVICES) else arrayOf(Manifest.permission.ACCESS_FINE_LOCATION)
        "avisos" -> if (Build.VERSION.SDK_INT >= 33) arrayOf(Manifest.permission.POST_NOTIFICATIONS) else emptyArray()
        "gps" -> arrayOf(Manifest.permission.ACCESS_FINE_LOCATION, Manifest.permission.ACCESS_COARSE_LOCATION)
        "voz" -> arrayOf(Manifest.permission.RECORD_AUDIO)
        else -> emptyArray()
    }

    private fun tiene(permisos: Array<String>) = permisos.all { contexto.checkSelfPermission(it) == PackageManager.PERMISSION_GRANTED }

    private fun pedirPermisos(grupo: String, r: MethodChannel.Result) {
        val lista = permisosDe(grupo)
        val actividad = puente.actividad
        if (tiene(lista)) return r.success(true)
        if (actividad == null || esperaPermisos != null) return r.success(false)
        esperaPermisos = lista to r
        actividad.requestPermissions(lista, PEDIDO_PERMISOS)
    }

    fun respondieronPermisos() {
        val (lista, r) = esperaPermisos ?: return
        esperaPermisos = null
        r.success(tiene(lista))
    }

    // ---------- GPS ----------

    /** Una sola lectura. El GPS recibe señal de satélites: no necesita Internet. */
    @SuppressLint("MissingPermission")
    private fun gps(r: MethodChannel.Result) {
        if (contexto.checkSelfPermission(Manifest.permission.ACCESS_FINE_LOCATION) != PackageManager.PERMISSION_GRANTED) return r.success(null)
        val g = contexto.getSystemService(LocationManager::class.java)
        val fuentes = listOf(LocationManager.GPS_PROVIDER, LocationManager.NETWORK_PROVIDER).filter { g.isProviderEnabled(it) }
        val ya = AtomicBoolean(false)
        val cancelar = CancellationSignal()
        fun responder(l: Location?) {
            if (!ya.compareAndSet(false, true)) return
            cancelar.cancel()
            val mejor = l ?: g.allProviders.mapNotNull { g.getLastKnownLocation(it) }.maxByOrNull { it.time }
            principal.post { r.success(mejor?.let { mapOf("lat" to it.latitude, "lon" to it.longitude, "precision" to it.accuracy.toDouble()) }) }
        }
        if (fuentes.isEmpty()) return responder(null)
        for (f in fuentes) {
            if (Build.VERSION.SDK_INT >= 30) g.getCurrentLocation(f, cancelar, contexto.mainExecutor) { if (it != null) responder(it) }
            else @Suppress("DEPRECATION") g.requestSingleUpdate(f, { responder(it) }, Looper.getMainLooper())
        }
        // Bajo techo el GPS puede no fijar: a los 20 segundos se usa la última posición conocida.
        principal.postDelayed({ responder(null) }, 20_000)
    }

    // ---------- Notas de voz ----------

    private val archivoVoz get() = File(contexto.cacheDir, "voz.amr")

    /** AMR a 5,9 kbit/s: unos 800 bytes por segundo, para que quepa por Bluetooth sin esperar. */
    private fun grabar() {
        pararGrabacion()
        @Suppress("DEPRECATION")
        val g = if (Build.VERSION.SDK_INT >= 31) MediaRecorder(contexto) else MediaRecorder()
        g.setAudioSource(MediaRecorder.AudioSource.MIC)
        g.setOutputFormat(MediaRecorder.OutputFormat.AMR_NB)
        g.setAudioEncoder(MediaRecorder.AudioEncoder.AMR_NB)
        g.setAudioEncodingBitRate(5900)
        g.setMaxDuration(60_000)
        g.setOutputFile(archivoVoz)
        g.prepare()
        g.start()
        grabadora = g
    }

    private fun pararGrabacion(): ByteArray? {
        val g = grabadora ?: return null
        grabadora = null
        return try {
            g.stop()
            archivoVoz.readBytes()
        } catch (_: RuntimeException) {
            null // Se soltó el botón antes de grabar algo.
        } finally {
            g.release()
            archivoVoz.delete()
        }
    }

    /** Reproduce desde la memoria, sin dejar la nota sin cifrar en el disco. */
    private fun reproducir(datos: ByteArray) {
        reproductor?.release()
        reproductor = MediaPlayer().apply {
            setDataSource(object : MediaDataSource() {
                override fun getSize() = datos.size.toLong()
                override fun close() = Unit
                override fun readAt(pos: Long, destino: ByteArray, desde: Int, cuantos: Int): Int {
                    if (pos >= datos.size) return -1
                    val n = minOf(cuantos, datos.size - pos.toInt())
                    datos.copyInto(destino, desde, pos.toInt(), pos.toInt() + n)
                    return n
                }
            })
            setOnCompletionListener { it.release(); if (reproductor === it) reproductor = null }
            prepare()
            start()
        }
    }

    // ---------- Archivos ----------

    private fun abrirSelector(codigo: Int, intento: Intent, r: MethodChannel.Result) {
        val actividad = puente.actividad
        if (actividad == null || esperaArchivo != null) return r.success(null)
        esperaArchivo = codigo to r
        @Suppress("DEPRECATION")
        actividad.startActivityForResult(intento, codigo)
    }

    private fun elegirArchivo(codigo: Int, r: MethodChannel.Result) =
        abrirSelector(codigo, Intent(Intent.ACTION_OPEN_DOCUMENT).addCategory(Intent.CATEGORY_OPENABLE).setType("*/*"), r)

    private fun guardarArchivo(nombre: String, datos: ByteArray, r: MethodChannel.Result) {
        porGuardar = datos
        val intento = Intent(Intent.ACTION_CREATE_DOCUMENT).addCategory(Intent.CATEGORY_OPENABLE)
            .setType("application/octet-stream").putExtra(Intent.EXTRA_TITLE, nombre)
        abrirSelector(GUARDAR, intento, r)
    }

    fun respondieronArchivo(codigo: Int, uri: Uri?) {
        val (esperado, r) = esperaArchivo ?: return
        if (codigo != esperado) return
        esperaArchivo = null
        val datos = porGuardar
        porGuardar = null
        if (uri == null) return r.success(null)
        thread(name = "archivo") {
            val salida: Any? = try {
                when (codigo) {
                    ELEGIR -> leer(uri)
                    MAPA -> copiarMapa(uri)
                    else -> { contexto.contentResolver.openOutputStream(uri)!!.use { it.write(datos!!) }; true }
                }
            } catch (_: IOException) {
                null
            }
            principal.post { r.success(salida) }
        }
    }

    private fun nombreDe(uri: Uri): String =
        contexto.contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)
            ?.use { if (it.moveToFirst()) it.getString(0) else null } ?: "archivo"

    private fun leer(uri: Uri): Map<String, Any> {
        val nombre = nombreDe(uri)
        if (contexto.contentResolver.getType(uri)?.startsWith("image/") == true) {
            return mapOf("nombre" to nombre.substringBeforeLast('.') + ".jpg", "datos" to reducirImagen(uri))
        }
        val datos = contexto.contentResolver.openInputStream(uri)!!.use { entrada ->
            val b = ByteArrayOutputStream()
            val parte = ByteArray(16384)
            // Se detiene al pasar el máximo, para no cargar un archivo enorme en memoria.
            while (b.size() <= MAXIMO) { val n = entrada.read(parte); if (n < 0) break; b.write(parte, 0, n) }
            b.toByteArray()
        }
        return mapOf("nombre" to nombre, "datos" to datos)
    }

    /** Vuelve a dibujar la foto en pequeño. De paso elimina los datos ocultos, como el lugar donde se tomó. */
    private fun reducirImagen(uri: Uri): ByteArray {
        val foto = ImageDecoder.decodeBitmap(ImageDecoder.createSource(contexto.contentResolver, uri)) { d, info, _ ->
            val mayor = maxOf(info.size.width, info.size.height)
            if (mayor > LADO) d.setTargetSize(maxOf(1, info.size.width * LADO / mayor), maxOf(1, info.size.height * LADO / mayor))
            d.allocator = ImageDecoder.ALLOCATOR_SOFTWARE
        }
        val b = ByteArrayOutputStream()
        foto.compress(Bitmap.CompressFormat.JPEG, 65, b)
        return b.toByteArray()
    }

    private fun copiarMapa(uri: Uri): String {
        val destino = File(contexto.filesDir, "mapa.mbtiles")
        contexto.contentResolver.openInputStream(uri)!!.use { e -> destino.outputStream().use { e.copyTo(it) } }
        return destino.absolutePath
    }

    // ---------- Protección de la app ----------

    private fun pedirBloqueo(r: MethodChannel.Result) {
        val actividad = puente.actividad ?: return r.success(false)
        val p = BiometricPrompt.Builder(actividad).setTitle("Synchronichat").setSubtitle("Confirma que eres tú")
        if (Build.VERSION.SDK_INT >= 30) {
            p.setAllowedAuthenticators(BiometricManager.Authenticators.BIOMETRIC_STRONG or BiometricManager.Authenticators.DEVICE_CREDENTIAL)
        } else {
            @Suppress("DEPRECATION")
            p.setDeviceCredentialAllowed(true)
        }
        p.build().authenticate(CancellationSignal(), contexto.mainExecutor, object : BiometricPrompt.AuthenticationCallback() {
            override fun onAuthenticationSucceeded(x: BiometricPrompt.AuthenticationResult?) = r.success(true)
            override fun onAuthenticationError(codigo: Int, texto: CharSequence?) = r.success(false)
        })
    }

    /** Impide capturas y oculta la app en la lista de recientes. */
    private fun pantallaSegura(si: Boolean) {
        val v = puente.actividad?.window ?: return
        if (si) v.addFlags(WindowManager.LayoutParams.FLAG_SECURE) else v.clearFlags(WindowManager.LayoutParams.FLAG_SECURE)
    }

    companion object {
        const val PEDIDO_PERMISOS = 41
        private const val ELEGIR = 42
        private const val GUARDAR = 43
        private const val MAPA = 44
        private const val MAXIMO = 512 * 1024
        private const val LADO = 1280
    }
}
