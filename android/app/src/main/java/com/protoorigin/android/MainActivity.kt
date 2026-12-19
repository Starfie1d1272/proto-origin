package com.protoorigin.android

import android.os.Bundle
import android.view.WindowManager
import androidx.activity.compose.BackHandler
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.activity.viewModels
import androidx.compose.foundation.*
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.core.content.edit
import androidx.core.view.WindowCompat
import androidx.fragment.app.FragmentActivity
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.lifecycleScope
import androidx.lifecycle.repeatOnLifecycle
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

class MainActivity : FragmentActivity() {
    private val vm by viewModels<VaultViewModel>()

    override fun onCreate(state: Bundle?) {
        super.onCreate(state)
        window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
        enableEdgeToEdge()
        lifecycleScope.launch {
            repeatOnLifecycle(Lifecycle.State.RESUMED) {
                var tick = 0
                while (true) {
                    vm.tick()
                    if (vm.unlocked && (vm.vault.session != null || vm.vault.pairing != null)) {
                        if (tick % 15 == 0 || (vm.vault.pairing != null && tick % 3 == 0)) vm.sync.sync(true)
                        if (tick % 3 == 0) vm.sync.receive(tick % 30 == 0)
                        tick++
                    } else tick = 0
                    delay(1000)
                }
            }
        }
        setContent {
            EndfieldTheme(vm) {
                val dark = p.dark
                SideEffect {
                    WindowCompat.getInsetsController(window, window.decorView).apply {
                        isAppearanceLightStatusBars = !dark
                        isAppearanceLightNavigationBars = !dark
                    }
                }
                LaunchedEffect(vm.theme, vm.lang) {
                    getSharedPreferences("display", 0).edit { putString("theme", vm.theme); putString("lang", vm.lang) }
                }
                Box(Modifier.fillMaxSize().background(p.bg).safeDrawingPadding().imePadding(), contentAlignment = Alignment.BottomCenter) {
                    if (vm.unlocked) key(vm.generation) { MainTabs(vm, this@MainActivity) }
                    else UnlockScreen(vm, this@MainActivity)
                    Notice(vm)
                }
            }
        }
    }

    override fun onUserInteraction() { super.onUserInteraction(); vm.activity() }
    override fun onResume() { super.onResume(); vm.resume(this) }
    override fun onStop() { super.onStop(); vm.background() }
    override fun onWindowFocusChanged(hasFocus: Boolean) {
        super.onWindowFocusChanged(hasFocus)
        if (hasFocus) vm.clearExpiredClip()
    }
}

@Composable
private fun MainTabs(vm: VaultViewModel, activity: FragmentActivity) {
    BackHandler(vm.tab != 0) { vm.tab = 0 }
    Column(Modifier.fillMaxSize()) {
        Box(Modifier.weight(1f)) {
            when (vm.tab) {
                0 -> ItemsScreen(vm)
                1 -> CategoriesScreen(vm)
                2 -> SyncScreen(vm, activity)
                3 -> SettingsScreen(vm)
            }
        }
        HorizontalDivider(color = p.line)
        Row(Modifier.fillMaxWidth().background(p.rail)) {
            val titles = listOf(tr("条目","Items","ITEMS"), tr("分类","Categories","FOLDER"),
                tr("同步","Sync","SYNC"), tr("设置","Settings","CONFIG"))
            listOf("all", "folder", "sync", "settings").forEachIndexed { i, icon ->
                val active = vm.tab == i
                Column(Modifier.weight(1f).clickable { vm.tab = i }.padding(top = 9.dp, bottom = 7.dp),
                    horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(4.dp)) {
                    Box(contentAlignment = Alignment.TopEnd) {
                        PoIcon(icon, 20, if (active) p.marker else p.muted)
                        if (i == 2 && vm.sync.pending.isNotEmpty()) Spacer(Modifier.size(7.dp).background(p.accent, CircleShape))
                    }
                    Text(titles[i], fontSize = 10.sp, fontWeight = if (active) FontWeight.Bold else FontWeight.Medium,
                        color = if (active) p.ink else p.muted, fontFamily = if (vm.lang == "terra") terraFont else FontFamily.Default)
                }
            }
        }
    }
}

@Composable
private fun UnlockScreen(vm: VaultViewModel, activity: FragmentActivity) {
    var name by remember(vm.generation) { mutableStateOf("主保险库") }
    var password by remember(vm.generation) { mutableStateOf("") }
    var confirm by remember(vm.generation) { mutableStateOf("") }
    var menu by remember { mutableStateOf(false) }
    var restore by remember { mutableStateOf(false) }
    var join by remember { mutableStateOf(false) }
    val selected = vm.selected
    BoxWithConstraints(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
        val height = maxHeight
        Text("ENDFIELD", Modifier.offset(y = 44.dp), color = p.ink.copy(.055f), fontFamily = terraFont,
            fontSize = 28.sp, letterSpacing = 3.5.sp)
        Column(Modifier.fillMaxWidth().verticalScroll(rememberScrollState()).heightIn(min = height)
            .padding(horizontal = 20.dp).padding(top = 12.dp, bottom = 16.dp), horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.Bottom) {
            if (selected != null) {
                Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                    Text("● " + selected.take(8) + " · 本地加密", Modifier.background(p.panel, CircleShape).padding(12.dp, 7.dp),
                        color = p.ink, fontSize = 12.sp)
                    Spacer(Modifier.weight(1f))
                    if (vm.biometric) Action("生物识别", enabled = !vm.busy) { vm.unlockBiometric(activity) }
                }
            }
            if (selected != null) Spacer(Modifier.height((height - 410.dp).coerceAtLeast(8.dp) / 2f))
            Box(Modifier.size(88.dp).border(1.dp, p.volt.copy(.32f), RoundedCornerShape(24.dp)), contentAlignment = Alignment.Center) {
                Box(Modifier.size(74.dp).background(p.panel, RoundedCornerShape(20.dp))
                    .border(1.5.dp, p.volt, RoundedCornerShape(20.dp)), contentAlignment = Alignment.Center) {
                    PoIcon("crystal", 38, p.volt)
                }
            }
            Spacer(Modifier.height(10.dp))
            Text("ProtoOrigin", fontSize = 28.sp, fontWeight = FontWeight.Bold)
            Spacer(Modifier.height(6.dp))
            Text("协议源石", color = p.muted, fontSize = 13.sp)
            Spacer(Modifier.height(8.dp))
            Text("PROTOCOL-ORIGINIUM", fontFamily = terraFont, fontSize = 12.sp, letterSpacing = 1.4.sp, color = p.muted.copy(.8f))
            Spacer(Modifier.height(24.dp))
            if (selected == null) {
                Panel(border = p.outline, padding = 16) {
                    PoInput(name, { name = it }, "保险库名称（默认主保险库）")
                    PoInput(password, { password = it }, "设置主密码（至少 4 位）", secret = true)
                    PoInput(confirm, { confirm = it }, "确认主密码", secret = true)
                    Action(if (join) "建库并前往配对" else "创建本地加密保险库", Modifier.fillMaxWidth().height(48.dp),
                        primary = true, enabled = !vm.busy) {
                        if (password != confirm) vm.notifyUser("两次输入的主密码不一致")
                        else vm.create(name, password, join)
                    }
                }
            } else {
                Spacer(Modifier.height((height - 410.dp).coerceAtLeast(0.dp) / 2f))
                PoInput(password, { password = it }, tr("主密码", "Master Password"), secret = true, submit = { vm.unlock(password) })
            }
            if (vm.busy) LinearProgressIndicator(Modifier.fillMaxWidth(), color = p.accent)
            Row(horizontalArrangement = Arrangement.spacedBy(20.dp)) {
                Box {
                    Text(tr("切换保险库", "Switch Vault"), Modifier.clickable { menu = true }.padding(vertical = 14.dp),
                        color = p.marker, fontSize = 13.sp)
                    DropdownMenu(menu, { menu = false }) {
                        vm.ids.forEach { id ->
                            DropdownMenuItem(text = { Text("保险库 " + id.take(8)) }, onClick = {
                                menu = false; join = false; vm.select(id); vm.resume(activity)
                            })
                        }
                        DropdownMenuItem(text = { Text("新建本机库") }, onClick = { menu = false; join = false; vm.select(null) })
                        DropdownMenuItem(text = { Text("加入同步库") }, onClick = { menu = false; join = true; vm.select(null) })
                    }
                }
                Text("从文件恢复", Modifier.clickable { restore = true }.padding(vertical = 14.dp), color = p.marker, fontSize = 13.sp)
            }
            Spacer(Modifier.height(10.dp))
            Text("PO-01  //  ORIGINIUM", fontFamily = terraFont, fontSize = 11.sp, letterSpacing = 1.1.sp, color = p.faint)
            Spacer(Modifier.height(8.dp))
            Text("XChaCha20-Poly1305 本地加密 · 支持四端联动", color = p.faint, fontSize = 11.sp)
        }
    }
    if (restore) BackupSheet(vm) { restore = false }
}
