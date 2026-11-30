package dev.skyonet.sky_relink

import android.content.Context
import android.util.AtomicFile
import org.json.JSONObject
import java.io.File
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import java.security.KeyStore
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

internal object VpnShortcutStore {
    private fun file(context: Context) = AtomicFile(File(context.noBackupFilesDir, "last-vpn"))
    fun exists(context: Context) = file(context).baseFile.exists()

    fun protect(bytes: ByteArray): ByteArray {
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.ENCRYPT_MODE, storageKey())
        return cipher.iv + cipher.doFinal(bytes)
    }

    fun unprotect(bytes: ByteArray): ByteArray {
        require(bytes.size >= 28)
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.DECRYPT_MODE, storageKey(), GCMParameterSpec(128, bytes, 0, 12))
        return cipher.doFinal(bytes, 12, bytes.size - 12)
    }

    @Synchronized fun save(context: Context, request: VpnRequest) {
        val data = JSONObject().put("id", request.id).put("config", request.config)
            .put("naive", request.naive).put("title", request.title)
            .put("stop", request.stopLabel).put("host", request.host)
        val bytes = protect(data.toString().toByteArray())
        val target = file(context)
        val output = target.startWrite()
        try {
            output.write(bytes)
            target.finishWrite(output)
        } catch (e: Exception) {
            target.failWrite(output)
            throw e
        }
    }

    @Synchronized fun load(context: Context): VpnRequest {
        val data = JSONObject(String(unprotect(file(context).readFully()), Charsets.UTF_8))
        return VpnRequest(data.getString("id"), data.getString("config"),
            if (data.has("naive")) data.getString("naive") else null, data.getString("title"),
            data.getString("stop"), data.getString("host"))
    }

    @Synchronized fun forget(context: Context, ids: List<String>) {
        if (exists(context) && load(context).id in ids) file(context).delete()
    }

    @Synchronized private fun storageKey(): SecretKey {
        val alias = "sky_relink_profiles"
        val store = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
        (store.getKey(alias, null) as? SecretKey)?.let { return it }
        val generator = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore")
        generator.init(KeyGenParameterSpec.Builder(alias, KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
            .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
            .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE).build())
        return generator.generateKey()
    }
}
