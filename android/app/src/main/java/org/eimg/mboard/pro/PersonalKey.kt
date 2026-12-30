package org.eimg.mboard.pro

import android.content.Context
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.AtomicFile
import org.json.JSONObject
import java.io.File
import java.security.KeyStore
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

internal interface BYOKStore {
    fun exists(): Boolean
    fun read(): JSONObject
    fun save(profile: JSONObject)
    fun remove()
}

/** One authenticated record binds the selected models and provider to the credential. */
internal class PersonalKey(context: Context) : BYOKStore {
    private val file = AtomicFile(File(context.noBackupFilesDir, "pro.personal"))
    private val alias = "mboard.pro.personal.v1"
    private val store get() = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }

    private fun key(create: Boolean): SecretKey {
        (store.getKey(alias, null) as? SecretKey)?.let { return it }
        if (!create) throw ProError(424, ProProblem.SAVED_KEY)
        return KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore").run {
            init(KeyGenParameterSpec.Builder(alias, KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
                .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                .setKeySize(256).build())
            generateKey()
        }
    }

    // Settings and the IME open separate AtomicFile instances in the same
    // process. A concurrent read can discard a writer’s staging file.
    private companion object { val storage = Any() }

    override fun exists() = synchronized(storage) {
        // Older Android versions move the previous profile aside before writing.
        file.baseFile.exists() || File(file.baseFile.path + ".bak").exists()
    }

    override fun read(): JSONObject = try {
        val bytes = synchronized(storage) { file.readFully() }
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.DECRYPT_MODE, key(false), GCMParameterSpec(128, bytes, 0, 12))
        val plain = cipher.doFinal(bytes, 12, bytes.size - 12)
        try { JSONObject(plain.toString(Charsets.UTF_8)) } finally { plain.fill(0) }
    } catch (_: Exception) { throw ProError(424, ProProblem.SAVED_KEY) }

    override fun save(profile: JSONObject) = synchronized(storage) {
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.ENCRYPT_MODE, key(true))
        check(cipher.iv.size == 12)
        val plain = profile.toString().toByteArray()
        val bytes = try { cipher.iv + cipher.doFinal(plain) } finally { plain.fill(0) }
        val stream = file.startWrite()
        try {
            stream.write(bytes)
            file.finishWrite(stream)
        } catch (failure: Exception) {
            file.failWrite(stream)
            throw failure
        }
        check(file.readFully().contentEquals(bytes))
    }

    override fun remove() = synchronized(storage) {
        file.delete()
        store.deleteEntry(alias)
        check(!exists())
    }
}
