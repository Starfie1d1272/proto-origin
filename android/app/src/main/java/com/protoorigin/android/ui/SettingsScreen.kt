package com.protoorigin.android

import android.content.ContextWrapper
import android.net.Uri
import android.provider.OpenableColumns
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.fragment.app.FragmentActivity

@Composable
fun SettingsScreen(vm: VaultViewModel) {
    var sheet by remember { mutableStateOf<String?>(null) }
    var rename by remember { mutableStateOf(false) }
    var name by remember { mutableStateOf("") }
    var languageMenu by remember { mutableStateOf(false) }
    val context = LocalContext.current
    val activity = remember(context) {
        var owner = context
        while (owner is ContextWrapper && owner !is FragmentActivity) owner = owner.baseContext
        owner as? FragmentActivity
    }
    Column(
        Modifier.fillMaxSize().background(p.bg).verticalScroll(rememberScrollState()).padding(horizontal = 16.dp).padding(top = 10.dp, bottom = 24.dp),
        verticalArrangement = Arrangement.spacedBy(12.dp)
    ) {
        Title("CONFIG", "LOCAL", tr("本机设置", "Local Settings", "CONFIG"))
        Panel(border = p.outline) {
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                Box(Modifier.background(p.soft, RoundedCornerShape(10.dp)).padding(9.dp)) { PoIcon("crystal", 22, p.volt) }
                Column(Modifier.weight(1f).clickable { name = vm.vault.name; rename = true }) {
                    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                        Text(vm.vault.name, color = p.ink, fontSize = 15.sp, fontWeight = FontWeight.Bold)
                        PoIcon("edit", 12, p.muted)
                    }
                    Text("${vm.vault.entries.count { !it.trashed }} 条条目 · 本地离线加密", color = p.muted, fontSize = 11.sp)
                }
                Action(tr("立即锁定", "Lock Now", "LOCK")) { vm.lock() }
            }
        }
        SettingsSection(tr("安全与解锁", "Security & Unlock", "SECURITY"))
        Panel(padding = 0) {
            Row(Modifier.padding(horizontal = 14.dp).heightIn(min = 48.dp), verticalAlignment = Alignment.CenterVertically) {
                Text(tr("生物识别自动解锁", "Auto Biometric Unlock", "AUTO UNLOCK"), Modifier.weight(1f), color = p.ink, fontSize = 14.sp)
                Switch(vm.biometric, onCheckedChange = { enabled ->
                    if (activity != null) vm.toggleBiometric(activity, enabled)
                    else vm.notifyUser("无法打开系统认证，请重新打开应用")
                }, enabled = !vm.busy, colors = SwitchDefaults.colors(checkedThumbColor = p.onAccent, checkedTrackColor = p.accent))
            }
            HorizontalDivider(color = p.line)
            SettingsChoice(tr("空闲自动锁定", "Idle Auto-Lock", "IDLE LOCK"), if (vm.vault.idle == 0) "永不" else "${vm.vault.idle} 分钟", listOf(1, 5, 15, 30, 0).map { it to if (it == 0) "永不" else "$it 分钟" }) { value ->
                vm.update("SETTING_IDLE_LOCK") { it.copy(idle = value) }
            }
            HorizontalDivider(color = p.line)
            SettingsChoice(tr("剪贴板自动清除", "Clipboard Auto-Clear", "CLIP CLEAR"), "${vm.vault.clip} 秒", listOf(15, 30, 60, 120).map { it to "$it 秒" }) { value ->
                vm.update("SETTING_CLIPBOARD_TTL") { it.copy(clip = value) }
            }
            HorizontalDivider(color = p.line)
            SettingsRow(tr("修改主密码", "Change Master Password", "REKEY VAULT"), "已启用") { sheet = "password" }
            HorizontalDivider(color = p.line)
            SettingsRow(tr("多端联动", "Multi-Device Continuity", "CONTINUITY"), if (vm.vault.session != null) "已联动 · ${vm.vault.devices.size} 台设备" else "未配对 · 仅本机") { vm.tab = 2 }
        }
        SettingsSection(tr("外观与语言", "Appearance & Language", "THEME // LANG"))
        Row(Modifier.fillMaxWidth().background(p.panel, RoundedCornerShape(10.dp)).padding(4.dp), horizontalArrangement = Arrangement.spacedBy(4.dp)) {
            listOf("system" to tr("跟随系统", "System", "AUTO"), "dark" to tr("暗色终端", "Dark", "DIJIANG"), "light" to tr("亮色实验", "Light", "ENDFIELD")).forEach { (mode, title) ->
                val selected = vm.theme == mode
                Box(Modifier.weight(1f).background(if (selected) p.accent else p.panel, RoundedCornerShape(7.dp)).clickable { vm.theme = mode }.padding(vertical = 9.dp), contentAlignment = Alignment.Center) {
                    Text(title, color = if (selected) p.onAccent else p.muted, fontSize = 12.sp, fontWeight = if (selected) FontWeight.Bold else FontWeight.Normal)
                }
            }
        }
        Panel(padding = 0) {
            Box {
                Row(Modifier.fillMaxWidth().clickable { languageMenu = true }.padding(horizontal = 14.dp, vertical = 13.dp), verticalAlignment = Alignment.CenterVertically) {
                    Text(tr("界面语言", "Interface Language", "LANGUAGE"), Modifier.weight(1f), color = p.ink, fontSize = 14.sp)
                    Text(when (vm.lang) { "en" -> "English"; "terra" -> "TERRA"; else -> "简体中文" }, color = p.muted, fontSize = 13.sp, fontFamily = if (vm.lang == "terra") terraFont else FontFamily.Default)
                    Spacer(Modifier.width(6.dp))
                    PoIcon("down", 12, p.muted)
                }
                DropdownMenu(languageMenu, { languageMenu = false }) {
                    listOf("zh" to "简体中文", "en" to "English", "terra" to "TERRA").forEach { (code, title) ->
                        DropdownMenuItem(text = { Text(title, fontFamily = if (code == "terra") terraFont else FontFamily.Default) }, onClick = { vm.lang = code; languageMenu = false }, trailingIcon = { if (vm.lang == code) Text("✓") })
                    }
                }
            }
        }
        SettingsSection(tr("数据、备份与审计", "Data, Backup & Audit", "DATA // AUDIT"))
        Panel(padding = 0) {
            SettingsRow(tr("回收站", "Trash", "TRASH"), "${vm.vault.entries.count { it.trashed }} 项 · ${vm.vault.retention} 天", "trash") { sheet = "trash" }
            HorizontalDivider(color = p.line)
            SettingsRow(tr("备份与恢复", "Backup & Restore", "BACKUP"), ".pobackup / .pokey", "backup") { sheet = "backup" }
            HorizontalDivider(color = p.line)
            Row(verticalAlignment = Alignment.CenterVertically) {
                Box(Modifier.weight(1f)) { SettingsRow(tr("本地操作日志", "Local Audit Log", "AUDIT"), "${vm.vault.logs.size} 条", "safe") { sheet = "logs" } }
                TextButton(onClick = { vm.update(null) { it.copy(logs = emptyList()) } }, enabled = vm.vault.logs.isNotEmpty()) { Text(tr("清理", "Clear", "CLEAR"), color = p.danger, fontSize = 11.sp) }
            }
            HorizontalDivider(color = p.line)
            SettingsRow(tr("关于 ProtoOrigin", "About ProtoOrigin", "ABOUT"), "v${BuildConfig.VERSION_NAME}", "about") { sheet = "about" }
        }
    }
    if (rename) AlertDialog(onDismissRequest = { rename = false }, title = { Text(tr("重命名保险库", "Rename Vault")) }, text = { PoInput(name, { name = it }, "保险库名称") }, confirmButton = {
        TextButton(onClick = {
            val value = name.trim()
            if (value.isEmpty()) vm.notifyUser("请输入保险库名称")
            else if (vm.update("RENAME_VAULT") { it.copy(name = value) }) rename = false
        }) { Text(tr("保存", "Save")) }
    }, dismissButton = { TextButton(onClick = { rename = false }) { Text(tr("取消", "Cancel")) } })
    when (sheet) {
        "password" -> ChangePasswordSheet(vm) { sheet = null }
        "trash" -> SettingsTrashSheet(vm) { sheet = null }
        "backup" -> BackupSheet(vm) { sheet = null }
        "logs" -> SettingsAuditSheet(vm) { sheet = null }
        "about" -> SettingsAboutSheet(vm, close = { sheet = null }, logs = { sheet = "logs" })
    }
}

@Composable
private fun SettingsSection(label: String) {
    Text(label, color = p.faint, fontSize = 11.sp, fontWeight = FontWeight.Bold)
}

@Composable
private fun SettingsRow(title: String, value: String, icon: String? = null, onClick: () -> Unit) {
    Row(Modifier.fillMaxWidth().clickable(onClick = onClick).padding(horizontal = 14.dp, vertical = 13.dp).heightIn(min = 22.dp), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
        if (icon != null) PoIcon(icon, 17, p.muted)
        Text(title, Modifier.weight(1f), color = p.ink, fontSize = 14.sp)
        Text(value, color = p.muted, fontSize = 12.sp)
        PoIcon("right", 13, p.faint)
    }
}

@Composable
private fun SettingsChoice(title: String, value: String, options: List<Pair<Int, String>>, select: (Int) -> Unit) {
    var expanded by remember { mutableStateOf(false) }
    Box {
        SettingsRow(title, value) { expanded = true }
        DropdownMenu(expanded, { expanded = false }) {
            options.forEach { (number, label) -> DropdownMenuItem(text = { Text(label) }, onClick = { select(number); expanded = false }) }
        }
    }
}

@Composable
private fun ChangePasswordSheet(vm: VaultViewModel, close: () -> Unit) {
    var current by remember { mutableStateOf("") }
    var password by remember { mutableStateOf("") }
    var confirm by remember { mutableStateOf("") }
    var error by remember { mutableStateOf<String?>(null) }
    Sheet(tr("修改主密码", "Change Master Password"), close) {
        Text("修改主密码后，将使用新的随机盐值重新加密本地保险库，生物识别自动解锁需重新启用。", color = p.muted, fontSize = 12.sp)
        PoInput(current, { current = it }, "当前主密码", secret = true)
        PoInput(password, { password = it }, "新主密码（至少 4 个字符）", secret = true)
        PoInput(confirm, { confirm = it }, "确认新主密码", secret = true)
        error?.let { Text(it, color = p.danger, fontSize = 12.sp) }
        Action("确认修改主密码", Modifier.fillMaxWidth(), primary = true, enabled = !vm.busy) {
            when {
                password != confirm -> error = "两次输入的新主密码不一致"
                password.codePointCount(0, password.length) < 4 -> error = "主密码至少需要 4 个字符"
                else -> vm.changePassword(current, password) { current = ""; password = ""; confirm = ""; close() }
            }
        }
    }
}

@Composable
fun BackupSheet(vm: VaultViewModel, close: () -> Unit) {
    var snapshot by remember { mutableStateOf<Uri?>(null) }
    var recovery by remember { mutableStateOf<Uri?>(null) }
    var mode by remember { mutableStateOf(false) }
    var pastedRecovery by remember { mutableStateOf("") }
    var password by remember { mutableStateOf("") }
    var newPassword by remember { mutableStateOf("") }
    var confirm by remember { mutableStateOf("") }
    var error by remember { mutableStateOf<String?>(null) }
    val context = LocalContext.current
    val exportSnapshot = rememberLauncherForActivityResult(ActivityResultContracts.CreateDocument("application/octet-stream")) { uri -> if (uri != null) vm.export(uri, recovery = false) }
    val exportRecovery = rememberLauncherForActivityResult(ActivityResultContracts.CreateDocument("application/octet-stream")) { uri -> if (uri != null) vm.export(uri, recovery = true) }
    val importSnapshot = rememberLauncherForActivityResult(ActivityResultContracts.OpenDocument()) { uri -> if (uri != null) { snapshot = uri; error = null } }
    val importRecovery = rememberLauncherForActivityResult(ActivityResultContracts.OpenDocument()) { uri -> if (uri != null) { recovery = uri; pastedRecovery = ""; error = null } }
    val snapshotName = remember(snapshot) {
        snapshot?.let { uri ->
            runCatching {
                context.contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use { cursor -> if (cursor.moveToFirst()) cursor.getString(0) else null }
            }.getOrNull() ?: "已选择快照"
        }
    }
    Sheet(tr("备份与恢复", "Backup & Restore"), close) {
        if (vm.unlocked) {
            SettingsSection("桌面、iOS 与 Android 通用备份 (.pobackup)")
            Panel {
                Text("包含条目、分类及回收站，不包含本机设置、设备凭据和授权。可用主密码或对应的 .pokey 恢复。", color = p.muted, fontSize = 12.sp)
                Spacer(Modifier.height(10.dp))
                Action("导出 .pobackup 加密快照", Modifier.fillMaxWidth(), primary = true, enabled = !vm.busy) { exportSnapshot.launch("protoorigin-backup.pobackup") }
            }
            SettingsSection("恢复凭据 (.pokey)")
            Panel {
                Text("请将 .pokey 恢复密钥与加密快照分开离线存放，切勿上传至公共云盘。", color = p.muted, fontSize = 12.sp)
                Spacer(Modifier.height(10.dp))
                Action("导出 .pokey 文件", enabled = !vm.busy) { exportRecovery.launch("protoorigin-recovery.pokey") }
                Action(if (vm.copied == ".pokey") "已复制" else "复制恢复凭据", enabled = !vm.busy) {
                    runCatching { vm.copy(Backup.credential(vm.vault).decodeToString(), ".pokey") }.onFailure { vm.notifyUser(it.message ?: "无法复制恢复凭据") }
                }
            }
        }
        SettingsSection("恢复为独立的新库 · 保留已有保险库")
        Text("恢复后请重新导出本机恢复凭据，同步需重新配对。", color = p.muted, fontSize = 12.sp)
        Panel {
            Action(snapshotName ?: "选择 .pobackup 或旧版 .poenc", Modifier.fillMaxWidth(), enabled = !vm.busy) { importSnapshot.launch(arrayOf("*/*")) }
            Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                Action("使用主密码", Modifier.weight(1f), primary = !mode, enabled = !vm.busy) { mode = false; error = null }
                Action("使用 .pokey", Modifier.weight(1f), primary = mode, enabled = !vm.busy) { mode = true; error = null }
            }
            if (!mode) PoInput(password, { password = it }, "输入快照对应的主密码", secret = true)
            else {
                Action(if (recovery == null) "选择 .pokey 文件" else "已选择凭据，点击更换", enabled = !vm.busy) { importRecovery.launch(arrayOf("*/*")) }
                PoInput(pastedRecovery, { pastedRecovery = it; if (it.isNotEmpty()) recovery = null }, "或在此粘贴恢复凭据", secret = true, lines = 3)
                PoInput(newPassword, { newPassword = it }, "设置新主密码（至少 4 个字符）", secret = true)
                PoInput(confirm, { confirm = it }, "确认新主密码", secret = true)
            }
            error?.let { Text(it, color = p.danger, fontSize = 12.sp) }
            Action("解密并恢复到本机", Modifier.fillMaxWidth(), primary = true, enabled = snapshot != null && !vm.busy) {
                val selected = snapshot
                when {
                    selected == null -> error = "请选择快照"
                    mode && recovery == null && pastedRecovery.isBlank() -> error = "请选择或粘贴恢复凭据"
                    mode && newPassword != confirm -> error = "两次输入的新密码不一致"
                    mode && newPassword.codePointCount(0, newPassword.length) < 4 -> error = "主密码至少需要 4 个字符"
                    else -> vm.restore(selected, if (mode) newPassword else password, if (mode) recovery else null, done = {
                        password = ""; newPassword = ""; confirm = ""; pastedRecovery = ""; close()
                    }, recoveryText = pastedRecovery.takeIf { mode && it.isNotBlank() })
                }
            }
        }
        if (vm.busy) LinearProgressIndicator(Modifier.fillMaxWidth(), color = p.accent)
    }
}

@Composable
private fun SettingsTrashSheet(vm: VaultViewModel, close: () -> Unit) {
    var deleting by remember { mutableStateOf<Entry?>(null) }
    var empty by remember { mutableStateOf(false) }
    val entries = vm.vault.entries.filter { it.trashed }
    Sheet("回收站（${entries.size} 项）", close, action = { TextButton(onClick = { empty = true }, enabled = entries.isNotEmpty()) { Text("清空", color = p.danger) } }) {
        Panel(padding = 0) {
            SettingsChoice("自动清理周期", "${vm.vault.retention} 天", listOf(7, 15, 30, 90).map { it to "$it 天后自动清除" }) { value ->
                vm.update("SETTING_TRASH_RETENTION") { it.copy(retention = value).purgeExpired() }
            }
        }
        if (entries.isEmpty()) {
            Column(Modifier.fillMaxWidth().padding(vertical = 40.dp), horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(12.dp)) {
                PoIcon("trash", 28, p.faint)
                Text("回收站为空", color = p.muted, fontSize = 14.sp)
            }
        }
        entries.forEach { entry ->
            Panel {
                Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    Column(Modifier.weight(1f)) {
                        Text(entry.name, color = p.ink, fontSize = 14.sp, fontWeight = FontWeight.SemiBold)
                        entry.trashed_at?.let { Text("删除于 ${dateText(it)}", color = p.muted, fontSize = 11.sp) }
                    }
                    Action("恢复") { vm.trash(entry, false) }
                    Action("删除", danger = true) { deleting = entry }
                }
            }
        }
    }
    deleting?.let { entry -> Confirm("永久删除此条目？", "操作将同步至其他设备，无法撤销。", { deleting = null }) {
        if (vm.update("PURGE_ITEM") { it.purge(setOf(entry.id)) }) deleting = null
    } }
    if (empty) Confirm("清空回收站", "清空操作将同步至其他设备，无法撤销。", { empty = false }) {
        if (vm.update("EMPTY_TRASH") { it.purge(entries.map { entry -> entry.id }.toSet()) }) empty = false
    }
}

@Composable
private fun SettingsAuditSheet(vm: VaultViewModel, close: () -> Unit) {
    Sheet("本地操作日志（最近 200 条）", close, action = {
        TextButton(onClick = { vm.update(null) { it.copy(logs = emptyList()) } }, enabled = vm.vault.logs.isNotEmpty()) { Text("清理", color = p.danger) }
    }) {
        if (vm.vault.logs.isEmpty()) Text("暂无本地操作日志", color = p.muted, modifier = Modifier.padding(vertical = 32.dp))
        vm.vault.logs.forEach { log ->
            Panel {
                Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                    Text(log.action, Modifier.weight(1f), fontFamily = FontFamily.Monospace, color = p.marker, fontWeight = FontWeight.Bold, fontSize = 12.sp)
                    Text(dateText(log.time), fontFamily = FontFamily.Monospace, color = p.muted, fontSize = 11.sp)
                }
            }
        }
    }
}

@Composable
private fun SettingsAboutSheet(vm: VaultViewModel, close: () -> Unit, logs: () -> Unit) {
    Sheet(tr("关于 ProtoOrigin", "About ProtoOrigin"), close) {
        Column(Modifier.fillMaxWidth().padding(top = 12.dp), horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(10.dp)) {
            Box(Modifier.background(p.panel, RoundedCornerShape(18.dp)).padding(16.dp)) { PoIcon("crystal", 36, p.volt) }
            Text("ProtoOrigin", color = p.ink, fontSize = 22.sp, fontWeight = FontWeight.Bold)
            Text("协议源石 · 离线优先个人密钥库", color = p.muted, fontSize = 13.sp)
            Text("PROTOCOL-ORIGINIUM", color = p.muted, fontSize = 12.sp, fontFamily = terraFont, letterSpacing = 1.4.sp)
        }
        Panel {
            listOf("当前版本" to "v${BuildConfig.VERSION_NAME} (Android)", "本地加密" to "XChaCha20-Poly1305", "开源协议" to "MIT License", "终末地字体" to "EndfieldByButan (CC BY-NC 4.0)").forEachIndexed { index, (label, value) ->
                if (index > 0) HorizontalDivider(color = p.line)
                Column(Modifier.fillMaxWidth().padding(vertical = 10.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                    Text(label, color = p.muted, fontSize = 13.sp)
                    Text(value, color = p.ink, fontSize = 12.sp, fontFamily = FontFamily.Monospace)
                }
            }
        }
        Action("查看本地操作日志（${vm.vault.logs.size} 条）", Modifier.fillMaxWidth(), onClick = logs)
    }
}
