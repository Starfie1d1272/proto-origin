package com.protoorigin.android

import android.content.ClipboardManager
import android.view.WindowManager
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.lifecycle.ViewModelProvider
import org.junit.Assert.*
import org.junit.Assume.assumeTrue
import org.junit.Rule
import org.junit.Test

class VaultFlowTest {
    @get:Rule val compose = createAndroidComposeRule<MainActivity>()

    @Test fun createEditLockAndReopen() {
        val model = compose.runOnIdle { ViewModelProvider(compose.activity)[VaultViewModel::class.java] }
        assumeTrue("仅在空白测试设备上建库", model.ids.isEmpty())
        assertTrue(compose.activity.window.attributes.flags and WindowManager.LayoutParams.FLAG_SECURE != 0)
        val password = uuid()
        val inputs = compose.onAllNodes(hasSetTextAction())
        inputs[1].performTextInput(password)
        inputs[2].performTextInput(password)
        compose.onNodeWithText("创建本地加密保险库").performScrollTo().performClick()
        compose.waitUntil(12000) { model.unlocked }
        compose.onNodeWithText("新建第一个条目", substring = true).performClick()
        compose.onNodeWithText("账号密码").performClick()
        val editor = compose.onAllNodes(hasSetTextAction() and hasAnyAncestor(isDialog()))
        editor[0].performTextInput("Example")
        editor[1].performTextInput("synthetic")
        editor[2].performTextInput("synthetic value")
        compose.onNodeWithText("保存到本机").performClick()
        compose.onNodeWithText("复制账号密码").performClick()
        compose.runOnIdle {
            val clipboard = compose.activity.getSystemService(ClipboardManager::class.java)
            assertEquals("账号：synthetic\n密码：synthetic value", clipboard.primaryClip?.getItemAt(0)?.text?.toString())
        }
        compose.onNodeWithContentDescription("仅复制密码").performClick()
        compose.runOnIdle {
            val clipboard = compose.activity.getSystemService(ClipboardManager::class.java)
            assertEquals("synthetic value", clipboard.primaryClip?.getItemAt(0)?.text?.toString())
        }
        compose.onNodeWithText("Example").assertIsDisplayed().performClick()
        compose.onNodeWithText("synthetic value").assertDoesNotExist()
        compose.onNodeWithContentDescription("切换可见性").performClick()
        compose.onNodeWithText("synthetic value").assertExists()
        compose.onNodeWithText("编辑").performClick()
        editor[0].performTextReplacement("Modified")
        compose.onNodeWithText("保存到本机").performClick()
        compose.onNodeWithText("返回").performClick()
        compose.onNodeWithText("分类").performClick()
        compose.onNodeWithText("未分类").assertExists()
        compose.onNodeWithText("同步").performClick()
        compose.onNodeWithText("个人加密中继").assertExists()
        compose.onNodeWithText("设置").performClick()
        compose.onNodeWithText("亮色实验").performScrollTo().performClick()
        compose.onNodeWithText("立即锁定").performScrollTo().performClick()
        compose.onNodeWithText("Modified").assertDoesNotExist()
        compose.runOnIdle {
            assertFalse(model.unlocked)
            assertTrue(model.vault.entries.isEmpty())
            assertTrue(model.sync.pending.isEmpty())
            assertEquals("light", model.theme)
        }
        inputs[0].performTextInput(password)
        inputs[0].performImeAction()
        compose.waitUntil(12000) { model.unlocked }
        compose.onNodeWithText("Modified").assertIsDisplayed()
    }
}
