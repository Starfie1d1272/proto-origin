# ProtoOrigin（协议源石）iOS 原生应用开发计划

> **状态**：规划草案（对齐桌面端 `v0.3.4`）  
> **UI 设计稿**：[ProtoOrigin iOS UI 原型（Figma）](https://www.figma.com/design/8KdBTIySXkKe5msfEh9Pvh)  
> **目标平台**：iOS 17.0+（Swift 6 / SwiftUI，基准视口 iPhone 16 Pro `393×852`）

---

## 1. 项目目标与设计基线

ProtoOrigin iOS 原生客户端旨在把桌面端（macOS / Windows Tauri 2 + Rust）的本地优先密码与密钥管理能力延伸至移动端，重点解决随身查询、2FA 动态口令、跨端密文直推与桌面端敏感操作远程审批场景，并保证与现有加密保险库、`.pokey` 备份和个人加密中继（`relay/`）100% 互通。

### 1.1 视觉与交互基线（对齐 Figma 原型）

| 维度 | 规范要求 |
| :--- | :--- |
| **双主题色彩体系** | 复用 [ui/styles.css](../ui/styles.css) 令牌：<br>- **暗色终端（Dijiang Terminal）**：底色 `#15171B`、面板 `#1C1F25`、强调黄 `#FFD800`、源石绿 `#CBFF40`<br>- **亮色实验室（Endfield Lab）**：底色 `#F8F7F3`、纯白卡片 `#FFFFFF`、深炭墨字 `#191919`、琥珀标记 `#C9A300` |
| **工业视觉细节** | 保留 `.ef-spectrum` 三色竖向频谱微条（`#E84C88` / `#48D2A0` / `#FFD800`）、统一工业几何矢量图标（对应 `scripts/generate-ui-icons.mjs`）及边缘 `↘ [泰拉语] // ...` 眉标 |
| **终末地通用泰拉语** | 打包 [ui/fonts/EndfieldByButan.ttf](../ui/fonts/EndfieldByButan.ttf)（遵循 CC BY-NC 4.0）：<br>1. **边缘装饰**：解锁页 `PROTOCOL-ORIGINIUM`、`PO-01 // ORIGINIUM`、`ENDFIELD` 低透明度水印及各页眉标<br>2. **语言彩蛋**：在设置页下拉语言菜单中提供纯 `TERRA` 字形选项（无中文附注、无特殊高亮边框），切换后可将部分/全界面装饰或文案映射为泰拉语呈现 |
| **核心交互页面** | 1. `01 · 无感解锁 (Auto Face ID)`：打开即自动触发 Face ID，无手动解锁按钮；主密码仅作低摩擦兜底<br>2. `02 · 全部条目 (Vault Home)`：实时 TOTP 倒计时、分类胶囊筛选、全局搜索、快速复制<br>3. `03 · 条目详情 (Item Detail)`：剪贴板倒计时提示、字段显隐、一键推至桌面端、远程 MCP 状态<br>4. `04 · 新建条目模板 (16 类模板)`：iOS 原生 Sheet 承载 4 大分组 16 类结构化模板<br>5. `05 · 设备与多端联动 (Sync & Continuity)`：中继状态、待审批跨端请求、双向联动开关、指纹核对与撤销<br>6. `06 · 本机设置 (Local Settings)`：自动解锁/锁屏/剪贴板清除、主题三段切换、下拉式语言选择、本地 200 条日志查看与一键清理 |

---

## 2. 技术架构与核心复用方案

### 2.1 整体分层架构

```mermaid
flowchart TB
    subgraph iOS_App["iOS 原生应用层 (Swift / SwiftUI)"]
        UI["SwiftUI 视图层<br/>(6 大核心页面 + Sheet / Popover)"]
        VM["AppState & ViewModels<br/>(@Observable / Swift Concurrency)"]
        Bio["LocalAuthentication (LAContext)<br/>Keychain & Secure Enclave 封装"]
        Sys["UIPasteboard (localOnly + 30s 过期)<br/>UIDocumentPicker (.pokey / 备份)<br/>后台模糊隐私遮罩"]
    end

    subgraph Bridge["FFI 桥接层 (UniFFI)"]
        XC["ProtoOriginCore.xcframework<br/>(aarch64-apple-ios + simulator)"]
    end

    subgraph Rust_Core["共享 Rust 核心 (crates/protoorigin-core)"]
        Vault["vault / 加密存储<br/>(Argon2id + ChaCha20-Poly1305 + SQLite)"]
        Sync["sync / 端到端同步与配对<br/>(Ed25519 + crypto_box + 冲突合并)"]
        Continuity["continuity / 多端联动信令<br/>(密文推送 + 远程审批挑战签名)"]
        Tpl["templates / 16 类模板 Schema & TOTP & 日志"]
    end

    UI --> VM
    VM --> Bio
    VM --> Sys
    VM --> XC
    XC --> Rust_Core
    Sync <-->|"HTTPS 密文协议"| Relay["个人加密中继 (relay/server.py)"]
```

### 2.2 Rust 核心复用策略（Single Source of Truth）

当前桌面端核心位于 `src-tauri/src/`（依赖 `argon2`、`chacha20poly1305`、`crypto_box`、`ed25519-dalek`、`rusqlite`、`sha2`、`zeroize` 等）。为避免 Swift 重写加解密算法带来格式漂移或安全隐患，采用 **Cargo Workspace 抽离 + UniFFI 绑定** 方案：

1. **Workspace 拆分**：
   - 新建 `crates/protoorigin-core`，迁移 `src-tauri/src/` 中与 Tauri 窗口/托盘/桌面更新无关的模块：`vault`、`sync`、`templates`、`backup (.pokey)`、TOTP 生成、操作日志与模型定义。
   - `src-tauri` 保留桌面壳层能力（托盘、`rfd`、Windows Hello、`grants.rs` 本地 MCP 桥接服务、便携更新器），直接依赖 `protoorigin-core`。
2. **iOS 静态库构建**：
   - 使用 `uniffi-bindgen` 生成 Swift 绑定代码与 C 头文件。
   - 交叉编译 `aarch64-apple-ios`（真机）与 `aarch64-apple-ios-sim`（模拟器），打包为 `ProtoOriginCore.xcframework`。
   - 保留 `zeroize` 内存擦除语义，FFI 返回的明文敏感字段在 Swift 侧转为可控生命周期对象，锁库时立即清零或释放。

---

## 3. 核心功能模块设计

### 3.1 无感生物认证与多保险库

- **无感触发链路**：
  - 当开启 `Face ID 自动解锁` 且保险库处于锁定态时，监听 `scenePhase == .active`（冷启动及后台切回前台），自动调用 `LAContext().evaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, ...)`。
  - UI 层**不设置显式“使用 Face ID 解锁”主按钮**：顶部灵动岛区域/状态条展示 `Face ID 识别中` 轻量提示；若用户取消系统弹窗，点击页面提示或重新切回前台可再次触发，同时支持直接输入主密码兜底。
- **密钥托管方案**：
  - 在 `Keychain` 中使用 `SecAccessControl`（`.biometryCurrentSet` + `kSecAttrAccessibleWhenUnlockedThisDeviceOnly`）保护随机生成的本机包装密钥（KEK）。
  - 变更系统面容数据后，生物认证凭证自动失效，强制回退主密码重新验证并重签。
- **多保险库与自动锁定**：
  - 支持多保险库切换、新建本机库、通过 `.pokey` 恢复或加入中继同步库。
  - 空闲计时器（默认 5 分钟）及 App 退入后台超过阈值时自动清理内存态并加锁。

### 3.2 16 类结构化模板与条目管理

- 直接加载与桌面端一致的 [ui/templates.json](../ui/templates.json)，完整覆盖 4 大分组 16 类模板：
  - **账号与验证**：账号密码、两步验证种子（2FA）、恢复代码
  - **开发与连接**：API Token、应用授权、SSH / RSA 密钥、数据库、服务器、Wi-Fi 网络、TLS 证书
  - **身份与财务**：身份证件、支付卡、银行账户
  - **笔记与其他**：软件许可、安全笔记、自定义条目
- **移动端高频交互优化**：
  - **实时 TOTP 卡片**：首页置顶/常驻区块直接渲染 6 位动态码与倒计时秒数，支持点击即复制。
  - **剪贴板安全过期**：调用 `UIPasteboard.general.setItems([[...]], options: [.localOnly: true, .expirationDate: Date().addingTimeInterval(30)])`，原生由系统在 30s 后自动抹除，且禁止跨 iCloud Universal Clipboard 同步明文密钥。
  - **回收站**：支持左滑还原或永久删除（永久删除同步至中继，默认保留 30 天可配置）。

### 3.3 端到端加密中继同步与 `.pokey` 备份

- **中继同步**：复用 `relay/server.py` 现有 HTTPS 接口，支持扫描桌面端生成的配对二维码或手动输入引导凭据；双方屏幕展示 Ed25519 公钥指纹完成双向核对。
- **离线队列与冲突解决**：无网编辑自动进入本地密文队列；联网恢复后自动拉取并支持按条目/字段级合并冲突。
- **`.pokey` 恢复密钥与加密快照**：接入 iOS Files App（`UIDocumentPickerViewController` / `fileExporter`），支持加密备份导出与跨设备冷恢复。

### 3.4 多端联动（Continuity & 远程审批）

在现有中继与端到端加密通道基础上，增加轻量级**已配对设备间临时加密信令**：

1. **跨端密文推送（手机 ↔ 桌面）**：
   - 条目详情页提供 `推送至 [桌面端设备名]` 一键发送栏，使用接收方设备公钥（`crypto_box`）封装短生命周期密文包经中继转发。
   - 桌面端接收后解密写入本机剪贴板（30s 自动清空）并弹出系统通知，不落盘持久化。
2. **远程 Face ID 生物审批**：
   - 桌面端触发敏感操作（如签发或延长 Cursor / Claude Code 等 AI 客户端的字段级 MCP 只读授权 `grants.rs`）时，可向已联动 iOS 端发送签名挑战。
   - iOS 解锁页/联动中心弹出待审批请求卡片；用户确认后经由 Face ID 解锁设备签名密钥并返回签名回执，支持在 iOS 条目详情或联动页查看剩余授权时间并远程暂停/撤销。

### 3.5 本机设置、语言彩蛋与审计日志

- **安全与解锁**：`Face ID 自动解锁` 开关、空闲自动锁定时间、剪贴板自动清除时间、`多端联动` 管理页入口。
- **外观与语言**：
  - 主题三段式切换：`跟随系统` | `暗色终端` | `亮色实验`。
  - 下拉式 `界面语言` 选择器：`简体中文` / `English` / `TERRA`（纯终末地泰拉语矢量字形彩蛋选项，选中后触发全界面 `EndfieldScript` 彩蛋映射）。
- **数据、备份与审计**：
  - 回收站管理、`.pokey` 与加密快照备份/恢复。
  - **本地操作日志**：展示最近 200 条操作记录（仅记录时间戳与动作类型，绝不记录条目名称或密钥明文），提供行内 **`清理`** 快捷操作。

---

## 4. 分阶段开发里程碑

| 阶段 | 目标 | 核心交付物 | 验收标准 |
| :--- | :--- | :--- | :--- |
| **Phase 0**<br>核心抽离与 FFI 工程化 | 共享 Rust 核心可编译至 iOS | `crates/protoorigin-core`、`ProtoOriginCore.xcframework`、Xcode 基础工程、Figma 令牌 & `EndfieldByButan.ttf` 集成 | 桌面端 `cargo test` 全绿；iOS 真机/模拟器可调用 Rust 初始化、加解密与 TOTP 接口 |
| **Phase 1**<br>无感解锁与安全底座 | 完成认证、Keychain 与本地存储 | 无感 Face ID 流程、主密码兜底、多保险库管理、后台隐私模糊遮罩、30s `localOnly` 剪贴板 | 冷启动/切回前台自动唤起 Face ID；锁库后内存无敏感明文残留 |
| **Phase 2**<br>核心库与 16 类模板 | 完成条目浏览、编辑与回收站 | 全部条目页（含 TOTP 置顶）、条目详情页、16 类模板 Sheet、字段级显隐与编辑、回收站 | 16 类模板渲染与桌面端 `templates.json` 一致；新增/编辑条目可正常加密落盘 |
| **Phase 3**<br>中继同步与 `.pokey` 备份 | 打通三端数据互通 | 个人加密中继绑定、扫码/指纹配对、离线队列、冲突解决、Files App `.pokey` 导入导出 | 与 macOS/Windows 桌面端连接同一中继，双向新增/修改/永久删除完全对齐 |
| **Phase 4**<br>多端联动与设置完善 | 上线跨端推送、远程审批与彩蛋 | 跨端一键密文推送、桌面端 MCP 请求远程 Face ID 审批与暂停、双主题与泰拉语下拉彩蛋、200 条日志查看与清理 | 桌面端发起 MCP 授权请求后 iOS 正常审批生效；手机推送密钥至桌面 30s 自动清除 |
| **Phase 5**<br>扩展能力与真机发布 | 适配 iOS 系统生态并完成 TestFlight | （可选）AutoFill Credential Provider Extension、局域网自签证书信任引导、性能与内存审计 | 满足 App Store 隐私与加密合规审查，完成真机多设备回归测试 |

---

## 5. 验证策略与安全检查清单

### 5.1 跨端互操作测试矩阵
- **格式兼容**：macOS/Windows 导出的加密备份 + `.pokey` 文件在 iOS 端完整恢复，密钥与附件元数据无丢失。
- **同步一致**：断网状态下在 iOS 与桌面端分别修改同一条目的不同字段，恢复网络后字段级合并无覆盖丢失。
- **生物认证边界**：系统新录入或删除 Face ID 后，验证旧 Keychain 包装密钥自动失效并安全退回主密码验证。

### 5.2 iOS 安全基线清单
- [ ] **禁止 iCloud 自动备份明文/库文件**：对本地 SQLite 保险库及密钥目录设置 `URLResourceValues.isExcludedFromBackup = true`。
- [ ] **Keychain 访问级别**：全部本机凭据使用 `kSecAttrAccessibleWhenUnlockedThisDeviceOnly`，禁止跨设备 Keychain 同步。
- [ ] **剪贴板防护**：复制到剪贴板的密钥必须附带 `.localOnly`（阻断通用剪贴板跨设备明文扩散）和 `expirationDate`（默认 30s）。
- [ ] **后台快照防泄露**：监听 `UIApplication.willResignActiveNotification`，立即在窗口顶层叠加隐私模糊/品牌遮罩，防止系统任务切换器截图缓存明文。
- [ ] **TLS 与局域网中继**：对接自托管 HTTPS 中继时支持用户显式导入/钉扎自签证书（Certificate Pinning），禁止全局关闭 ATS 校验证书。

---

## 6. 关键风险与待决事项

1. **后台实时唤醒 vs 自托管无中心中继**：
   - ProtoOrigin 中继服务器设计为轻量化个人私有部署，默认不托管 Apple APNs 推送证书。
   - **决策建议**：Phase 4 优先采用**“App 前台/本地网络长连接轮询 + 用户手动打开触发无感审批”**，避免引入中心化推送转发服务；后续若需熄屏弹窗，可提供可选的“自建轻量化 APNs 唤醒通知（仅含事件 ID，不含任何密文或条目标题）”。
2. **iOS AutoFill 扩展内存上限**：
   - 若后续扩展系统级密码自动填充（`ASCredentialProviderViewController`），iOS 对扩展进程有严格内存限制（通常 ~120MB 甚至更低）。
   - **对策**：Rust KDF（Argon2id）在主 App 交互时可使用桌面端同等高参数，但在 AutoFill 扩展场景中优先使用 Secure Enclave / Keychain 解封的会话密钥直接解封 Vault Key，避免在扩展进程内执行高内存 Argon2id 派生。
3. **App Store 加密合规**：
   - 应用内包含标准加密算法（ChaCha20-Poly1305、Ed25519、Argon2id）与个人中继传输，上架前需完成 `ITSAppUsesNonExemptEncryption` 声明及对应的出口加密合规备案。
