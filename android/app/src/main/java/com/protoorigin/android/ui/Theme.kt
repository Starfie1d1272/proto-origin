package com.protoorigin.android

import androidx.compose.foundation.*
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.input.pointer.PointerEventPass
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.*
import androidx.compose.ui.text.input.*
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import androidx.compose.ui.window.SecureFlagPolicy

class Palette(val dark: Boolean) {
    val bg = Color(if (dark) 0xFF15171B else 0xFFF8F7F3)
    val panel = Color(if (dark) 0xFF1C1F25 else 0xFFFFFFFF)
    val soft = Color(if (dark) 0xFF242830 else 0xFFF5F4EF)
    val rail = Color(if (dark) 0xFF101216 else 0xFFFFFFFF)
    val ink = Color(if (dark) 0xFFF3F4F6 else 0xFF191919)
    val muted = Color(if (dark) 0xFF9AA0AB else 0xFF686B70)
    val faint = Color(if (dark) 0xFF6C727E else 0xFF9B9EA4)
    val line = if (dark) Color.White.copy(.10f) else ink.copy(.08f)
    val outline = if (dark) Color.White.copy(.24f) else ink.copy(.14f)
    val accent = Color(0xFFFFD800)
    val volt = Color(0xFFCBFF40)
    val onAccent = Color(0xFF111214)
    val selected = if (dark) accent.copy(.13f) else Color(0xFFFFF6BD)
    val marker = if (dark) accent else Color(0xFFA87E00)
    val ok = Color(if (dark) 0xFF48D2A0 else 0xFF1D9A6C)
    val okBg = ok.copy(if (dark) .13f else .11f)
    val warn = Color(if (dark) 0xFFF5A623 else 0xFFB77400)
    val danger = Color(if (dark) 0xFFF96F68 else 0xFFC63832)
    val dangerBg = Color(0xFFF96F68).copy(if (dark) .15f else .14f)
}

val terraFont = FontFamily(Font(R.font.endfield))
private val LocalPalette = staticCompositionLocalOf { Palette(true) }
private val LocalVault = staticCompositionLocalOf<VaultViewModel> { error("缺少保险库上下文") }
val p: Palette @Composable get() = LocalPalette.current
val language: String @Composable get() = LocalVault.current.lang

@Composable
fun tr(zh: String, en: String, terra: String = zh) = when (language) {
    "en" -> en
    "terra" -> terra
    else -> zh
}

@Composable
fun EndfieldTheme(vm: VaultViewModel, content: @Composable () -> Unit) {
    val dark = vm.theme == "dark" || (vm.theme == "system" && isSystemInDarkTheme())
    val palette = remember(dark) { Palette(dark) }
    val colors = (if (dark) darkColorScheme() else lightColorScheme()).copy(
        primary = palette.marker, onPrimary = palette.onAccent, background = palette.bg,
        surface = palette.panel, onSurface = palette.ink, surfaceContainer = palette.panel,
        surfaceContainerHigh = palette.soft, onSurfaceVariant = palette.muted,
        secondaryContainer = palette.accent, onSecondaryContainer = palette.onAccent,
        outline = palette.outline, outlineVariant = palette.line, error = palette.danger
    )
    MaterialTheme(colorScheme = colors) {
        CompositionLocalProvider(LocalPalette provides palette, LocalVault provides vm, LocalContentColor provides palette.ink) {
            CompositionLocalProvider(LocalTextStyle provides TextStyle(fontSize = 14.sp), content = content)
        }
    }
}

@Composable
fun PoIcon(name: String, size: Int = 18, tint: Color = p.marker, description: String? = null) {
    val resource = when (name) {
        "about" -> R.drawable.po_about
        "all" -> R.drawable.po_all
        "app" -> R.drawable.po_app
        "backup" -> R.drawable.po_backup
        "bank" -> R.drawable.po_bank
        "card" -> R.drawable.po_card
        "certificate" -> R.drawable.po_certificate
        "copy" -> R.drawable.po_copy
        "crystal" -> R.drawable.po_crystal
        "custom" -> R.drawable.po_custom
        "database" -> R.drawable.po_database
        "down" -> R.drawable.po_down
        "edit" -> R.drawable.po_edit
        "eye-off" -> R.drawable.po_eye_off
        "eye" -> R.drawable.po_eye
        "fingerprint" -> R.drawable.po_fingerprint
        "folder" -> R.drawable.po_folder
        "identity" -> R.drawable.po_identity
        "license" -> R.drawable.po_license
        "lock" -> R.drawable.po_lock
        "login" -> R.drawable.po_login
        "mcp" -> R.drawable.po_mcp
        "note" -> R.drawable.po_note
        "plus" -> R.drawable.po_plus
        "recovery" -> R.drawable.po_recovery
        "right" -> R.drawable.po_right
        "rsa" -> R.drawable.po_rsa
        "safe" -> R.drawable.po_safe
        "search" -> R.drawable.po_search
        "server" -> R.drawable.po_server
        "settings" -> R.drawable.po_settings
        "sync" -> R.drawable.po_sync
        "theme-dark" -> R.drawable.po_theme_dark
        "theme-light" -> R.drawable.po_theme_light
        "theme-system" -> R.drawable.po_theme_system
        "token" -> R.drawable.po_token
        "totp" -> R.drawable.po_totp
        "trash" -> R.drawable.po_trash
        "uncategorized" -> R.drawable.po_uncategorized
        "wifi" -> R.drawable.po_wifi
        else -> R.drawable.po_custom
    }
    Icon(painterResource(resource), description, Modifier.size(size.dp), tint = tint)
}

@Composable
fun Eyebrow(terra: String, suffix: String) {
    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
        Text("↘", color = p.marker, fontSize = 11.sp)
        Text(terra, fontFamily = terraFont, color = p.muted, fontSize = 11.sp, letterSpacing = 1.2.sp)
        Text("// $suffix", fontFamily = FontFamily.Monospace, color = p.muted, fontSize = 10.sp)
    }
}

@Composable
fun Title(terra: String, suffix: String, title: String, count: Int? = null, action: @Composable RowScope.() -> Unit = {}) {
    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        Eyebrow(terra, suffix)
        Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
            Column(Modifier.width(3.dp).height(24.dp).clip(RoundedCornerShape(2.dp))) {
                listOf(Color(0xFFE84C88), Color(0xFF48D2A0), p.accent).forEach {
                    Spacer(Modifier.fillMaxWidth().weight(1f).background(it))
                }
            }
            Spacer(Modifier.width(9.dp))
            Text(title, fontSize = 25.sp, fontWeight = FontWeight.Bold, color = p.ink,
                fontFamily = if (language == "terra") terraFont else FontFamily.Default)
            if (count != null) Text(count.toString(), Modifier.padding(start = 10.dp)
                .background(p.soft, RoundedCornerShape(16.dp)).padding(8.dp, 2.dp),
                fontSize = 12.sp, color = p.muted, fontFamily = FontFamily.Monospace)
            Spacer(Modifier.weight(1f))
            action()
        }
    }
}

@Composable
fun Panel(modifier: Modifier = Modifier, color: Color = p.panel, border: Color = p.line, padding: Int = 14,
          content: @Composable ColumnScope.() -> Unit) {
    val shape = RoundedCornerShape(13.dp)
    Column(modifier.fillMaxWidth().clip(shape).background(color).border(1.dp, border, shape).padding(padding.dp),
        verticalArrangement = Arrangement.spacedBy(if (padding == 0) 0.dp else 8.dp), content = content)
}

@Composable
fun Action(label: String, modifier: Modifier = Modifier, primary: Boolean = false, danger: Boolean = false,
           enabled: Boolean = true, onClick: () -> Unit) {
    val bg = when { danger -> p.dangerBg; primary -> p.accent; else -> p.soft }
    val fg = when { danger -> p.danger; primary -> p.onAccent; else -> p.ink }
    Box(modifier.heightIn(min = 36.dp).clip(RoundedCornerShape(10.dp))
        .background(if (enabled) bg else bg.copy(.4f)).clickable(enabled = enabled, onClick = onClick)
        .padding(horizontal = 12.dp, vertical = 8.dp), contentAlignment = Alignment.Center) {
        Text(label, color = if (enabled) fg else p.faint, fontSize = 13.sp, fontWeight = FontWeight.SemiBold,
            fontFamily = if (language == "terra" && label.matches(Regex("[A-Z ]+"))) terraFont else FontFamily.Default)
    }
}

@Composable
fun IconAction(icon: String, description: String, primary: Boolean = false, onClick: () -> Unit) {
    Box(Modifier.size(36.dp).clip(RoundedCornerShape(10.dp)).background(if (primary) p.accent else p.panel)
        .clickable(onClick = onClick), contentAlignment = Alignment.Center) {
        PoIcon(icon, 17, if (primary) p.onAccent else p.muted, description)
    }
}

@Composable
fun PoInput(value: String, onChange: (String) -> Unit, hint: String, modifier: Modifier = Modifier,
            secret: Boolean = false, lines: Int = 1, search: Boolean = false, mono: Boolean = false, submit: (() -> Unit)? = null) {
    val vm = LocalVault.current
    var visible by remember { mutableStateOf(false) }
    val shape = RoundedCornerShape(10.dp)
    Row(modifier.fillMaxWidth().heightIn(min = if (secret) 46.dp else 42.dp)
        .background(p.soft, shape).border(1.dp, p.line, shape).padding(horizontal = 13.dp, vertical = 4.dp),
        verticalAlignment = Alignment.CenterVertically) {
        if (search) {
            PoIcon("search", 16, p.faint)
            Spacer(Modifier.width(8.dp))
        }
        BasicTextField(value, { vm.activity(); onChange(it) }, Modifier.weight(1f).padding(vertical = 5.dp),
            singleLine = lines == 1, minLines = lines, maxLines = if (lines == 1) 1 else 10,
            textStyle = TextStyle(fontSize = if (mono) 13.sp else 14.sp, color = p.ink,
                fontFamily = if (mono) FontFamily.Monospace else FontFamily.Default),
            cursorBrush = SolidColor(p.marker),
            visualTransformation = if (secret && !visible) PasswordVisualTransformation() else VisualTransformation.None,
            keyboardOptions = KeyboardOptions(autoCorrectEnabled = false,
                keyboardType = if (secret) KeyboardType.Password else KeyboardType.Text,
                imeAction = if (submit != null) ImeAction.Go else ImeAction.Default),
            keyboardActions = KeyboardActions(onGo = { submit?.invoke() }),
            decorationBox = { inner ->
                Box {
                    if (value.isEmpty()) Text(hint, color = p.faint, fontSize = 13.sp)
                    inner()
                }
            })
        if (secret) Box(Modifier.size(32.dp).clickable { visible = !visible }, contentAlignment = Alignment.Center) {
            PoIcon(if (visible) "eye-off" else "eye", 16, p.muted, "切换可见性")
        }
        if (submit != null && value.isNotEmpty()) IconAction("right", "解锁", onClick = submit)
    }
}

@Composable
fun Notice(vm: VaultViewModel) {
    vm.message?.let {
        Text(it, Modifier.padding(16.dp).background(p.accent, RoundedCornerShape(20.dp)).padding(16.dp, 10.dp),
            color = p.onAccent, fontSize = 13.sp)
    }
}

@Composable
fun Sheet(title: String, close: () -> Unit, action: @Composable RowScope.() -> Unit = {},
          content: @Composable ColumnScope.() -> Unit) {
    val vm = LocalVault.current
    Dialog(onDismissRequest = close, properties = DialogProperties(usePlatformDefaultWidth = false,
        securePolicy = SecureFlagPolicy.SecureOn, decorFitsSystemWindows = false)) {
        Box(Modifier.fillMaxSize().background(p.bg).safeDrawingPadding().imePadding().pointerInput(vm) {
            awaitPointerEventScope {
                while (true) {
                    awaitPointerEvent(PointerEventPass.Initial)
                    vm.activity()
                }
            }
        }, contentAlignment = Alignment.BottomCenter) {
            Column(Modifier.fillMaxSize()) {
                Row(Modifier.fillMaxWidth().padding(12.dp, 8.dp), verticalAlignment = Alignment.CenterVertically) {
                    Text(tr("返回", "Back"), Modifier.clickable(onClick = close).padding(8.dp), color = p.marker)
                    Text(title, Modifier.weight(1f).padding(8.dp), fontSize = 16.sp, fontWeight = FontWeight.Bold,
                        maxLines = 1, overflow = TextOverflow.Ellipsis)
                    action()
                }
                Column(Modifier.fillMaxWidth().verticalScroll(rememberScrollState()).padding(16.dp, 8.dp, 16.dp, 24.dp),
                    verticalArrangement = Arrangement.spacedBy(12.dp), content = content)
            }
            Notice(vm)
        }
    }
}

@Composable
fun Confirm(title: String, body: String, close: () -> Unit, accept: () -> Unit) {
    AlertDialog(onDismissRequest = close, title = { Text(title) }, text = { Text(body) },
        confirmButton = { Action(tr("确认", "Confirm")) { accept(); close() } },
        dismissButton = { Action(tr("取消", "Cancel"), onClick = close) })
}
