import SwiftUI

/// Screen 03 · 条目详情（剪贴板 30s 清空提示 + 一键推至桌面 + 远程 MCP 授权管理）
struct ItemDetailView: View {
    @Bindable var viewModel: VaultViewModel
    let entryId: String
    @Environment(\.palette) private var palette
    @Environment(\.dismiss) private var dismiss
    @State private var revealedKeys: Set<String> = []

    private var entry: VaultEntry? {
        viewModel.payload.entries.first { $0.id == entryId }
    }

    var body: some View {
        ScrollView {
            if let entry {
                let tpl = viewModel.template(for: entry.templateId)
                VStack(alignment: .leading, spacing: 11) {
                    // 头卡
                    HStack(spacing: 12) {
                        EndfieldIcon(templateIcon: tpl?.icon ?? "custom", size: 24, color: palette.isDark ? palette.volt : palette.ink)
                            .padding(12)
                            .background(palette.soft)
                            .overlay(RoundedRectangle(cornerRadius: 12).stroke(palette.volt, lineWidth: 1))
                            .clipShape(RoundedRectangle(cornerRadius: 12))

                        VStack(alignment: .leading, spacing: 5) {
                            EndfieldEyebrow(terraToken: "DETAIL", suffix: entry.templateId.uppercased())
                            Text(entry.name)
                                .font(.system(size: 17, weight: .bold))
                                .foregroundStyle(palette.ink)
                            HStack(spacing: 6) {
                                Text(tpl?.localizedLabel(viewModel.language) ?? entry.templateId)
                                    .font(.system(size: 11, weight: .medium))
                                    .foregroundStyle(palette.isDark ? palette.accent : palette.ink)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 2)
                                    .background(palette.selected)
                                    .clipShape(RoundedRectangle(cornerRadius: 6))

                                Text(viewModel.payload.categoryName(entry.category))
                                    .font(.system(size: 11))
                                    .foregroundStyle(palette.muted)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 2)
                                    .background(palette.soft)
                                    .clipShape(RoundedRectangle(cornerRadius: 6))
                            }
                        }
                        Spacer()
                    }
                    .padding(14)
                    .background(palette.panel)
                    .overlay(RoundedRectangle(cornerRadius: 14).stroke(palette.outline, lineWidth: 1))
                    .clipShape(RoundedRectangle(cornerRadius: 14))

                    // 剪贴板 30s 自动清空横幅
                    if let copied = viewModel.clipboard.copiedLabel, viewModel.clipboard.remainingSeconds > 0 {
                        HStack(spacing: 8) {
                            EndfieldIcon(.copy, size: 15, color: palette.ok)
                            Text("已复制\(copied) · \(viewModel.clipboard.remainingSeconds)s 后自动清空剪贴板")
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(palette.ok)
                            Spacer()
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 9)
                        .background(palette.okBg)
                        .overlay(RoundedRectangle(cornerRadius: 10).stroke(palette.ok, lineWidth: 1))
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                    }

                    if viewModel.payload.pushContinuityEnabled, let desktop = viewModel.linkedDesktop {
                        Menu {
                            ForEach(entry.fields) { field in
                                if let value = field.value, !value.isEmpty {
                                    Button(field.label) {
                                        Task { await viewModel.push(value, to: desktop) }
                                    }
                                }
                            }
                        } label: {
                            Label("选择字段并发送至 \(desktop.name)", systemImage: "arrow.up.forward.app")
                                .font(.subheadline.bold()).foregroundStyle(palette.marker)
                                .frame(maxWidth: .infinity).padding(12)
                                .background(palette.panel, in: RoundedRectangle(cornerRadius: 12))
                        }
                    }

                    VStack(spacing: 0) {
                        ForEach(entry.fields) { field in
                            if let value = field.value, !value.isEmpty {
                                let definition = field.role?.field ?? tpl?.fields.first { $0.key == field.id }
                                fieldRow(label: definition?.localizedLabel(viewModel.language) ?? field.label,
                                         value: value, key: field.id, isSecret: field.isSecret,
                                         isMono: field.isSecret || definition?.isMonospace == true)
                            }
                        }
                        if let notes = entry.notes, !notes.isEmpty {
                            fieldRow(label: "附加信息 / 备注", value: notes, key: "_notes", isSecret: false, isMono: true)
                        }
                    }
                    .padding(.horizontal, 14)
                    .background(palette.panel)
                    .overlay(RoundedRectangle(cornerRadius: 14).stroke(palette.line, lineWidth: 1))
                    .clipShape(RoundedRectangle(cornerRadius: 14))

                    // 同步 & MCP 元数据卡
                    VStack(spacing: 8) {
                        HStack {
                            LocalizedLabel(.syncStatus, lang: viewModel.language, size: 12)
                                .foregroundStyle(palette.muted)
                            Spacer()
                            let journal = viewModel.payload.journal
                            if viewModel.payload.syncSession == nil { Text("仅本机") }
                            else if journal.conflicts[entry.id] != nil { Text("待解决冲突").foregroundStyle(palette.danger) }
                            else if journal.dirty.contains(entry.id) || journal.inflight?.id == entry.id { Text("待上传") }
                            else { LocalizedLabel(.synced, lang: viewModel.language, size: 11, weight: .medium).foregroundStyle(palette.ok) }
                        }
                        HStack {
                            LocalizedLabel(.lastModified, lang: viewModel.language, size: 12)
                                .foregroundStyle(palette.muted)
                            Spacer()
                            Text(viewModel.payload.modified[entry.id]?.formatted(date: .abbreviated, time: .shortened) ?? "—")
                                .font(EndfieldTypography.mono(size: 12))
                                .foregroundStyle(palette.ink)
                        }
                        HStack {
                            LocalizedLabel(.mcpGrant, lang: viewModel.language, size: 12)
                                .foregroundStyle(palette.muted)
                            Spacer()
                            Text("在「设备与联动」中管理").font(.caption).foregroundStyle(palette.muted)
                        }
                    }
                    .padding(14)
                    .background(palette.panel)
                    .overlay(RoundedRectangle(cornerRadius: 14).stroke(palette.line, lineWidth: 1))
                    .clipShape(RoundedRectangle(cornerRadius: 14))

                    // 移入回收站按钮
                    Button {
                        if viewModel.setTrashed(entry, trashed: true) { dismiss() }
                    } label: {
                        LocalizedLabel(.deleteToTrash, lang: viewModel.language, size: 13, weight: .medium)
                            .foregroundStyle(palette.danger)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 11)
                            .background(palette.dangerBg)
                            .clipShape(RoundedRectangle(cornerRadius: 10))
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
            }
        }
        .background(palette.bg.ignoresSafeArea())
        .navigationTitle(L10n.text(.itemDetail, lang: viewModel.language))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                if let entry, let tpl = viewModel.template(for: entry.templateId) {
                    Button {
                        viewModel.editingExistingEntry = entry
                        viewModel.editingTemplate = tpl
                    } label: {
                        HStack(spacing: 4) {
                            EndfieldIcon(.edit, size: 13, color: palette.ink)
                            LocalizedLabel(.edit, lang: viewModel.language, size: 12, weight: .medium)
                                .foregroundStyle(palette.ink)
                        }
                    }
                }
            }
        }
    }

    private func fieldRow(label: String, value: String, key: String, isSecret: Bool, isMono: Bool) -> some View {
        let revealed = !isSecret || revealedKeys.contains(key)
        return HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text(label)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(palette.muted)
                Text(revealed ? value : String(repeating: "•", count: min(24, max(8, value.count))))
                    .font(isMono ? EndfieldTypography.mono(size: 13) : .system(size: 13))
                    .foregroundStyle(palette.ink)
                    .lineLimit(3)
            }
            Spacer()
            HStack(spacing: 12) {
                if isSecret {
                    Button {
                        if revealedKeys.contains(key) {
                            revealedKeys.remove(key)
                        } else {
                            revealedKeys.insert(key)
                        }
                    } label: {
                        EndfieldIcon(revealed ? .eyeOff : .eye, size: 16, color: palette.muted)
                    }
                }
                Button {
                    viewModel.clipboard.copySecret(value, label: label, clearAfterSeconds: viewModel.payload.clipboardClearSeconds)
                } label: {
                    EndfieldIcon(.copy, size: 16, color: palette.marker)
                }
            }
        }
        .padding(.vertical, 10)
    }
}
