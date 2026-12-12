import SwiftUI

/// 分类文件夹与回收站管理视图
struct CategoriesView: View {
    @Bindable var viewModel: VaultViewModel
    @Environment(\.palette) private var palette

    @State private var editing: VaultCategory?
    @State private var draft = ""
    @State private var showEditor = false
    @State private var deleting: VaultCategory?
    @State private var purging: VaultEntry?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                EndfieldEyebrow(terraToken: "VAULT", suffix: "FOLDERS & TRASH")

                HStack(spacing: 10) {
                    EndfieldSpectrumBar(height: 24)
                    LocalizedLabel(.tabCategories, lang: viewModel.language, size: 26, weight: .bold)
                        .foregroundStyle(palette.ink)
                    Spacer()
                    Button {
                        editing = nil
                        draft = ""
                        showEditor = true
                    } label: {
                        Label("新建分类", systemImage: "plus").font(.subheadline.bold())
                    }
                    .foregroundStyle(palette.marker)
                }

                let counts = Dictionary(grouping: viewModel.activeEntries) { viewModel.payload.visibleCategoryID($0.category) }
                VStack(spacing: 0) {
                    ForEach(viewModel.payload.visibleCategories) { category in
                        if category.id != VaultCategory.unassigned { Divider().overlay(palette.line) }
                        HStack(spacing: 0) {
                            Button {
                                viewModel.selectedGroupFilter = nil
                                viewModel.selectedFolderFilter = category.id
                                viewModel.selectedTab = .items
                            } label: {
                                HStack(spacing: 10) {
                                    EndfieldIcon(.folder, size: 17, color: palette.marker)
                                    Text(category.name).font(.system(size: 14, weight: .medium)).foregroundStyle(palette.ink)
                                    Spacer()
                                    Text("\(counts[category.id]?.count ?? 0)")
                                        .font(EndfieldTypography.mono(size: 12)).foregroundStyle(palette.muted)
                                    EndfieldIcon(.right, size: 13, color: palette.faint)
                                }
                                .padding(.leading, 14)
                                .frame(minHeight: 50)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            Menu {
                                Button("重命名", systemImage: "pencil") {
                                    editing = category
                                    draft = category.name
                                    showEditor = true
                                }
                                if category.id != VaultCategory.unassigned {
                                    Button("删除分类", systemImage: "trash", role: .destructive) { deleting = category }
                                }
                            } label: {
                                Image(systemName: "ellipsis.circle").frame(width: 48, height: 48).foregroundStyle(palette.muted)
                            }
                            .accessibilityLabel("管理分类 \(category.name)")
                        }
                    }
                }
                .background(palette.panel)
                .overlay(RoundedRectangle(cornerRadius: 12).stroke(palette.line, lineWidth: 1))
                .clipShape(RoundedRectangle(cornerRadius: 12))

                // 回收站
                HStack {
                    LocalizedLabel(.trash, lang: viewModel.language, size: 12, weight: .bold)
                        .foregroundStyle(palette.faint)
                    Spacer()
                    Text("\(viewModel.trashedEntries.count) 项 · \(viewModel.payload.trashRetentionDays) 天保留")
                        .font(.system(size: 11))
                        .foregroundStyle(palette.muted)
                }
                .padding(.top, 4)

                if viewModel.trashedEntries.isEmpty {
                    HStack(spacing: 10) {
                        EndfieldIcon(.trash, size: 16, color: palette.faint)
                        Text("回收站为空")
                            .font(.system(size: 13))
                            .foregroundStyle(palette.muted)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(14)
                    .background(palette.panel)
                    .overlay(RoundedRectangle(cornerRadius: 12).stroke(palette.line, lineWidth: 1))
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                } else {
                    ForEach(viewModel.trashedEntries) { entry in
                        HStack(spacing: 10) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(entry.name)
                                    .font(.system(size: 14, weight: .medium))
                                    .foregroundStyle(palette.ink)
                                Text(viewModel.payload.categoryName(entry.category))
                                    .font(.system(size: 11))
                                    .foregroundStyle(palette.muted)
                            }
                            Spacer()
                            Button("还原") {
                                viewModel.setTrashed(entry, trashed: false)
                            }
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(palette.ok)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(palette.okBg)
                            .clipShape(RoundedRectangle(cornerRadius: 6))

                            Button("彻底删除") {
                                purging = entry
                            }
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(palette.danger)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(palette.dangerBg)
                            .clipShape(RoundedRectangle(cornerRadius: 6))
                        }
                        .padding(12)
                        .background(palette.panel)
                        .overlay(RoundedRectangle(cornerRadius: 12).stroke(palette.line, lineWidth: 1))
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 12)
            .padding(.bottom, 20)
        }
        .background(palette.bg.ignoresSafeArea())
        .alert(editing == nil ? "新建分类" : "重命名分类", isPresented: $showEditor) {
            TextField("分类名称", text: $draft)
            Button("取消", role: .cancel) {}
            Button("保存") {
                viewModel.update("SAVE_CATEGORY") { try $0.saveCategory(id: editing?.id, name: draft) }
            }
        } message: {
            if editing?.id == VaultCategory.unassigned {
                Text("默认分类名称仅在本机生效，留空可恢复默认名称。")
            }
        }
        .confirmationDialog("删除分类", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                            presenting: deleting) { category in
            Button("删除分类", role: .destructive) {
                viewModel.update("DELETE_CATEGORY") { try $0.deleteCategory(category.id) }
            }
        } message: { category in
            Text("删除「\(category.name)」后，条目将归入「\(viewModel.payload.unassignedName)」，回收站中的条目也会保留。")
        }
        .confirmationDialog("永久删除条目", isPresented: Binding(get: { purging != nil }, set: { if !$0 { purging = nil } }),
                            presenting: purging) { entry in
            Button("永久删除", role: .destructive) { viewModel.update("PURGE_ITEM") { $0.purge([entry.id]) } }
        } message: { entry in
            Text("永久删除「\(entry.name)」将同步到其他设备，无法撤销。")
        }
    }
}
