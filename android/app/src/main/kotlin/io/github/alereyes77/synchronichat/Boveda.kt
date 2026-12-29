package io.github.alereyes77.synchronichat

import android.content.Context
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.security.keystore.StrongBoxUnavailableException
import java.io.File
import java.security.KeyStore
import java.security.SecureRandom
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

/**
 * Guarda la clave de la base de datos. Esa clave se cifra con otra que vive dentro del chip de seguridad
 * del teléfono (Android Keystore, y StrongBox si existe) y que ni la propia app puede leer.
 */
class Boveda(private val contexto: Context) {
    private val almacen = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }

    // noBackupFilesDir nunca se copia a la nube ni a otro teléfono.
    private val archivo get() = File(contexto.noBackupFilesDir, "clave.bin")

    fun clave(): ByteArray {
        if (archivo.exists()) return abrir(archivo.readBytes())
        val nueva = ByteArray(32).also { SecureRandom().nextBytes(it) }
        archivo.writeBytes(sellar(nueva))
        return nueva
    }

    /** Borrado de emergencia: sin la clave del chip, la base de datos queda ilegible para siempre. */
    fun destruir() {
        almacen.deleteEntry(NOMBRE)
        archivo.delete()
        contexto.filesDir.listFiles()?.filter { it.name.startsWith("synchronichat.db") }?.forEach { it.delete() }
        contexto.cacheDir.listFiles()?.forEach { it.deleteRecursively() }
    }

    private fun sellar(datos: ByteArray): ByteArray {
        val c = Cipher.getInstance(ALGORITMO).apply { init(Cipher.ENCRYPT_MODE, claveMaestra()) }
        return c.iv + c.doFinal(datos)
    }

    private fun abrir(datos: ByteArray): ByteArray {
        val c = Cipher.getInstance(ALGORITMO)
        c.init(Cipher.DECRYPT_MODE, claveMaestra(), GCMParameterSpec(128, datos, 0, 12))
        return c.doFinal(datos, 12, datos.size - 12)
    }

    private fun claveMaestra(): SecretKey {
        (almacen.getKey(NOMBRE, null) as? SecretKey)?.let { return it }
        return try {
            crear(enChipDedicado = true)
        } catch (e: StrongBoxUnavailableException) {
            crear(enChipDedicado = false)
        }
    }

    private fun crear(enChipDedicado: Boolean): SecretKey {
        val reglas = KeyGenParameterSpec.Builder(
            NOMBRE, KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT
        )
            .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
            .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
            .setKeySize(256)
            .setIsStrongBoxBacked(enChipDedicado)
            .build()
        return KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore")
            .apply { init(reglas) }.generateKey()
    }

    private companion object {
        const val NOMBRE = "synchronichat.maestra"
        const val ALGORITMO = "AES/GCM/NoPadding"
    }
}
