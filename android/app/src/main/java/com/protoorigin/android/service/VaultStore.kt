package com.protoorigin.android

import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.AtomicFile
import androidx.biometric.BiometricManager
import androidx.biometric.BiometricPrompt
import androidx.fragment.app.FragmentActivity
import java.io.File
import java.security.KeyStore
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec
import kotlinx.serialization.Serializable
import kotlinx.serialization.encodeToString


@Serializable data class Wrapped(val iv: String, val body: String)
@Serializable
data class Envelope(val version: Int, val salt: String, val body: String, val wrapped: Wrapped? = null) {
    fun decrypt(id: String, key: ByteArray): Vault {
        val clear = Crypto.open(key, id, "android/v1", body)
        return try { json.decodeFromString<Vault>(clear.decodeToString()) } finally { clear.fill(0) }
    }
}

class VaultStore(private val dir: File) {
    fun ids(): List<String> {
        if (!dir.exists()) return emptyList()
        return checkNotNull(dir.list()) { "无法读取保险库目录" }
            .filter { it.endsWith(".vault") }.map { it.removeSuffix(".vault") }.filter(::validId).sorted()
    }

    fun read(id: String): Envelope {
        val data = AtomicFile(File(dir, "$id.vault")).readFully()
        val envelope = json.decodeFromString<Envelope>(data.decodeToString())
        require(envelope.version == 1) { "不支持的本地保险库版本" }
        return envelope
    }

    fun save(id: String, vault: Vault, keys: Keys, wrapped: Wrapped?) {
        val clear = json.encodeToString(vault).encodeToByteArray()
        val sealed = try { Crypto.seal(keys.key, id, "android/v1", clear) } finally { clear.fill(0) }
        val data = json.encodeToString(Envelope(1, b64(keys.salt), sealed, wrapped)).encodeToByteArray()
        val file = AtomicFile(File(dir, "$id.vault"))
        val stream = file.startWrite()
        try {
            stream.write(data)
            stream.fd.sync()
            file.finishWrite(stream)
        } catch (error: Exception) {
            file.failWrite(stream)
            throw error
        }
    }
}

object Biometrics {
    private fun alias(id: String) = "protoorigin.vault.$id"
    private fun store() = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
    fun remove(id: String) = store().deleteEntry(alias(id))

    // 系统密钥只在用户通过本次强生物认证后可用于一次 AES-GCM 封装或解封。
    fun cipher(id: String, wrapped: Wrapped? = null): Cipher {
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        if (wrapped == null) {
            val spec = KeyGenParameterSpec.Builder(alias(id), KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
                .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                .setKeySize(256).setUserAuthenticationRequired(true)
                .setInvalidatedByBiometricEnrollment(true).build()
            val generator = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore")
            generator.init(spec)
            cipher.init(Cipher.ENCRYPT_MODE, generator.generateKey())
        } else {
            val key = store().getKey(alias(id), null) as? SecretKey ?: error("请使用主密码解锁并重新开启生物识别")
            cipher.init(Cipher.DECRYPT_MODE, key, GCMParameterSpec(128, unb64(wrapped.iv)))
        }
        return cipher
    }

    fun prompt(activity: FragmentActivity, title: String, cipher: Cipher?, result: (Result<Cipher?>) -> Unit) {
        val strong = BiometricManager.Authenticators.BIOMETRIC_STRONG
        check(BiometricManager.from(activity).canAuthenticate(strong) == BiometricManager.BIOMETRIC_SUCCESS) {
            "当前无法使用强生物识别，请检查系统录入和设备支持情况"
        }
        val prompt = BiometricPrompt(activity, activity.mainExecutor, object : BiometricPrompt.AuthenticationCallback() {
            override fun onAuthenticationSucceeded(auth: BiometricPrompt.AuthenticationResult) {
                result(Result.success(auth.cryptoObject?.cipher))
            }
            override fun onAuthenticationError(code: Int, message: CharSequence) {
                result(Result.failure(IllegalStateException(message.toString())))
            }
        })
        val options = BiometricPrompt.PromptInfo.Builder().setTitle(title).setAllowedAuthenticators(strong)
            .setNegativeButtonText("取消").build()
        if (cipher == null) prompt.authenticate(options) else prompt.authenticate(options, BiometricPrompt.CryptoObject(cipher))
    }
}
