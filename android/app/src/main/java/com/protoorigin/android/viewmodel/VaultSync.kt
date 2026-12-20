package com.protoorigin.android

import androidx.compose.runtime.*
import androidx.fragment.app.FragmentActivity
import kotlinx.coroutines.*
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.*

@Serializable data class Grant(val id: String, val label: String? = null, val status: String, val expires_at: Long? = null)

class VaultSync(private val vm: VaultViewModel, private val scope: CoroutineScope) {
    var reachable by mutableStateOf<Boolean?>(null)
    var detail by mutableStateOf<String?>(null)
    var certificate by mutableStateOf<UntrustedCertificate?>(null)
    var syncing by mutableStateOf(false)
    var requests by mutableStateOf(emptyList<PairRequest>())
    var pending by mutableStateOf(emptyList<SignalMessage>())
    var grants by mutableStateOf(emptyList<Grant>())
    private var work = SupervisorJob(scope.coroutineContext.job)
    private var relay: Relay? = null
    private var receiving = false
    private val data get() = vm.vault

    fun reset() {
        work.cancel()
        work = SupervisorJob(scope.coroutineContext.job)
        reachable = null
        detail = null
        certificate = null
        syncing = false
        receiving = false
        requests = emptyList()
        pending = emptyList()
        grants = emptyList()
        relay = null
    }

    fun expire() {
        pending = pending.filter { it.expires > now() }
        grants = grants.filter { (it.expires_at ?: Long.MAX_VALUE) > now() }
    }

    // 切换保险库、解绑或重新钉扎时取消整组请求，避免旧服务响应污染新库。
    private fun launch(block: suspend (Relay) -> Unit) {
        if (!vm.unlocked || data.endpoint.isEmpty()) return
        scope.launch(work) {
            try {
                val client = relay ?: Relay(data.endpoint, data.pin).also { relay = it }
                block(client)
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                reachable = false
                detail = when (e) {
                    is UntrustedCertificate -> { certificate = e; e.message }
                    is RelayFailure, is IllegalStateException -> e.message
                    is javax.net.ssl.SSLException -> "中继 TLS 校验失败，请核对地址和证书"
                    is java.io.IOException -> "无法连接中继，请检查网络后重试"
                    else -> "中继数据异常，无法完成操作"
                }
                if (e is RelayFailure && e.code in setOf("DEVICE_REVOKED","AUTH_INVALID")) {
                    pending = emptyList()
                    grants = emptyList()
                    requests = emptyList()
                }
            }
        }
    }

    fun configure(endpoint: String, start: Invite? = null, label: String = "") {
        if (data.session != null || data.pairing != null) return
        val normalized = try { Relay.normalizeEndpoint(endpoint) } catch (_: Exception) {
            vm.notifyUser("请输入有效的 HTTPS 中继地址")
            return
        }
        if (!vm.update("UPDATE_RELAY") {
                it.copy(endpoint = normalized, pin = if (it.endpoint == normalized) it.pin else null)
            }) return
        reset()
        if (start == null) sync() else launch { client ->
            syncing = true
            try {
                val (state, device) = withContext(Dispatchers.IO) { client.start(start, label) }
                vm.save(data.copy(pairing = state, devices = listOf(device)), "PAIR_START")
                reachable = true
            } finally { syncing = false }
        }
    }

    fun trust(pin: String) {
        if (vm.update("TRUST_RELAY_CERT") { it.copy(pin = pin) }) {
            reset()
            sync()
        }
    }

    fun disconnect() {
        if (vm.update("DISCONNECT") {
                it.copy(session = null, pairing = null, endpoint = "", pin = null, devices = emptyList(),
                    journal = Journal(), categories = it.categories.filterNot { c -> c.deleted })
            }) reset()
    }

    fun cancelPairing() {
        val state = data.pairing ?: return
        launch { client ->
            try { withContext(Dispatchers.IO) { client.cancel(state) } }
            catch (e: RelayFailure) { if (e.status != 410) throw e }
            if (data.pairing == state) vm.save(data.copy(pairing = null, devices = emptyList()), "PAIR_CANCEL")
        }
    }

    fun sync(automatic: Boolean = false) {
        if (syncing) return
        launch { client ->
            syncing = true
            try {
                val pairing = data.pairing
                if (pairing != null) {
                    val result = withContext(Dispatchers.IO) { client.claim(pairing) }
                    if (data.pairing != pairing) return@launch
                    when (result) {
                        ClaimResult.Pending -> return@launch
                        is ClaimResult.Approved -> {
                            val ids = data.entries.map { it.id } + data.categories.filterNot { it.deleted }.map { it.id }
                            vm.save(data.copy(pairing = null, session = result.session,
                                journal = Journal(dirty = ids.toSet())), "PAIR_APPROVED")
                            vm.notifyUser("配对成功，正在同步")
                        }
                        else -> {
                            vm.save(data.copy(pairing = null, devices = emptyList()), "PAIR_CLOSED")
                            vm.notifyUser("配对已拒绝、取消或过期")
                            return@launch
                        }
                    }
                }
                val session = data.session
                if (session == null) withContext(Dispatchers.IO) { client.health() }
                else {
                    val key = unb64(session.vaultKey)
                    try {
                        while (true) {
                            val next = data.prepareUpload(session.vaultId, key)
                            val change = next.journal.inflight ?: break
                            if (next !== data) vm.save(next)
                            val acknowledged = try {
                                val version = withContext(Dispatchers.IO) { client.push(change, session) }
                                val journal = data.journal
                                data.copy(journal = journal.copy(versions = journal.versions + (change.id to version)))
                            } catch (e: RelayFailure) {
                                val remote = e.remote
                                if (e.code != "STALE_BASE" || remote == null) throw e
                                check(remote.id == change.id && remote.version > change.base) { "中继记录版本或标识不匹配" }
                                val dirty = data.journal.dirty + change.id
                                data.copy(journal = data.journal.copy(dirty = dirty)).receive(remote, session.vaultId, key)
                            }
                            vm.save(acknowledged.copy(journal = acknowledged.journal.copy(inflight = null)))
                        }
                        val (changes, cursor) = withContext(Dispatchers.IO) { client.changes(session) }
                        if (cursor != session.cursor) {
                            // 解密或落盘中任一步失败，整个批次保留原游标。
                            val next = changes.fold(data) { next, record -> next.receive(record, session.vaultId, key) }
                            vm.save(next.copy(session = session.copy(cursor = cursor)), "SYNC_RELAY")
                        }
                    } finally { key.fill(0) }
                    val devices = withContext(Dispatchers.IO) { client.devices(session) }.map {
                        if (it.fingerprint == session.approverFingerprint && session.peerName != null)
                            it.copy(label = session.peerName) else it
                    }
                    if (devices != data.devices) vm.save(data.copy(devices = devices))
                    if (vm.linked == null) { grants = emptyList(); pending = emptyList() }
                    if (!automatic) vm.notifyUser(if (data.journal.conflicts.isEmpty()) "同步完成" else "有待处理的同步冲突")
                }
                reachable = true
                detail = null
            } finally { syncing = false }
        }
    }

    fun refreshRequests() {
        val session = data.session ?: return
        launch { client -> requests = withContext(Dispatchers.IO) { client.pairings(session) } }
    }

    fun decide(activity: FragmentActivity, peer: PairRequest, approve: Boolean) {
        val session = data.session ?: return
        val action = {
            launch { client ->
                try {
                    withContext(Dispatchers.IO) { client.decide(peer, peer.fingerprint.takeIf { approve }, session) }
                } catch (e: RelayFailure) {
                    if (e.code != "ALREADY_DECIDED") throw e
                    vm.notifyUser("配对申请已在中继处理，正在刷新")
                    refreshRequests()
                    return@launch
                }
                requests = requests - peer
                vm.notifyUser(if (approve) "已批准设备" else "已拒绝设备")
                sync(true)
            }
        }
        if (approve) vm.authenticate(activity, "批准新设备加入保险库") { action() } else action()
    }

    fun revoke(device: Device) {
        val session = data.session ?: return
        if (device.id == session.deviceId) return
        launch { client ->
            withContext(Dispatchers.IO) { client.revoke(device.id, session) }
            vm.save(data.copy(devices = data.devices.filterNot { it.id == device.id }), "REVOKE_DEVICE")
            if (vm.linked == null) { grants = emptyList(); pending = emptyList() }
            vm.notifyUser("中继已撤销设备")
        }
    }

    fun sendField(value: String) {
        if (data.push) send(buildJsonObject { put("kind","clipboard"); put("value", value) })
    }

    private fun send(body: JsonObject, thread: String = "") {
        val session = data.session ?: return
        val peer = vm.linked ?: return
        launch { client ->
            withContext(Dispatchers.IO) { client.send(body, peer, session, thread) }
            pending = pending.filterNot { it.id == thread }
            vm.notifyUser(if (body["kind"]?.jsonPrimitive?.content == "clipboard") "密文已发送，桌面端需在 30 秒内接收" else "请求已发送，等待桌面端确认")
        }
    }

    fun approve(activity: FragmentActivity, request: SignalMessage, yes: Boolean,
                minutes: Int = 0, grantScope: String = "once", cooldown: Int? = null) {
        val action = {
            if (!data.approvals || request !in pending || request.expires <= now()) vm.notifyUser("审批请求已失效")
            else {
                val reply = request.demand?.decision(yes, minutes, grantScope, cooldown)
                    ?: buildJsonObject { put("kind", "decision"); put("approved", yes) }
                send(reply, request.id)
            }
        }
        if (yes) vm.authenticate(activity, "批准桌面端 MCP 授权") { action() } else action()
    }

    fun manage(activity: FragmentActivity, grant: Grant, kind: String) {
        val action = {
            if (data.approvals && grant in grants)
                send(buildJsonObject { put("kind", kind); put("id",grant.id) })
            else vm.notifyUser("授权已失效")
        }
        if (kind == "resume") vm.authenticate(activity, "恢复桌面端 MCP 授权") { action() } else action()
    }

    fun receive(refresh: Boolean) {
        val session = data.session ?: return
        val peer = vm.linked ?: return
        if (!data.approvals || receiving) return
        launch { client ->
            receiving = true
            try {
                val messages = withContext(Dispatchers.IO) {
                    if (refresh) client.send(buildJsonObject { put("kind","list"); put("on_demand", 1) }, peer, session)
                    client.receive(peer, session)
                }
                if (peer != vm.linked || !data.approvals) return@launch
                for (message in messages) {
                    when (message.payload["kind"]?.jsonPrimitive?.content) {
                        "approval_closed" -> {
                            val closed = message.payload["id"]?.jsonPrimitive?.content
                            pending = pending.filterNot { it.id == closed }
                        }
                        "approval_request", "approval" -> {
                            check(!(message.demand?.summary ?: message.payload["summary"]?.jsonPrimitive?.contentOrNull).isNullOrBlank()) { "缺少审批范围" }
                            pending = (pending + message).distinctBy { it.id }
                            vm.notifyUser("设备与联动中有待审批的 MCP 请求")
                        }
                        "grants" -> grants = json.decodeFromJsonElement<List<Grant>>(message.payload.getValue("grants"))
                        "copied" -> vm.notifyUser("桌面已复制，30 秒后自动清除")
                        else -> error("无法识别联动消息")
                    }
                }
            } finally { receiving = false }
        }
    }
}
