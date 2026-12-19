import SwiftUI

/// Screen 06 · 本机设置（无感 Face ID / 超时锁定 / 剪贴板 / 改密 / 回收站 / 备份恢复 / 语言与主题 / 日志 / 关于）
struct SettingsView: View {
    @Bindable var viewModel: VaultViewModel
    @Environment(\.palette) private var palette
    @State private var showRenameVaultAlert = false
    @State private var renameVaultDraft = ""
    @State private var showChangePasswordSheet = false
    @State private var showTrashSheet = false
    @State private var showBackupRestoreSheet = false
    @State private var showAboutSheet = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                EndfieldEyebrow(terraToken: "CONFIG", suffix: "LOCAL")

                HStack(spacing: 10) {
                    EndfieldSpectrumBar(height: 22)
                    LocalizedLabel(.localSettings, lang: viewModel.language, size: 25, weight: .bold)
                        .foregroundStyle(palette.ink)
                }

                // 主保险库状态卡
                HStack(spacing: 12) {
                    EndfieldIcon(.crystal, size: 22, color: palette.volt)
                        .padding(9)
                        .background(palette.soft)
                        .clipShape(RoundedRectangle(cornerRadius: 10))

                    Button {
                        renameVaultDraft = viewModel.payload.vaultName
                        showRenameVaultAlert = true
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Text(viewModel.payload.vaultName)
                                    .font(.system(size: 15, weight: .bold))
                                    .foregroundStyle(palette.ink)
                                EndfieldIcon(.edit, size: 12, color: palette.muted)
                            }
                            Text("\(viewModel.activeEntries.count) 条条目 · 本地离线加密")
                                .font(.system(size: 11))
                                .foregroundStyle(palette.muted)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    Spacer()
                    Button {
                        viewModel.lockVault()
                    } label: {
                        LocalizedLabel(.lockNow, lang: viewModel.language, size: 12, weight: .medium)
                            .foregroundStyle(palette.marker)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .background(palette.soft)
                            .overlay(RoundedRectangle(cornerRadius: 8).stroke(palette.line, lineWidth: 1))
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                    }
                    .buttonStyle(.plain)
                }
                .padding(14)
                .background(palette.panel)
                .overlay(RoundedRectangle(cornerRadius: 14).stroke(palette.outline, lineWidth: 1))
                .clipShape(RoundedRectangle(cornerRadius: 14))

                // 安全与解锁
                LocalizedLabel(.securityAndUnlock, lang: viewModel.language, size: 11, weight: .bold)
                    .foregroundStyle(palette.faint)

                VStack(spacing: 0) {
                    Toggle(isOn: Binding(
                        get: { viewModel.autoFaceIDEnabled },
                        set: { enabled in Task { await viewModel.setAutoFaceID(enabled) } }
                    )) {
                        LocalizedLabel(.autoFaceID, lang: viewModel.language, size: 14, weight: .medium)
                            .foregroundStyle(palette.ink)
                    }
                    .tint(palette.accent)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 12)
                    .frame(minHeight: 48)

                    Divider().overlay(palette.line)
                    Menu {
                        ForEach([1, 5, 15, 30, 0], id: \.self) { minutes in
                            Button {
                                viewModel.update("SETTING_IDLE_LOCK") { $0.idleLockMinutes = minutes }
                            } label: {
                                HStack {
                                    Text(minutes == 0 ? "永不" : "\(minutes) 分钟")
                                    if viewModel.payload.idleLockMinutes == minutes {
                                        Image(systemName: "checkmark")
                                    }
                                }
                            }
                        }
                    } label: {
                        settingValueRow(
                            .idleLock,
                            value: viewModel.payload.idleLockMinutes == 0 ? "永不" : "\(viewModel.payload.idleLockMinutes) 分钟"
                        )
                    }

                    Divider().overlay(palette.line)
                    Menu {
                        ForEach([15, 30, 60, 120], id: \.self) { seconds in
                            Button {
                                viewModel.update("SETTING_CLIPBOARD_TTL") { $0.clipboardClearSeconds = seconds }
                            } label: {
                                HStack {
                                    Text("\(seconds) 秒")
                                    if viewModel.payload.clipboardClearSeconds == seconds {
                                        Image(systemName: "checkmark")
                                    }
                                }
                            }
                        }
                    } label: {
                        settingValueRow(.clipboardClear, value: "\(viewModel.payload.clipboardClearSeconds) 秒")
                    }

                    Divider().overlay(palette.line)
                    Button {
                        showChangePasswordSheet = true
                    } label: {
                        settingValueRow(.changeMasterPassword, value: "已启用")
                    }
                    .buttonStyle(.plain)

                    Divider().overlay(palette.line)
                    Button {
                        viewModel.selectedTab = .sync
                    } label: {
                        settingValueRow(
                            .multiDeviceLinkage,
                            value: viewModel.payload.syncSession != nil
                                ? "已联动 · \(viewModel.payload.devices.count) 台设备"
                                : "未配对 · 仅本机"
                        )
                    }
                    .buttonStyle(.plain)
                }
                .background(palette.panel)
                .overlay(RoundedRectangle(cornerRadius: 12).stroke(palette.line, lineWidth: 1))
                .clipShape(RoundedRectangle(cornerRadius: 12))

                // 外观与语言
                LocalizedLabel(.appearanceAndLanguage, lang: viewModel.language, size: 11, weight: .bold)
                    .foregroundStyle(palette.faint)

                HStack(spacing: 4) {
                    themeSegment(.system, title: .themeSystem)
                    themeSegment(.dark, title: .themeDark)
                    themeSegment(.light, title: .themeLight)
                }
                .padding(4)
                .background(palette.panel)
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(palette.line, lineWidth: 1))
                .clipShape(RoundedRectangle(cornerRadius: 10))

                // 下拉式语言选择器（纯 TERRA 泰拉语字形彩蛋，无中文、无源石绿框）
                HStack {
                    LocalizedLabel(.interfaceLanguage, lang: viewModel.language, size: 14, weight: .medium)
                        .foregroundStyle(palette.ink)
                    Spacer()
                    Menu {
                        Button {
                            viewModel.language = .zhCN
                        } label: {
                            HStack {
                                Text("简体中文")
                                if viewModel.language == .zhCN { Image(systemName: "checkmark") }
                            }
                        }

                        Button {
                            viewModel.language = .en
                        } label: {
                            HStack {
                                Text("English")
                                if viewModel.language == .en { Image(systemName: "checkmark") }
                            }
                        }

                        Button {
                            viewModel.language = .terra
                        } label: {
                            Text("TERRA")
                                .font(EndfieldTypography.terraScript(size: 13))
                        }
                    } label: {
                        HStack(spacing: 6) {
                            currentLanguageTriggerLabel
                            EndfieldIcon(.down, size: 12, color: palette.muted)
                        }
                        .padding(.vertical, 6)
                        .padding(.leading, 12)
                        .contentShape(Rectangle())
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .frame(minHeight: 48)
                .background(palette.panel)
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(palette.line, lineWidth: 1))
                .clipShape(RoundedRectangle(cornerRadius: 10))

                // 数据、备份与审计
                LocalizedLabel(.dataAndAudit, lang: viewModel.language, size: 11, weight: .bold)
                    .foregroundStyle(palette.faint)

                VStack(spacing: 0) {
                    Button {
                        showTrashSheet = true
                    } label: {
                        dataRow(icon: .trash, title: .trash, rightText: "\(viewModel.trashedEntries.count) 项 · \(viewModel.payload.trashRetentionDays) 天")
                    }
                    .buttonStyle(.plain)

                    Divider().overlay(palette.line)
                    Button {
                        showBackupRestoreSheet = true
                    } label: {
                        dataRow(icon: .backup, title: .backupAndRestore, rightText: ".pobackup / .pokey")
                    }
                    .buttonStyle(.plain)

                    Divider().overlay(palette.line)
                    HStack(spacing: 10) {
                        Button {
                            viewModel.showAuditLogSheet = true
                        } label: {
                            HStack(spacing: 10) {
                                EndfieldIcon(.safe, size: 17, color: palette.muted)
                                LocalizedLabel(.localAuditLog, lang: viewModel.language, size: 14, weight: .medium)
                                    .foregroundStyle(palette.ink)
                                Spacer()
                                Text("\(viewModel.payload.auditLogs.count) 条")
                                    .font(.system(size: 12))
                                    .foregroundStyle(palette.muted)
                                EndfieldIcon(.right, size: 13, color: palette.faint)
                            }
                            .frame(maxWidth: .infinity, minHeight: 48)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)

                        Button {
                            viewModel.update { $0.auditLogs.removeAll() }
                        } label: {
                            LocalizedLabel(.clearLogs, lang: viewModel.language, size: 11, weight: .medium)
                                .foregroundStyle(palette.danger)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .background(palette.dangerBg)
                                .clipShape(RoundedRectangle(cornerRadius: 6))
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.horizontal, 14)

                    Divider().overlay(palette.line)
                    Button {
                        showAboutSheet = true
                    } label: {
                        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "—"
                        dataRow(icon: .about, title: .about, rightText: "v\(version)")
                    }
                    .buttonStyle(.plain)
                }
                .background(palette.panel)
                .overlay(RoundedRectangle(cornerRadius: 12).stroke(palette.line, lineWidth: 1))
                .clipShape(RoundedRectangle(cornerRadius: 12))
            }
            .padding(.horizontal, 16)
            .padding(.top, 10)
            .padding(.bottom, 24)
        }
        .background(palette.bg.ignoresSafeArea())
        .sheet(isPresented: $viewModel.showAuditLogSheet) {
            AuditLogSheetView(viewModel: viewModel)
                .environment(\.palette, palette)
        }
        .sheet(isPresented: $showChangePasswordSheet) {
            ChangePasswordSheetView(viewModel: viewModel)
                .environment(\.palette, palette)
        }
        .sheet(isPresented: $showTrashSheet) {
            TrashManagementSheetView(viewModel: viewModel)
                .environment(\.palette, palette)
        }
        .sheet(isPresented: $showBackupRestoreSheet) {
            BackupRestoreSheetView(viewModel: viewModel)
                .environment(\.palette, palette)
        }
        .sheet(isPresented: $showAboutSheet) {
            AboutSheetView(viewModel: viewModel)
                .environment(\.palette, palette)
        }
        .alert("重命名保险库", isPresented: $showRenameVaultAlert) {
            TextField("保险库名称", text: $renameVaultDraft)
            Button("取消", role: .cancel) {}
            Button("保存") {
                viewModel.renameVault(renameVaultDraft)
            }
        } message: {
            Text("更新本机主保险库显示名称。")
        }
    }

    @ViewBuilder
    private var currentLanguageTriggerLabel: some View {
        switch viewModel.language {
        case .zhCN:
            Text("简体中文").font(.system(size: 13, weight: .medium)).foregroundStyle(palette.muted)
        case .en:
            Text("English").font(.system(size: 13, weight: .medium)).foregroundStyle(palette.muted)
        case .terra:
            TerraScriptText(text: "TERRA", size: 12, tracking: 1.2, color: palette.muted)
        }
    }

    private func themeSegment(_ mode: AppThemeMode, title: L10nKey) -> some View {
        let active = viewModel.themeMode == mode
        return Button {
            viewModel.themeMode = mode
        } label: {
            LocalizedLabel(title, lang: viewModel.language, size: 12, weight: active ? .bold : .medium)
                .foregroundStyle(active ? palette.onAccent : palette.muted)
                .frame(maxWidth: .infinity, minHeight: 34)
                .background(active ? palette.accent : palette.panel)
                .clipShape(RoundedRectangle(cornerRadius: 7))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func settingValueRow(_ title: L10nKey, value: String) -> some View {
        HStack {
            LocalizedLabel(title, lang: viewModel.language, size: 14, weight: .medium)
                .foregroundStyle(palette.ink)
            Spacer()
            Text(value)
                .font(.system(size: 12))
                .foregroundStyle(palette.muted)
            EndfieldIcon(.right, size: 13, color: palette.faint)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .frame(minHeight: 48)
        .contentShape(Rectangle())
    }

    private func dataRow(icon: EndfieldIconName, title: L10nKey, rightText: String) -> some View {
        HStack(spacing: 10) {
            EndfieldIcon(icon, size: 17, color: palette.muted)
            LocalizedLabel(title, lang: viewModel.language, size: 14, weight: .medium)
                .foregroundStyle(palette.ink)
            Spacer()
            Text(rightText)
                .font(.system(size: 12))
                .foregroundStyle(palette.muted)
            EndfieldIcon(.right, size: 13, color: palette.faint)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .frame(minHeight: 48)
        .contentShape(Rectangle())
    }
}
