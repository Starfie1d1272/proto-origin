import SwiftUI

struct ConflictView: View {
    @Bindable var viewModel: VaultViewModel
    let remote: VaultRecord
    @Environment(\.palette) private var palette
    @State private var selected: Set<String> = []

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("同步冲突").font(.headline)
            switch remote {
            case .category(let category):
                Text("本机「\(viewModel.payload.categoryName(category.id))」 · 远端「\(category.deleted ? "已删除" : category.name)」")
            case .item(let other):
                if let local = viewModel.payload.entries.first(where: { $0.id == other.id }) {
                    Text("本机「\(local.name)」 · 远端「\(other.name)」\(other.trashed ? "（回收站）" : "")")
                    if local.templateId == other.templateId {
                        let ids = Set(local.fields.map(\.id) + other.fields.map(\.id))
                        ForEach(ids.sorted(), id: \.self) { id in
                            let here = local.fields.first { $0.id == id }
                            let there = other.fields.first { $0.id == id }
                            if here != there {
                                Toggle("采用远端「\(there?.label ?? here?.label ?? "")」\(there == nil ? "（删除）" : "")",
                                       isOn: Binding(get: { selected.contains(id) }, set: { chosen in
                                    if chosen { selected.insert(id) } else { selected.remove(id) }
                                }))
                            }
                        }
                        if !selected.isEmpty {
                            Button("合并选中字段，其余保留本机") {
                                var merged = local
                                merged.fields.removeAll { selected.contains($0.id) }
                                merged.fields += other.fields.filter { selected.contains($0.id) }
                                resolve(.item(merged))
                            }
                        }
                    }
                }
            case .deleted: EmptyView()
            }
            HStack {
                Button("保留本机") { resolve(nil) }
                Spacer()
                Button("采用远端") { resolve(remote) }
            }
            .buttonStyle(.bordered)
        }
        .font(.subheadline)
        .foregroundStyle(palette.ink)
        .padding(14)
        .background(palette.panel, in: RoundedRectangle(cornerRadius: 12))
    }

    private func resolve(_ choice: VaultRecord?) {
        viewModel.update("RESOLVE_CONFLICT") { data in
            guard data.journal.conflicts.removeValue(forKey: remote.id) == remote else { throw VaultError("冲突已更新") }
            if let choice {
                if choice == remote {
                    data.journal.dirty.remove(remote.id)
                } else if case .item(let merged) = choice {
                    try merged.validate(editing: true)
                }
                data.apply(choice)
            }
        }
    }
}
