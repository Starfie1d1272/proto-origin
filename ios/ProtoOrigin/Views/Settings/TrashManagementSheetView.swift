import SwiftUI

struct TrashManagementSheetView: View {
    @Bindable var viewModel: VaultViewModel
    @Environment(\.palette) private var palette
    @Environment(\.dismiss) private var dismiss
    @State private var purging: VaultEntry?
    @State private var confirmEmpty = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                HStack {
                    Text("自动清理周期")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(palette.ink)
                    Spacer()
                    Menu {
                        ForEach([7, 15, 30, 90], id: \.self) { days in
                            Button {
                                viewModel.update("SETTING_TRASH_RETENTION") {
                                    $0.trashRetentionDays = days
                                    $0.purgeExpiredTrash()
                                }
                            } label: {
                                HStack {
                                    Text("\(days) 天后自动清除")
                                    if viewModel.payload.trashRetentionDays == days {
                                        Image(systemName: "checkmark")
                                    }
                                }
                            }
                        }
                    } label: {
                        HStack(spacing: 6) {
                            Text("\(viewModel.payload.trashRetentionDays) 天")
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(palette.muted)
                            EndfieldIcon(.down, size: 12, color: palette.muted)
                        }
                        .padding(.vertical, 6)
                        .padding(.leading, 12)
                    }
                }
                .padding(.horizontal, 16)
                .frame(minHeight: 50)
                .background(palette.panel)

                Divider().overlay(palette.line)

                if viewModel.trashedEntries.isEmpty {
                    VStack(spacing: 12) {
                        EndfieldIcon(.trash, size: 28, color: palette.faint)
                        Text("回收站为空")
                            .font(.system(size: 14))
                            .foregroundStyle(palette.muted)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    List {
                        ForEach(viewModel.trashedEntries) { entry in
                            HStack(spacing: 10) {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(entry.name)
                                        .font(.system(size: 14, weight: .semibold))
                                        .foregroundStyle(palette.ink)
                                    if let deletedAt = entry.deletedAt {
                                        Text("删除于 \(deletedAt.formatted(date: .abbreviated, time: .shortened))")
                                            .font(.system(size: 11))
                                            .foregroundStyle(palette.muted)
                                    }
                                }
                                Spacer()
                                Button("恢复") {
                                    viewModel.setTrashed(entry, trashed: false)
                                }
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(palette.ink)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(palette.soft)
                                .clipShape(RoundedRectangle(cornerRadius: 6))
                                .buttonStyle(.plain)

                                Button("删除") {
                                    purging = entry
                                }
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(palette.danger)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(palette.dangerBg)
                                .clipShape(RoundedRectangle(cornerRadius: 6))
                                .buttonStyle(.plain)
                            }
                            .padding(.vertical, 4)
                            .listRowBackground(palette.panel)
                        }
                    }
                    .scrollContentBackground(.hidden)
                }
            }
            .background(palette.bg.ignoresSafeArea())
            .navigationTitle("回收站（\(viewModel.trashedEntries.count) 项）")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("关闭") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("清空") {
                        confirmEmpty = true
                    }
                    .foregroundStyle(palette.danger)
                    .disabled(viewModel.trashedEntries.isEmpty)
                }
            }
            .confirmationDialog("永久删除此条目并同步至其他设备？", isPresented: Binding(
                get: { purging != nil }, set: { if !$0 { purging = nil } }), titleVisibility: .visible, presenting: purging
            ) { entry in
                Button("永久删除", role: .destructive) { viewModel.update("PURGE_ITEM") { $0.purge([entry.id]) } }
            }
            .alert("清空回收站", isPresented: $confirmEmpty) {
                Button("取消", role: .cancel) {}
                Button("彻底清空", role: .destructive) {
                    viewModel.emptyTrash()
                }
            } message: {
                Text("清空操作将同步至其他设备，无法撤销。")
            }
        }
    }
}
