package com.protoorigin.android

import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.*
import okhttp3.HttpUrl.Companion.toHttpUrl
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import java.security.MessageDigest
import java.security.SecureRandom
import java.security.cert.CertificateException
import java.security.cert.X509Certificate
import java.util.Base64
import java.util.UUID
import java.util.concurrent.TimeUnit
import javax.net.ssl.SSLContext
import javax.net.ssl.TrustManagerFactory
import javax.net.ssl.X509TrustManager

@Serializable
data class Session(
    val deviceId: String, val token: String, val vaultId: String, val epoch: String,
    val cursor: String = "", val approverFingerprint: String, val peerName: String? = null,
    val signKey: String, val boxKey: String, val vaultKey: String, val recoveryWrap: JsonObject
)

@Serializable
data class Pairing(
    val deviceId: String, val signKey: String, val boxKey: String, val startOp: String,
    val claimOp: String, val endpoint: String, val epoch: String, val vaultId: String,
    val expiresAt: Long, val approverFingerprint: String, val peerName: String? = null
)

@Serializable
data class Device(
    val id: String, val label: String, val fingerprint: String,
    @SerialName("sign_pk") val signPk: String,
    @SerialName("box_pk") val boxPk: String,
    val revoked: Boolean = false
)

data class Invite(val endpoint: String, val fingerprint: String, val peerName: String?)
data class PairRequest(val id: String, val label: String, val signPk: String, val boxPk: String,
    val expiresAt: Long, val epoch: String, val vaultId: String, val fingerprint: String)

sealed interface ClaimResult {
    data object Pending : ClaimResult
    data object Rejected : ClaimResult
    data object Expired : ClaimResult
    data object Cancelled : ClaimResult
    data class Approved(val session: Session) : ClaimResult
}

class RelayFailure(val code: String, val status: Int, val remote: RemoteRecord? = null) : Exception(
    when (code) {
        "NOT_BOUND" -> "中继尚未绑定，请先在桌面端绑定"
        "PAIRING_EXPIRED" -> "配对请求已过期，请重新扫码"
        "PAIRING_CANCELLED" -> "配对请求已取消"
        "DEVICE_REVOKED" -> "本设备同步权限已撤销，请重新配对"
        "AUTH_INVALID" -> "设备认证失败，请重新配对"
        "CURSOR_INVALID" -> "中继代次已变化，请重新配对"
        "STALE_BASE" -> "记录已在其他设备修改"
        else -> "中继错误 ($status) $code"
    }
)
class UntrustedCertificate(val host: String, val sha256: String) : Exception("请核对并信任中继证书指纹")

@Serializable
data class DemandApproval(
    val client: String, val tool: String, val summary: String,
    val max_minutes: Int, val scopes: List<String>, val cooldown: Int
) {
    init {
        require(max_minutes in 0..60 && scopes.isNotEmpty() && cooldown in 1..3600) { "无效的授权范围" }
    }

    fun decision(approved: Boolean, minutes: Int, scope: String, denialSeconds: Int?): JsonObject {
        val seconds = denialSeconds ?: cooldown
        require(minutes in 0..max_minutes && (minutes == 0 || scope in scopes) && seconds in cooldown..3600)
        return buildJsonObject {
            put("kind", "approval_decision")
            put("approved", approved)
            put("minutes", minutes)
            put("scope", if (minutes == 0) "once" else scope)
            put("cooldown", seconds)
        }
    }
}

data class SignalMessage(val id: String, val expires: Long, val payload: JsonObject) {
    val demand = if (payload["kind"]?.jsonPrimitive?.content == "approval_request")
        json.decodeFromJsonElement<DemandApproval>(payload.getValue("request")) else null
}

@Serializable
private data class ChangesPage(val changes: List<RemoteRecord>, val cursor: String, val more: Boolean,
    @SerialName("high_water") val highWater: Long)

/** 所有方法均为阻塞调用，调用者负责放到 IO 调度器并在提交状态前核对保险库会话。 */
class Relay(rawEndpoint: String, pin: String? = null) {
    val endpoint = normalizeEndpoint(rawEndpoint)
    private val expectedPin = pin?.let(::normalizeFingerprint)
    private var capturedCertificate: String? = null
    private val client: OkHttpClient

    init {
        val factory = TrustManagerFactory.getInstance(TrustManagerFactory.getDefaultAlgorithm())
        factory.init(null as java.security.KeyStore?)
        val systemTrust = factory.trustManagers.filterIsInstance<X509TrustManager>().single()
        val trust = object : X509TrustManager {
            override fun getAcceptedIssuers(): Array<X509Certificate> = systemTrust.acceptedIssuers
            override fun checkClientTrusted(chain: Array<X509Certificate>, authType: String) = systemTrust.checkClientTrusted(chain, authType)
            override fun checkServerTrusted(chain: Array<X509Certificate>, authType: String) {
                val leaf = chain.firstOrNull() ?: throw CertificateException("中继未提供证书")
                val fingerprint = sha256(leaf.encoded)
                if (expectedPin != null) {
                    if (fingerprint != expectedPin) throw CertificateException("中继证书指纹已变化")
                } else {
                    try { systemTrust.checkServerTrusted(chain, authType) }
                    catch (error: CertificateException) { capturedCertificate = fingerprint; throw error }
                }
            }
        }
        val tls = SSLContext.getInstance("TLS")
        tls.init(null, arrayOf(trust), SecureRandom())
        val builder = OkHttpClient.Builder().sslSocketFactory(tls.socketFactory, trust)
            .connectTimeout(8, TimeUnit.SECONDS).readTimeout(8, TimeUnit.SECONDS)
            .callTimeout(10, TimeUnit.SECONDS).followRedirects(false).followSslRedirects(false)
        // 显式钉扎代表用户认可此端点的完整证书，逐次核对叶证书，作用域仅限当前实例。
        if (expectedPin != null) builder.hostnameVerifier { hostname, session ->
            hostname == endpoint.toHttpUrl().host && session.peerCertificates.firstOrNull()?.let { sha256(it.encoded) == expectedPin } == true
        }
        client = builder.build()
    }

    fun request(path: String, method: String = "GET", session: Session? = null,
                body: JsonObject? = null, query: Map<String, String> = emptyMap()): JsonElement {
        require(path.startsWith("/") && !path.contains('?') && !path.contains('#')) { "中继请求路径无效" }
        val url = "$endpoint/v1$path".toHttpUrl().newBuilder().apply {
            query.forEach { (key, value) -> addQueryParameter(key, value) }
        }.build()
        val request = Request.Builder().url(url).header("Accept", "application/json").apply {
            if (session != null) {
                header("Authorization", "Bearer ${session.token}")
                header("X-Device-ID", session.deviceId)
            }
            method(method, body?.toString()?.toRequestBody("application/json; charset=utf-8".toMediaType()))
        }.build()
        capturedCertificate = null
        try {
            client.newCall(request).execute().use { response ->
                val content = response.body?.string().orEmpty()
                val decoded = try { json.parseToJsonElement(content) }
                catch (_: IllegalArgumentException) { throw IllegalStateException("中继响应格式无效 (${response.code})") }
                if (!response.isSuccessful) {
                    val failure = decoded.jsonObject
                    val code = failure["error"]?.jsonPrimitive?.content ?: "HTTP_ERROR"
                    val remote = failure["remote"]?.takeIf { it != JsonNull }?.let {
                        if (it.jsonObject["body"] == JsonNull) null else json.decodeFromJsonElement<RemoteRecord>(it)
                    }
                    throw RelayFailure(code, response.code, remote)
                }
                return decoded
            }
        } catch (error: java.io.IOException) {
            capturedCertificate?.let { throw UntrustedCertificate(url.host, it) }
            throw error
        }
    }

    fun health(): JsonObject {
        val response = request("/health").jsonObject
        check(response["ready"]?.jsonPrimitive?.booleanOrNull == true && response["protocol"]?.jsonPrimitive?.intOrNull == 1) { "中继未就绪或协议不兼容" }
        return response
    }

    fun start(invite: Invite, label: String): Pair<Pairing, Device> {
        require(invite.endpoint == endpoint) { "接入码中继不匹配" }
        val name = label.trim()
        require(name.isNotEmpty() && name.codePointCount(0, name.length) <= 128) { "设备名称需为 1 至 128 个字符" }
        val id = uuid()
        val sign = Crypto.random(32)
        val box = Crypto.random(32)
        try {
            val signPk = url64(Crypto.publicKey(sign, true))
            val boxPk = url64(Crypto.publicKey(box, false))
            val startOp = uuid()
            val claimOp = uuid()
            val proof = url64(Crypto.sign(sign, "protoorigin-pair-v1\nstart\n$id\n$startOp\n$boxPk".toByteArray()))
            val result = request("/pairings", "POST", body = obj("op" to startOp, "id" to id, "label" to name,
                "sign_pk" to signPk, "box_pk" to boxPk, "proof" to proof)).jsonObject
            check(result.text("id") == id) { "中继配对标识不匹配" }
            val epoch = checkedUuid(result.text("epoch"))
            val vault = checkedUuid(result.text("vault"))
            val expires = result.long("expires_at")
            check(expires > now()) { "配对请求已过期" }
            val state = Pairing(id, b64(sign), b64(box), startOp, claimOp, endpoint, epoch, vault, expires,
                normalizeFingerprint(invite.fingerprint), invite.peerName)
            return state to Device(id, name, fingerprint(signPk, boxPk), signPk, boxPk)
        } finally { sign.fill(0); box.fill(0) }
    }

    fun claim(state: Pairing): ClaimResult {
        require(state.endpoint == endpoint) { "配对中继不匹配" }
        val sign = unb64(state.signKey)
        val box = unb64(state.boxKey)
        try {
            val proof = url64(Crypto.sign(sign, "protoorigin-pair-v1\nclaim\n${state.deviceId}\n${state.claimOp}".toByteArray()))
            val result = try {
                request("/pairings/${checkedUuid(state.deviceId)}/claim", "POST", body = obj("op" to state.claimOp, "proof" to proof)).jsonObject
            } catch (error: RelayFailure) {
                return when (error.code) {
                    "PAIRING_EXPIRED" -> ClaimResult.Expired
                    "PAIRING_CANCELLED" -> ClaimResult.Cancelled
                    else -> throw error
                }
            }
            when (result.text("status")) {
                "pending" -> return ClaimResult.Pending
                "rejected" -> return ClaimResult.Rejected
                "approved" -> Unit
                else -> error("配对状态无效")
            }
            val approverSign = result.text("approver_sign_pk")
            val approverBox = result.text("approver_box_pk")
            val actual = fingerprint(approverSign, approverBox)
            check(actual == state.approverFingerprint) { "授权端指纹不匹配" }
            val packetBytes = decodeUrl64(result.text("packet"))
            val signature = decodeUrl64(result.text("signature"), 64)
            check(Crypto.verify(decodeUrl64(approverSign, 32), "protoorigin-delivery-v1\u0000".toByteArray() + packetBytes, signature)) { "交付签名无效" }
            val packet = json.parseToJsonElement(packetBytes.decodeToString()).jsonObject
            val expected = mapOf("id" to state.deviceId, "vault" to state.vaultId, "epoch" to state.epoch,
                "origin" to endpoint, "recipient_sign_pk" to url64(Crypto.publicKey(sign, true)),
                "recipient_box_pk" to url64(Crypto.publicKey(box, false)), "approver_sign_pk" to approverSign,
                "approver_box_pk" to approverBox)
            check(expected.all { (key, value) -> packet.text(key) == value }) { "配对交付身份或来源不匹配" }
            val clear = Crypto.box(box, decodeUrl64(packet.text("sealed")), false)
            try {
                val delivery = json.parseToJsonElement(clear.decodeToString()).jsonObject
                val material = delivery.getValue("material").jsonObject
                check(delivery.text("device_id") == state.deviceId && material.text("id") == state.vaultId) { "共享密钥身份无效" }
                val vaultKey = material.text("key")
                check(unb64(vaultKey).size == 32) { "共享密钥长度无效" }
                val token = delivery.text("token")
                decodeUrl64(token, 32)
                val recovery = material.getValue("recovery_wrap").jsonObject
                check(recovery["format"]?.jsonPrimitive?.intOrNull == 1 && recovery.text("body").isNotEmpty()) { "恢复封装无效" }
                return ClaimResult.Approved(Session(state.deviceId, token, state.vaultId, state.epoch,
                    approverFingerprint = actual, peerName = state.peerName, signKey = state.signKey,
                    boxKey = state.boxKey, vaultKey = vaultKey, recoveryWrap = recovery))
            } finally { clear.fill(0) }
        } finally { sign.fill(0); box.fill(0) }
    }

    fun cancel(state: Pairing) {
        val sign = unb64(state.signKey)
        try {
            val op = uuid()
            val proof = url64(Crypto.sign(sign, "protoorigin-pair-v1\ncancel\n${state.deviceId}\n$op".toByteArray()))
            val response = request("/pairings/${checkedUuid(state.deviceId)}", "DELETE", body = obj("op" to op, "proof" to proof)).jsonObject
            check(response.text("status") == "cancelled") { "中继未确认取消配对" }
        } finally { sign.fill(0) }
    }

    fun changes(session: Session): Pair<List<RemoteRecord>, String> {
        var cursor = session.cursor
        var high: Long? = null
        var restart = cursor.isNotEmpty()
        val result = mutableListOf<RemoteRecord>()
        while (true) {
            val query = buildMap {
                if (cursor.isNotEmpty()) put("cursor", cursor)
                high?.let { put("until", it.toString()) }
            }
            val response = try { request("/changes", session = session, query = query) }
            catch (error: RelayFailure) {
                if (error.code != "CURSOR_INVALID" || !restart) throw error
                cursor = ""; high = null; result.clear(); restart = false
                continue
            }
            val page = json.decodeFromJsonElement<ChangesPage>(response)
            val sequence = page.cursor.removePrefix("${session.epoch}:").toLongOrNull()
            val previous = cursor.substringAfterLast(':', "0").toLongOrNull() ?: 0
            check(page.cursor.startsWith("${session.epoch}:") && sequence != null && sequence >= previous &&
                sequence <= page.highWater && (!page.more || sequence > previous) &&
                (high == null || high == page.highWater)) { "中继分页游标或代次无效" }
            result.addAll(page.changes)
            if (!page.more) return result to page.cursor
            cursor = page.cursor
            high = page.highWater
        }
    }

    fun push(change: Change, session: Session): Long {
        val response = request("/changes", "POST", session, obj("op" to change.op, "vault" to session.vaultId,
            "epoch" to session.epoch, "id" to change.id, "base" to change.base, "body" to change.body)).jsonObject
        val version = response.long("version")
        check(version == change.base + 1) { "中继确认版本无效" }
        return version
    }

    fun devices(session: Session): List<Device> = json.decodeFromJsonElement<List<Device>>(request("/devices", session = session))
        .filterNot { it.revoked }.onEach {
            checkedUuid(it.id)
            check(fingerprint(it.signPk, it.boxPk) == it.fingerprint) { "设备公钥指纹不匹配" }
        }

    fun revoke(id: String, session: Session) {
        val response = request("/devices/${checkedUuid(id)}", "DELETE", session, obj("op" to uuid())).jsonObject
        check(response["revoked"]?.jsonPrimitive?.booleanOrNull == true) { "中继未确认撤销设备" }
    }

    fun pairings(session: Session): List<PairRequest> = request("/pairings", session = session).jsonArray.map { value ->
        val peer = value.jsonObject
        val id = checkedUuid(peer.text("id"))
        check(peer.text("epoch") == session.epoch && peer.text("vault") == session.vaultId) { "配对请求身份无效" }
        val sign = peer.text("sign_pk")
        val box = peer.text("box_pk")
        val expires = peer.long("expires_at")
        check(expires > now()) { "配对请求已过期" }
        PairRequest(id, peer.text("label"), sign, box, expires, session.epoch, session.vaultId, fingerprint(sign, box))
    }

    fun decide(peer: PairRequest, verifiedFingerprint: String?, session: Session) {
        check(peer.epoch == session.epoch && peer.vaultId == session.vaultId && peer.expiresAt > now()) { "配对请求已失效" }
        val decision = obj("op" to uuid(), "approve" to (verifiedFingerprint != null)).toMutableMap()
        if (verifiedFingerprint != null) {
            check(normalizeFingerprint(verifiedFingerprint) == peer.fingerprint) { "尚未核对完整设备指纹" }
            val sign = unb64(session.signKey)
            val box = unb64(session.boxKey)
            try {
                val token = url64(Crypto.random(32))
                val material = obj("id" to session.vaultId, "key" to session.vaultKey, "recovery_wrap" to session.recoveryWrap)
                val clear = obj("material" to material, "device_id" to peer.id, "token" to token).toString().toByteArray()
                val sealed = try { Crypto.box(decodeUrl64(peer.boxPk, 32), clear, true) } finally { clear.fill(0) }
                val packet = obj("id" to peer.id, "vault" to session.vaultId, "epoch" to session.epoch,
                    "origin" to endpoint, "recipient_sign_pk" to peer.signPk, "recipient_box_pk" to peer.boxPk,
                    "approver_sign_pk" to url64(Crypto.publicKey(sign, true)), "approver_box_pk" to url64(Crypto.publicKey(box, false)),
                    "sealed" to url64(sealed)).toString().toByteArray()
                decision["fingerprint"] = JsonPrimitive(peer.fingerprint)
                decision["packet"] = JsonPrimitive(url64(packet))
                decision["signature"] = JsonPrimitive(url64(Crypto.sign(sign, "protoorigin-delivery-v1\u0000".toByteArray() + packet)))
                decision["verifier"] = JsonPrimitive(sha256(token.toByteArray()))
            } finally { sign.fill(0); box.fill(0) }
        }
        val response = request("/pairings/${checkedUuid(peer.id)}/decision", "POST", session, JsonObject(decision)).jsonObject
        check(response.text("status") == if (verifiedFingerprint != null) "approved" else "rejected") { "中继未确认配对决定" }
    }

    fun send(message: JsonObject, peer: Device, session: Session, thread: String = ""): String {
        check(peer.id != session.deviceId && peer.fingerprint == session.approverFingerprint &&
            fingerprint(peer.signPk, peer.boxPk) == peer.fingerprint) { "只能向已核对的授权端发送联动消息" }
        if (thread.isNotEmpty()) checkedUuid(thread)
        val plain = message.toString().toByteArray()
        val body = try { url64(Crypto.box(decodeUrl64(peer.boxPk, 32), plain, true)) } finally { plain.fill(0) }
        val id = uuid()
        val expires = now() + 30
        val signed = "protoorigin-signal-v1\n${session.epoch}\n${session.deviceId}\n${peer.id}\n$id\n$thread\n$expires\n$body"
        val sign = unb64(session.signKey)
        val signature = try { url64(Crypto.sign(sign, signed.toByteArray())) } finally { sign.fill(0) }
        val response = request("/signals", "POST", session, obj("id" to id, "recipient" to peer.id,
            "expires" to expires, "thread" to thread, "body" to body, "signature" to signature)).jsonObject
        check(response.text("id") == id) { "中继未确认接收联动消息" }
        return id
    }

    fun receive(peer: Device, session: Session): List<SignalMessage> {
        check(peer.fingerprint == session.approverFingerprint && fingerprint(peer.signPk, peer.boxPk) == peer.fingerprint) { "联动设备身份不匹配" }
        val response = request("/signals/receive", "POST", session, obj()).jsonArray
        return response.map { value ->
            val packet = value.jsonObject
            val id = checkedUuid(packet.text("id"))
            val expires = packet.long("expires")
            check(packet.text("epoch") == session.epoch && packet.text("sender") == peer.id &&
                packet.text("recipient") == session.deviceId && packet.text("thread").isEmpty() && expires > now()) { "联动消息已过期或身份无效" }
            val body = packet.text("body")
            val signed = "protoorigin-signal-v1\n${session.epoch}\n${peer.id}\n${session.deviceId}\n$id\n\n$expires\n$body"
            check(Crypto.verify(decodeUrl64(peer.signPk, 32), signed.toByteArray(), decodeUrl64(packet.text("signature"), 64))) { "联动消息签名无效" }
            val box = unb64(session.boxKey)
            val clear = try { Crypto.box(box, decodeUrl64(body), false) } finally { box.fill(0) }
            try { SignalMessage(id, expires, json.parseToJsonElement(clear.decodeToString()).jsonObject) }
            finally { clear.fill(0) }
        }
    }

    companion object {
        fun normalizeEndpoint(raw: String): String {
            val value = raw.trim()
            val uri = java.net.URI(value)
            require(uri.scheme.equals("https", true) && !uri.host.isNullOrEmpty() && uri.rawUserInfo == null &&
                uri.rawQuery == null && uri.rawFragment == null) { "中继地址需为无账号、查询参数和片段的 HTTPS 地址" }
            val url = value.toHttpUrl()
            require(url.username.isEmpty() && url.password.isEmpty()) { "中继地址不能包含账号" }
            return url.newBuilder().scheme("https").build().toString().trimEnd('/')
        }
        fun normalizeFingerprint(raw: String): String = raw.filterNot { it.isWhitespace() || it == ':' || it == '-' }
            .lowercase().also { require(it.matches(Regex("[0-9a-f]{64}"))) { "需输入完整的 64 位十六进制指纹" } }
        fun fingerprint(signPk: String, boxPk: String): String = sha256("protoorigin-device-v1\u0000".toByteArray() + decodeUrl64(signPk, 32) + decodeUrl64(boxPk, 32))
        fun parseInvite(raw: String): Invite {
            val value = raw.trim()
            val data = when {
                value.startsWith("{") -> value
                value.startsWith("po1:") -> {
                    val encoded = value.removePrefix("po1:").replace('-', '+').replace('_', '/')
                    Base64.getDecoder().decode(encoded).decodeToString()
                }
                else -> error("接入码需以 po1: 开头")
            }
            val parsed = json.parseToJsonElement(data).jsonObject
            require(parsed["v"]?.jsonPrimitive?.intOrNull == 1) { "接入码版本不支持" }
            return Invite(normalizeEndpoint(parsed.text("u")), normalizeFingerprint(parsed.text("f")),
                parsed["n"]?.jsonPrimitive?.contentOrNull?.trim()?.takeIf { it.isNotEmpty() })
        }
        fun invite(endpoint: String, fingerprint: String): String = "po1:" + url64(obj("v" to 1,
            "u" to normalizeEndpoint(endpoint), "f" to normalizeFingerprint(fingerprint)).toString().toByteArray())
        fun url64(data: ByteArray): String = Base64.getUrlEncoder().withoutPadding().encodeToString(data)
        fun decodeUrl64(value: String, size: Int? = null): ByteArray {
            require(value.isNotEmpty() && value.matches(Regex("[A-Za-z0-9_-]+"))) { "协议二进制编码无效" }
            val bytes = Base64.getUrlDecoder().decode(value)
            require(url64(bytes) == value && (size == null || bytes.size == size)) { "协议二进制编码或长度无效" }
            return bytes
        }
        fun formatFingerprint(value: String): String = normalizeFingerprint(value).uppercase().chunked(4).chunked(4).joinToString("\n") { it.joinToString(" ") }
        private fun checkedUuid(value: String): String = value.also { require(UUID.fromString(it).toString() == it) { "协议标识无效" } }
        private fun sha256(data: ByteArray): String = MessageDigest.getInstance("SHA-256").digest(data).joinToString("") { "%02x".format(it) }
    }
}

private fun JsonObject.text(key: String): String = getValue(key).jsonPrimitive.content.also { require(getValue(key) != JsonNull) { "中继响应字段缺失" } }
private fun JsonObject.long(key: String): Long = getValue(key).jsonPrimitive.long
private fun obj(vararg values: Pair<String, Any?>): JsonObject = buildJsonObject {
    values.forEach { (key, value) -> put(key, when (value) {
        is JsonElement -> value
        is Boolean -> JsonPrimitive(value)
        is Number -> JsonPrimitive(value)
        null -> JsonNull
        else -> JsonPrimitive(value.toString())
    }) }
}
