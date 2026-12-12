package com.protoorigin.android

import java.net.URI
import java.net.URLDecoder
import java.nio.ByteBuffer
import javax.crypto.Mac
import javax.crypto.spec.SecretKeySpec

// RFC 6238，时间由同一页面时钟传入，避免不同条目跨过边界时倒计时不一致。
fun totp(input: String, time: Long): Pair<String, Int>? {
    var seed = input.trim()
    var period = 30
    var digits = 6
    var algorithm = "SHA1"
    if (seed.startsWith("otpauth://", true)) {
        val uri = runCatching { URI(seed) }.getOrNull() ?: return null
        if (!uri.host.equals("totp", true)) return null
        val params = uri.rawQuery?.split('&')?.associate {
            it.substringBefore('=').lowercase() to URLDecoder.decode(it.substringAfter('=', ""), "UTF-8")
        } ?: return null
        seed = params["secret"] ?: return null
        params["period"]?.let { period = it.toIntOrNull() ?: return null }
        params["digits"]?.let { digits = it.toIntOrNull() ?: return null }
        params["algorithm"]?.let { algorithm = it.uppercase() }
    }
    if (time < 0 || period <= 0 || digits !in listOf(6, 8) || algorithm !in listOf("SHA1","SHA256","SHA512")) return null
    val raw = seed.uppercase().filterNot { it in " -=" }
    val key = ByteArray(raw.length * 5 / 8)
    if (key.isEmpty()) return null
    var buffer = 0
    var bits = 0
    var index = 0
    for (c in raw) {
        val value = "ABCDEFGHIJKLMNOPQRSTUVWXYZ234567".indexOf(c)
        if (value < 0) return null
        buffer = (buffer shl 5) or value
        bits += 5
        if (bits >= 8) {
            bits -= 8
            key[index++] = (buffer ushr bits).toByte()
        }
    }
    val mac = Mac.getInstance("Hmac$algorithm")
    mac.init(SecretKeySpec(key, mac.algorithm))
    key.fill(0)
    val digest = mac.doFinal(ByteBuffer.allocate(8).putLong(time / period).array())
    val offset = digest.last().toInt() and 15
    val n = ByteBuffer.wrap(digest, offset, 4).int and Int.MAX_VALUE
    return n.toString().takeLast(digits).padStart(digits, '0') to (period - (time % period).toInt())
}
