import SwiftUI

struct ItemEditorView: View {
    @Bindable var viewModel: VaultViewModel
    let template: TemplateDefinition
    let existingEntry: VaultEntry?
    @Environment(\.palette) private var palette
    @Environment(\.dismiss) private var dismiss
    @State private var item: VaultEntry
    @State private var revealed: Set<String> = []
    @State private var errorMessage: String?

    init(viewModel: VaultViewModel, template: TemplateDefinition, existingEntry: VaultEntry?) {
        self.viewModel = viewModel
        self.template = template
        self.existingEntry = existingEntry
        var draft = existingEntry ?? .draft(template)
        if viewModel.payload.visibleCategoryID(draft.category) == VaultCategory.unassigned { draft.category = nil }
        if existingEntry == nil, let filter = viewModel.selectedFolderFilter, filter != VaultCategory.unassigned {
            draft.category = filter
        }
        if draft.fields.isEmpty {
            draft.fields.append(VaultField(id: UUID().uuidString.lowercased(), label: "", mode: "secret", value: ""))
        } else if existingEntry != nil, template.tag != nil {
            let present = Set(draft.fields.compactMap { $0.role?.field.key })
            draft.fields += VaultEntry.draft(template).fields.filter { !present.contains($0.role?.field.key ?? "") }
        }
        _item = State(initialValue: draft)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Label(template.localizedLabel(viewModel.language), systemImage: "key")
                        .font(.headline).foregroundStyle(palette.marker)
                    Text(template.localizedDescription(viewModel.language)).font(.caption).foregroundStyle(palette.muted)
                    TextField("条目名称 · \(template.localizedExample(viewModel.language))", text: $item.name)
                        .padding(12).background(palette.soft, in: RoundedRectangle(cornerRadius: 10))
                    Picker("所属分类", selection: $item.category) {
                        ForEach(viewModel.payload.visibleCategories) { category in
                            Text(category.name).tag(category.id == VaultCategory.unassigned ? nil : Optional(category.id))
                        }
                    }
                    .pickerStyle(.menu)
                    .tint(palette.marker)

                    ForEach($item.fields) { $field in
                        let definition = field.role?.field ?? template.fields.first { $0.key == field.id }
                        let secret = field.isSecret
                        let value = Binding<String>(get: { field.value ?? "" }, set: { field.value = $0 })
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                if let definition {
                                    Text(definition.localizedLabel(viewModel.language))
                                } else {
                                    TextField("字段名称", text: $field.label)
                                    Toggle("保密", isOn: Binding(get: { secret }, set: { field.mode = $0 ? "secret" : "text" }))
                                        .fixedSize()
                                    Button(role: .destructive) { item.fields.removeAll { $0.id == field.id } } label: {
                                        Image(systemName: "trash")
                                    }
                                }
                                Spacer()
                                if secret {
                                    Button {
                                        if !revealed.insert(field.id).inserted { revealed.remove(field.id) }
                                    } label: {
                                        EndfieldIcon(revealed.contains(field.id) ? .eyeOff : .eye, size: 16, color: palette.muted)
                                    }
                                }
                            }
                            .font(.subheadline).foregroundStyle(palette.muted)
                            let hint = definition?.localizedPlaceholder(viewModel.language) ?? "字段内容"
                            Group {
                                if secret && !revealed.contains(field.id) {
                                    SecureField(hint, text: value)
                                } else if definition?.isMultiline == true || field.mode == "multiline" {
                                    TextEditor(text: value).frame(minHeight: 90).scrollContentBackground(.hidden)
                                } else {
                                    TextField(hint, text: value)
                                }
                            }
                            .font(definition?.isMonospace == true ? EndfieldTypography.mono(size: 13) : .body)
                            .textInputAutocapitalization(.never).autocorrectionDisabled()
                            .padding(11).background(palette.soft, in: RoundedRectangle(cornerRadius: 10))
                        }
                    }
                    if item.kind == "custom" {
                        Button("添加自定义字段", systemImage: "plus") {
                            item.fields.append(VaultField(id: UUID().uuidString.lowercased(), label: "", mode: "secret", value: ""))
                        }
                        .foregroundStyle(palette.marker)
                    }
                    TextField("附加信息 / 备注", text: Binding(get: { item.notes ?? "" }, set: { item.notes = $0 }), axis: .vertical)
                        .lineLimit(2...6).padding(12).background(palette.soft, in: RoundedRectangle(cornerRadius: 10))
                }
                .foregroundStyle(palette.ink)
                .padding(16)
            }
            .background(palette.bg.ignoresSafeArea())
            .navigationTitle(existingEntry == nil ? "新建条目" : "编辑条目")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L10n.text(.cancel, lang: viewModel.language)) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(L10n.text(.save, lang: viewModel.language)) {
                        do {
                            try viewModel.upsertEntry(item, replacing: existingEntry)
                            dismiss()
                        } catch {
                            errorMessage = error.localizedDescription
                        }
                    }
                }
            }
            .alert("无法保存", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
                Button("确定") {}
            } message: { Text(errorMessage ?? "") }
        }
    }
}
