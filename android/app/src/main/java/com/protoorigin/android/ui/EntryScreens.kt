package com.protoorigin.android

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.lifecycle.compose.collectAsStateWithLifecycle

@Composable
private fun templateLabel(template: Template): String = if (language == "en") template.label.last() else template.label.first()

@Composable
private fun fieldLabel(field: Field, template: Template): String {
    val definition = field.role ?: template.fields.firstOrNull { it.key == field.id }
    return definition?.label?.let { if (language == "en") it.last() else it.first() } ?: field.label
}

@Composable
private fun groupLabel(group: String): String = when (group) {
    "account" -> tr("账号与验证", "Accounts & Auth", "ACCOUNT")
    "developer" -> tr("开发与连接", "Dev & Connections", "DEV-OPS")
    "personal" -> tr("身份与财务", "Identity & Finance", "IDENTITY")
    else -> tr("笔记与其他", "Notes & Other", "ARCHIVE")
}

@Composable
fun ItemsScreen(vm: VaultViewModel) {
    var selected by remember(vm.generation) { mutableStateOf<String?>(null) }
    var picker by remember(vm.generation) { mutableStateOf(false) }
    var editingTemplate by remember(vm.generation) { mutableStateOf<Template?>(null) }
    var original by remember(vm.generation) { mutableStateOf<Entry?>(null) }
    val entries = remember(vm.vault, vm.query, vm.folder, vm.group, vm.lang) {
        vm.vault.filteredEntries(vm.query, vm.folder, vm.group, vm.lang)
    }
    val (tokens, others) = remember(entries) { entries.partition { it.totpSecret != null } }
    LazyColumn(Modifier.fillMaxSize(), contentPadding = PaddingValues(16.dp, 8.dp, 16.dp, 20.dp),
        verticalArrangement = Arrangement.spacedBy(10.dp)) {
        item {
            Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                    Box(Modifier.weight(1f)) {
                        Row(Modifier.background(p.panel, RoundedCornerShape(30.dp))
                            .border(1.dp, p.line, RoundedCornerShape(30.dp)).padding(10.dp, 6.dp),
                            verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                            Spacer(Modifier.size(7.dp).background(p.ok, RoundedCornerShape(7.dp)))
                            Text("${vm.vault.name} · ${tr("已解锁", "Unlocked")}", color = p.ink, fontSize = 12.sp,
                                maxLines = 1, overflow = TextOverflow.Ellipsis, modifier = Modifier.weight(1f, false))
                            PoIcon("down", 12, p.muted)
                        }
                    }
                    Spacer(Modifier.width(6.dp))
                    IconAction("lock", tr("立即锁定", "Lock Now")) { vm.lock() }
                    Spacer(Modifier.width(8.dp))
                    IconAction("plus", tr("新建条目", "New Item"), primary = true) { original = null; picker = true }
                }
                Title("VAULT", "ALL ITEMS", tr("全部条目", "All Items", "ALL ITEMS"), vm.vault.entries.count { !it.trashed })
                PoInput(vm.query, { vm.query = it }, tr("搜索条目、模板、字段…", "Search items, templates, fields…", "SEARCH VAULT"), search = true)
                Row(Modifier.horizontalScroll(rememberScrollState()), horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                    vm.folder?.let { id -> Capsule(vm.vault.categoryName(id), true) { vm.folder = null } }
                    Capsule(tr("全部", "All", "ALL"), vm.group == null && vm.folder == null) { vm.group = null; vm.folder = null }
                    listOf("account", "developer", "personal", "records").forEach { group ->
                        Capsule(groupLabel(group), vm.group == group) { vm.group = group; vm.folder = null }
                    }
                }
                if (entries.isEmpty()) {
                    val empty = vm.vault.entries.none { !it.trashed }
                    Panel(Modifier.fillMaxWidth()) {
                        Column(Modifier.fillMaxWidth().padding(vertical = 20.dp), horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(12.dp)) {
                            PoIcon("all", 28, p.faint)
                            Text(if (empty) tr("暂无密钥条目", "No Items Yet") else tr("未找到匹配条目", "No Matching Items"), color = p.ink, fontSize = 15.sp, fontWeight = FontWeight.Medium)
                            Text(if (empty) tr("点击右上角 + 或下方按钮创建第一条本地加密凭据", "Create your first encrypted credential using +") else tr("请尝试调整搜索词或分类筛选", "Try another search or category"), color = p.muted, fontSize = 12.sp)
                            if (empty) Action(tr("＋ 新建第一个条目", "+ Create First Item"), primary = true) { original = null; picker = true }
                        }
                    }
                }
            }
        }
        if (tokens.isNotEmpty()) item {
            Text(tr("动态口令", "2FA", "AUTH // TOTP"), color = p.faint, fontSize = 11.sp, fontWeight = FontWeight.Bold)
        }
        items(tokens, key = { it.id }) { entry -> EntryCard(vm, entry) { selected = entry.id } }
        if (others.isNotEmpty()) item {
            Text(tr("全部条目", "All Items", "ALL ITEMS"), color = p.faint, fontSize = 11.sp, fontWeight = FontWeight.Bold)
        }
        items(others, key = { it.id }) { entry -> EntryCard(vm, entry) { selected = entry.id } }
    }
    selected?.let { id ->
        val entry = vm.vault.entries.firstOrNull { it.id == id && !it.trashed }
        if (entry != null) ItemDetail(vm, entry, close = { selected = null }, edit = {
            original = entry; editingTemplate = Templates.get(entry.templateId)
        })
    }
    if (picker) TemplatePicker(close = { picker = false }) { template -> picker = false; original = null; editingTemplate = template }
    editingTemplate?.let { template -> ItemEditor(vm, template, original) { editingTemplate = null; original = null } }
}

@Composable
private fun Capsule(label: String, active: Boolean, click: () -> Unit) {
    val shape = RoundedCornerShape(32.dp)
    Text(label, Modifier.clip(shape).background(if (active) p.accent else p.panel)
        .border(1.dp, p.line, shape).clickable(onClick = click).padding(12.dp, 6.dp),
        color = if (active) p.onAccent else p.muted, fontSize = 12.sp,
        fontWeight = if (active) FontWeight.Bold else FontWeight.Medium)
}

@Composable
private fun EntryCard(vm: VaultViewModel, entry: Entry, open: () -> Unit) {
    val template = Templates.get(entry.templateId)
    val code = entry.totpSecret?.let { seed ->
        val time by vm.clock.collectAsStateWithLifecycle()
        totp(seed, time)
    }
    Panel(Modifier.fillMaxWidth().clickable(onClick = open), padding = 12) {
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
            Box(Modifier.clip(RoundedCornerShape(10.dp)).background(p.soft).padding(9.dp)) { PoIcon(template.icon, 18, if (!p.dark) p.ink else if (code != null) p.volt else p.accent) }
            Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                Text(entry.name, color = p.ink, fontSize = 14.sp, fontWeight = FontWeight.Medium, maxLines = 1, overflow = TextOverflow.Ellipsis)
                Text("${templateLabel(template)} · ${vm.vault.categoryName(entry.category)}", color = p.muted, fontSize = 11.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
            }
            if (code != null) {
                Column(Modifier.clickable { vm.copy(code.first, entry.name) }.padding(4.dp), horizontalAlignment = Alignment.End) {
                    Text(if (code.first.length == 6) code.first.take(3) + " " + code.first.drop(3) else code.first, color = p.marker, fontFamily = FontFamily.Monospace, fontSize = 15.sp, fontWeight = FontWeight.Bold)
                    Text("${code.second}s", color = p.ok, fontSize = 10.sp, fontFamily = FontFamily.Monospace)
                }
            } else if (entry.templateId == "totp") {
                Text(tr("种子无效", "Invalid Seed"), color = p.danger, fontSize = 11.sp)
            } else {
                val login = entry.kind == "login"
                IconAction("copy", if (login) tr("仅复制密码", "Copy password only") else tr("复制", "Copy")) {
                    vm.copy(entry.fields.firstOrNull { it.secret && !it.value.isNullOrEmpty() }?.value ?: entry.name, entry.name)
                }
                if (login) {
                    val label = tr("账号密码", "Username and password")
                    val missing = tr("账号或密码未填写", "Missing username or password")
                    Action(tr("复制账号密码", "Copy login")) {
                        val text = entry.loginClipboardText(vm.lang)
                        if (text == null) vm.notifyUser(missing) else vm.copy(text, label)
                    }
                }
            }
        }
    }
}

@Composable
private fun ItemDetail(vm: VaultViewModel, entry: Entry, close: () -> Unit, edit: () -> Unit) {
    val template = Templates.get(entry.templateId)
    var revealed by remember(entry.id) { mutableStateOf(emptySet<String>()) }
    var sending by remember { mutableStateOf(false) }
    Sheet(tr("条目详情", "Item Detail", "DETAIL"), close, action = { Action(tr("编辑", "Edit", "EDIT"), onClick = edit) }) {
        Panel(border = p.outline) {
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                Box(Modifier.clip(RoundedCornerShape(12.dp)).border(1.dp, p.volt, RoundedCornerShape(12.dp)).background(p.soft).padding(12.dp)) { PoIcon(template.icon, 24, if (p.dark) p.volt else p.ink) }
                Column(verticalArrangement = Arrangement.spacedBy(5.dp)) {
                    Eyebrow("DETAIL", entry.templateId.uppercase())
                    Text(entry.name, color = p.ink, fontWeight = FontWeight.Bold, fontSize = 17.sp)
                    Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                        Text(templateLabel(template), Modifier.background(p.selected, RoundedCornerShape(6.dp)).padding(8.dp, 2.dp),
                            color = if (p.dark) p.accent else p.ink, fontSize = 11.sp)
                        Text(vm.vault.categoryName(entry.category), Modifier.background(p.soft, RoundedCornerShape(6.dp)).padding(8.dp, 2.dp),
                            color = p.muted, fontSize = 11.sp)
                    }
                }
            }
        }
        if (vm.copied != null && vm.remaining > 0) Panel(color = p.okBg, border = p.ok, padding = 10) {
            Text(tr("已复制${vm.copied} · ${vm.remaining}s 后自动清空剪贴板", "Copied ${vm.copied} · Clears in ${vm.remaining}s"), color = p.ok, fontSize = 12.sp)
        }
        if (vm.vault.push && vm.linked != null) {
            Box {
                Action(tr("选择字段并发送至 ${vm.linked?.label}", "Choose Field to Send to ${vm.linked?.label}"), modifier = Modifier.fillMaxWidth()) { sending = true }
                DropdownMenu(expanded = sending, onDismissRequest = { sending = false }) {
                    entry.fields.filter { !it.value.isNullOrEmpty() }.forEach { field ->
                        DropdownMenuItem(text = { Text(fieldLabel(field, template)) }, onClick = { sending = false; vm.sendField(field.value!!) })
                    }
                }
            }
        }
        Panel(padding = 14) {
            entry.fields.filter { !it.value.isNullOrEmpty() }.forEach { field ->
                val label = fieldLabel(field, template)
                DetailField(label, field.value!!, field.secret, field.secret || (field.role ?: template.fields.find { it.key == field.id })?.mono == true, field.id in revealed,
                    reveal = { revealed = if (field.id in revealed) revealed - field.id else revealed + field.id }, copy = { vm.copy(field.value!!, label) })
            }
            entry.notes?.takeIf { it.isNotEmpty() }?.let { notes ->
                val label = tr("附加信息 / 备注", "Additional Info / Notes")
                DetailField(label, notes, false, true, true, reveal = {}, copy = { vm.copy(notes, label) })
            }
        }
        Panel {
            val journal = vm.vault.journal
            val status = when { vm.vault.session == null -> tr("仅本机", "Local Only"); journal.conflicts.containsKey(entry.id) -> tr("待解决冲突", "Conflict"); entry.id in journal.dirty || journal.inflight?.id == entry.id -> tr("待上传", "Pending Upload"); else -> tr("已同步", "Synced") }
            DetailStatus(tr("端到端同步状态", "E2EE Sync", "E2EE SYNC"), status)
            DetailStatus(tr("最近修改", "Updated", "UPDATED"), vm.vault.modified[entry.id]?.let(::dateText) ?: "—")
            DetailStatus(tr("字段级 MCP 授权", "Field MCP Grant", "MCP GRANT"), tr("在「设备与联动」中管理", "Manage in Devices & Sync"))
        }
        Action(tr("移入回收站", "Move to Trash", "TRASH"), modifier = Modifier.fillMaxWidth(), danger = true) { if (vm.trash(entry, true)) close() }
    }
}

@Composable
private fun DetailField(label: String, value: String, secret: Boolean, mono: Boolean, revealed: Boolean, reveal: () -> Unit, copy: () -> Unit) {
    Row(Modifier.fillMaxWidth().padding(vertical = 10.dp), verticalAlignment = Alignment.CenterVertically) {
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(3.dp)) {
            Text(label, color = p.muted, fontSize = 11.sp)
            Text(if (secret && !revealed) "•".repeat(value.length.coerceIn(8, 24)) else value, color = p.ink, fontSize = 13.sp, maxLines = 3, overflow = TextOverflow.Ellipsis, fontFamily = if (mono) FontFamily.Monospace else FontFamily.Default)
        }
        if (secret) IconAction(if (revealed) "eye-off" else "eye", tr("切换可见性", "Toggle Visibility"), onClick = reveal)
        IconAction("copy", tr("复制", "Copy"), onClick = copy)
    }
}

@Composable
private fun DetailStatus(label: String, value: String) {
    Row(Modifier.fillMaxWidth().padding(vertical = 4.dp), verticalAlignment = Alignment.CenterVertically) {
        Text(label, color = p.muted, fontSize = 12.sp, modifier = Modifier.weight(1f))
        Text(value, color = p.ink, fontSize = 11.sp)
    }
}

@Composable
private fun TemplatePicker(close: () -> Unit, choose: (Template) -> Unit) {
    var search by remember { mutableStateOf("") }
    Sheet(tr("选择条目模板", "Select Template", "TEMPLATE"), close, action = { Text("${Templates.all.size} ${tr("类", "Types")}", color = p.marker, fontSize = 11.sp) }) {
        Eyebrow("TEMPLATE", "${Templates.all.size} TYPES")
        PoInput(search, { search = it }, tr("搜索模板：SSH、CVV、Wi-Fi、2FA…", "Search: SSH, CVV, Wi-Fi, 2FA…", "FILTER TEMPLATE"), search = true)
        val query = search.trim()
        listOf("account", "developer", "personal", "records").forEach { group ->
            val templates = Templates.all.filter { it.group == group && (query.isEmpty() || it.label.any { label -> label.contains(query, true) } || it.keywords.contains(query, true) || it.id.contains(query, true)) }
            if (templates.isNotEmpty()) {
                Text(groupLabel(group), color = p.faint, fontSize = 11.sp, fontWeight = FontWeight.Bold)
                templates.chunked(2).forEach { pair ->
                    Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        pair.forEach { template ->
                            Panel(Modifier.weight(1f).clickable { choose(template) }, color = p.soft, padding = 10) {
                                Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                                    PoIcon(template.icon, 16, p.muted)
                                    Text(templateLabel(template), color = p.ink, fontSize = 12.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
                                }
                            }
                        }
                        if (pair.size == 1) Spacer(Modifier.weight(1f))
                    }
                }
            }
        }
    }
}

@Composable
private fun ItemEditor(vm: VaultViewModel, template: Template, original: Entry?, close: () -> Unit) {
    var item by remember(template.id, original?.id) {
        var draft = original ?: template.draft().copy(category = vm.folder?.takeUnless { it == "uncategorized" })
        if (draft.category != null && vm.vault.categories.none { it.id == draft.category && !it.deleted }) draft = draft.copy(category = null)
        if (draft.fields.isEmpty()) draft = draft.copy(fields = listOf(Field(uuid(), "", "secret", "")))
        else if (original != null && template.tag != null) {
            val present = draft.fields.mapNotNull { it.role?.key }.toSet()
            draft = draft.copy(fields = draft.fields + template.draft().fields.filter { it.role?.key !in present })
        }
        mutableStateOf(draft)
    }
    var categoryMenu by remember { mutableStateOf(false) }
    Sheet(if (original == null) tr("新建条目", "New Item") else tr("编辑条目", "Edit Item"), close, action = {
        Action(tr("保存到本机", "Save", "COMMIT"), enabled = !vm.busy) { if (vm.saveEntry(item, original)) close() }
    }) {
        Text(templateLabel(template), color = p.marker, fontWeight = FontWeight.Bold, fontSize = 18.sp)
        Text(if (language == "en") template.description.last() else template.description.first(), color = p.muted, fontSize = 12.sp)
        val example = if (language == "en") template.nameExample.last() else template.nameExample.first()
        PoInput(item.name, { item = item.copy(name = it) }, tr("条目名称 · $example", "Item Name · $example"))
        Box {
            Action(tr("所属分类", "Category") + " · " + vm.vault.categoryName(item.category)) { categoryMenu = true }
            DropdownMenu(categoryMenu, { categoryMenu = false }) {
                vm.vault.visibleCategories.forEach { category -> DropdownMenuItem(text = { Text(category.name) }, onClick = {
                    item = item.copy(category = category.id.takeUnless { it == "uncategorized" }); categoryMenu = false
                }) }
            }
        }
        item.fields.forEach { field ->
            key(field.id) {
                val definition = field.role ?: template.fields.firstOrNull { it.key == field.id }
                fun changeField(change: Field) { item = item.copy(fields = item.fields.map { if (it.id == change.id) change else it }) }
                Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                    if (definition != null) Text(fieldLabel(field, template), color = p.muted, fontSize = 13.sp)
                    else {
                        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                            PoInput(field.label, { changeField(field.copy(label = it)) }, tr("字段名称", "Field Name"), modifier = Modifier.weight(1f))
                            Text(tr("保密", "Secret"), color = p.muted, fontSize = 11.sp)
                            Switch(field.secret, { changeField(field.copy(mode = if (it) "secret" else "text")) })
                            IconAction("trash", tr("删除字段", "Remove Field")) { item = item.copy(fields = item.fields.filterNot { it.id == field.id }) }
                        }
                    }
                    val hint = definition?.placeholder?.let { if (language == "en") it.last() else it.first() } ?: tr("字段内容", "Field Value")
                    PoInput(field.value ?: "", { changeField(field.copy(value = it)) }, hint, secret = field.secret, mono = definition?.mono == true,
                        lines = if (field.mode == "multiline") 4 else (definition?.lines ?: 1))
                }
            }
        }
        if (item.kind == "custom") Action(tr("添加自定义字段", "Add Custom Field")) { item = item.copy(fields = item.fields + Field(uuid(), "", "secret", "")) }
        PoInput(item.notes ?: "", { item = item.copy(notes = it) }, tr("附加信息 / 备注", "Additional Info / Notes"), lines = 4)
    }
}

@Composable
fun CategoriesScreen(vm: VaultViewModel) {
    var showEditor by remember { mutableStateOf(false) }
    var editing by remember { mutableStateOf<Category?>(null) }
    var name by remember { mutableStateOf("") }
    var deleting by remember { mutableStateOf<Category?>(null) }
    var purging by remember { mutableStateOf<Entry?>(null) }
    var menu by remember { mutableStateOf<String?>(null) }
    Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(horizontal = 16.dp).padding(top = 12.dp, bottom = 20.dp), verticalArrangement = Arrangement.spacedBy(14.dp)) {
        Title("VAULT", "FOLDERS & TRASH", tr("分类", "Categories", "FOLDER"), action = {
            TextButton(onClick = { editing = null; name = ""; showEditor = true }) { Text(tr("＋ 新建分类", "+ New Category"), color = p.marker) }
        })
        Panel(padding = 0) {
            vm.vault.visibleCategories.forEachIndexed { index, category ->
                if (index > 0) HorizontalDivider(color = p.line)
                Row(Modifier.fillMaxWidth().heightIn(min = 50.dp), verticalAlignment = Alignment.CenterVertically) {
                    Row(Modifier.weight(1f).clickable { vm.group = null; vm.folder = category.id; vm.tab = 0 }.padding(start = 14.dp, top = 8.dp, bottom = 8.dp), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                        PoIcon("folder", 17, p.marker)
                        Text(category.name, color = p.ink, fontSize = 14.sp, fontWeight = FontWeight.Medium, modifier = Modifier.weight(1f))
                        val count = vm.vault.entries.count { entry ->
                            val visibleId = entry.category?.takeIf { id -> vm.vault.categories.any { it.id == id && !it.deleted } } ?: "uncategorized"
                            !entry.trashed && visibleId == category.id
                        }
                        Text(count.toString(), color = p.muted, fontFamily = FontFamily.Monospace, fontSize = 12.sp)
                        PoIcon("right", 13, p.faint)
                    }
                    Box {
                        TextButton(onClick = { menu = category.id }) { Text("···", color = p.muted, fontSize = 18.sp) }
                        DropdownMenu(menu == category.id, { menu = null }) {
                            DropdownMenuItem(text = { Text(tr("重命名", "Rename")) }, onClick = { menu = null; editing = category; name = category.name; showEditor = true })
                            if (category.id != "uncategorized") DropdownMenuItem(text = { Text(tr("删除分类", "Delete Category"), color = p.danger) }, onClick = { menu = null; deleting = category })
                        }
                    }
                }
            }
        }
        val trash = vm.vault.entries.filter { it.trashed }
        Row(verticalAlignment = Alignment.CenterVertically) {
            Text(tr("回收站", "Trash", "TRASH"), color = p.faint, fontSize = 12.sp, fontWeight = FontWeight.Bold)
            Spacer(Modifier.weight(1f))
            Text(tr("${trash.size} 项 · ${vm.vault.retention} 天保留", "${trash.size} Items · ${vm.vault.retention} Days"), color = p.muted, fontSize = 11.sp)
        }
        if (trash.isEmpty()) Panel {
            Row(horizontalArrangement = Arrangement.spacedBy(10.dp), verticalAlignment = Alignment.CenterVertically) {
                PoIcon("trash", 16, p.faint)
                Text(tr("回收站为空", "Trash Is Empty"), color = p.muted, fontSize = 13.sp)
            }
        }
        trash.forEach { entry ->
            Panel {
                Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                    Column(Modifier.weight(1f)) {
                        Text(entry.name, color = p.ink, fontSize = 14.sp)
                        Text(vm.vault.categoryName(entry.category), color = p.muted, fontSize = 11.sp)
                    }
                    Action(tr("恢复", "Restore")) { vm.trash(entry, false) }
                    IconAction("trash", tr("永久删除", "Delete Permanently")) { purging = entry }
                }
            }
        }
    }
    if (showEditor) AlertDialog(onDismissRequest = { showEditor = false }, title = { Text(if (editing == null) tr("新建分类", "New Category") else tr("重命名分类", "Rename Category")) },
        text = { Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
            PoInput(name, { name = it }, tr("分类名称", "Category Name"))
            if (editing?.id == "uncategorized") Text(tr("默认分类名称仅在本机生效，留空可恢复默认名称。", "This name applies locally. Leave empty to restore the default."), fontSize = 12.sp)
        } }, confirmButton = { Action(tr("保存", "Save")) { if (vm.update("SAVE_CATEGORY") { it.saveCategory(editing?.id, name) }) showEditor = false } }, dismissButton = { Action(tr("取消", "Cancel")) { showEditor = false } })
    deleting?.let { category -> Confirm(tr("删除分类", "Delete Category"), tr("删除「${category.name}」后，条目将归入「${vm.vault.unassigned}」，回收站中的条目也会保留。", "Items in ${category.name} will move to ${vm.vault.unassigned}, including trash."), { deleting = null }) {
        if (vm.update("DELETE_CATEGORY") { it.deleteCategory(category.id) }) deleting = null
    } }
    purging?.let { entry -> Confirm(tr("永久删除条目", "Delete Permanently"), tr("永久删除「${entry.name}」将同步到其他设备，无法撤销。", "Permanently deleting ${entry.name} will sync to other devices and cannot be undone."), { purging = null }) {
        if (vm.update("PURGE_ITEM") { it.purge(setOf(entry.id)) }) purging = null
    } }
}
