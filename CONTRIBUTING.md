# Contributing to ProtoOrigin / 贡献指南

English and Chinese are both welcome. 欢迎使用中文或英文。

**Security** — Follow the [private reporting instructions](SECURITY.md) for suspected vulnerabilities. Use a disposable test vault and fictional data. Never upload credentials, pairing codes, vaults, recovery keys or backups.

**安全** — 疑似漏洞请按[安全指引](SECURITY.md)私下报告。请使用临时测试库和虚构数据，切勿上传真实凭据、配对码、密钥库、`.pokey` 或 `.pobackup` 文件。

## Issues / 提交反馈

Search [open and closed issues](https://github.com/hidewnd/proto-origin/issues?q=is%3Aissue) before [opening an issue](https://github.com/hidewnd/proto-origin/issues/new/choose). Add new evidence to an existing report when possible. Keep each issue focused on one topic.

先搜索[已打开和已关闭的 Issue](https://github.com/hidewnd/proto-origin/issues?q=is%3Aissue)。相同问题请在原帖补充信息。[新建 Issue](https://github.com/hidewnd/proto-origin/issues/new/choose) 时一事一帖，保留标题前缀，写清具体问题。

| Form / 表单 | Include / 需要说明 | Example title / 标题示例 |
| --- | --- | --- |
| Bug / 缺陷 | Versions, steps, expected and actual behavior / 版本、步骤、预期和实际结果 | `[Bug] Windows 切换密钥库后搜索结果未刷新` |
| Feature / 功能 | Use case and desired outcome / 使用场景和期望结果 | `[Feature] 按设备筛选同步记录` |
| Docs / 文档 | Page, section and problem / 页面、章节和问题 | `[Docs] 补充 Android 构建所需的 JDK 版本` |
| Question / 咨询 | Goal and where you got stuck / 操作目标和疑问 | `[Question] 更换手机后如何重新配对？` |

## Pull requests / 提交变更

1. **Scope / 范围** — Keep one change per PR. Discuss major format, sync or permission changes in an issue first. 每个 PR 聚焦一个目标，涉及存储格式、同步协议或授权机制的重大变更建议先讨论。
2. **Branch / 分支** — For routine changes, branch from `dev` and target `dev`. Use `main` for release merges or fixes coordinated with a maintainer. 日常贡献从 `dev` 创建分支，PR 目标选 `dev`。发布合并或与维护者约定的修复可指向 `main`。
3. **Title / 标题** — Use `type(scope): summary`. The scope is optional. 常用类型有 `fix`、`feat`、`docs`、`refactor`、`test`、`build`、`ci` 和 `chore`。范围可省略，摘要说明具体行为。例如 `fix(sync): 保留离线编辑后的分类` 或 `docs: clarify Android setup`。
4. **Description / 正文** — Fill in the [PR template](.github/pull_request_template.md). Explain why the change is needed, its impact, checks and gaps. 说明动机、行为变化、验证结果及未测范围。界面改动尽量附脱敏后的对比图。涉及数据格式或权限时，交代旧版本兼容性、迁移和回退办法。
5. **Tracking / 关联** — Use `Refs #123` for related issues. Reserve `Closes #123` for a complete fix targeting the default branch `main`. 目标为 `dev` 时使用 `Refs`，GitHub 不会在合入该分支时自动关闭 Issue。没有关联 Issue 时可省略。

## Verification / 验证方法

Run the checks relevant to your change from the repository root. See [build prerequisites](README.md#build-from-source). 在仓库根目录按改动范围选择检查，环境准备见[中文构建说明](docs/README.zh-CN.md#从源码构建)。

| Area / 范围 | Suggested checks / 建议检查 |
| --- | --- |
| Shared core / 共享核心 | `cargo test --manifest-path crates/protoorigin-core/Cargo.toml` |
| Desktop / 桌面端 | `cargo test --manifest-path src-tauri/Cargo.toml --lib` |
| Item templates / 条目模板 | `node --test tests/template-library.test.mjs` |
| Relay / 中继 | [Dependencies / 依赖](relay/requirements.txt) · `PROTOORIGIN_DB_DRIVER=sqlite python3 -m unittest relay.tests.test_protocol` (macOS/Linux, temporary SQLite / 临时库) |
| Android | `./android/gradlew -p android :app:testDebugUnitTest :app:lintDebug` |
| iOS | Open `ios/ProtoOrigin.xcodeproj`, select a simulator, then **Product → Test** / 在 Xcode 中选择模拟器并运行测试 |
| Docs / 文档 | Preview Markdown and check links and examples / 预览排版，核对链接和示例 |

For fixes, show how to reproduce the original problem and confirm the result after the change. For cross-device work, list the client and relay versions actually tested. 修复缺陷请说明如何复现和验证，跨端改动请列出实测组合。仅在模拟器验证或缺少某个平台时请明确注明。
