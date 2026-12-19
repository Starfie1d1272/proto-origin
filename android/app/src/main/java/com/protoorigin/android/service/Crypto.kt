package com.protoorigin.android

import java.security.SecureRandom

object Crypto {
    init { System.loadLibrary("protoorigin_android") }

    fun random(size: Int): ByteArray = ByteArray(size).also { SecureRandom().nextBytes(it) }
    external fun derive(password: ByteArray, salt: ByteArray): ByteArray
    external fun seal(key: ByteArray, vault: String, context: String, clear: ByteArray): String
    external fun open(key: ByteArray, vault: String, context: String, body: String): ByteArray
    external fun box(key: ByteArray, data: ByteArray, encrypt: Boolean): ByteArray
    external fun publicKey(secret: ByteArray, signing: Boolean): ByteArray
    external fun sign(secret: ByteArray, data: ByteArray): ByteArray
    external fun verify(publicKey: ByteArray, data: ByteArray, signature: ByteArray): Boolean
    external fun legacyKey(password: ByteArray, salt: ByteArray): ByteArray
    external fun legacyOpen(key: ByteArray, sealed: ByteArray): ByteArray
}
