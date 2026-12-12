import SwiftUI
import UniformTypeIdentifiers

private struct BinaryBackupDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.data] }
    var data: Data

    init(data: Data) {
        self.data = data
    }

    init(configuration: ReadConfiguration) throws {
        self.data = configuration.file.regularFileContents ?? Data()
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

struct BackupRestoreSheetView: View {
    @Bindable var viewModel: VaultViewModel
    @Environment(\.palette) private var palette
    @Environment(\.dismiss) private var dismiss

    private enum RestoreUnlockMode: String, CaseIterable, Identifiable {
        case password, pokey
        var id: String { rawValue }
    }

    @State private var exportDoc: BinaryBackupDocument?
    @State private var exportFilename = "protoorigin-backup.pobackup"
    @State private var showExporter = false
    @State private var showImporter = false

    @State private var selectedSnapshotData: Data?
    @State private var selectedSnapshotName: String?
    @State private var unlockMode: RestoreUnlockMode = .password
    @State private var restorePassword = ""
    @State private var recoveryFile: Data?
    @State private var newPassword = ""
    @State private var confirmPassword = ""
    @State private var importingKey = false
    @State private var restoreError: String?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if viewModel.isUnlocked {
                        sectionHeader("桌面与 iOS 通用备份 (.pobackup)")
                        VStack(alignment: .leading, spacing: 10) {
                            Text("包含条目、分类及回收站，不包含本机设置、设备凭据和授权。可用主密码或对应的 .pokey 恢复。")
                                .font(.system(size: 12))
                                .foregroundStyle(palette.muted)

                            Button {
                                do {
                                    exportDoc = try BinaryBackupDocument(data: viewModel.exportVaultSnapshotData())
                                    exportFilename = "protoorigin-backup.pobackup"
                                    showExporter = true
                                } catch {
                                    restoreError = error.localizedDescription
                                }
                            } label: {
                                HStack {
                                    EndfieldIcon(.backup, size: 16, color: palette.onAccent)
                                    Text("导出 .pobackup 加密快照")
                                        .font(.system(size: 13, weight: .bold))
                                }
                                .foregroundStyle(palette.onAccent)
                                .frame(maxWidth: .infinity, minHeight: 42)
                                .background(palette.accent)
                                .clipShape(RoundedRectangle(cornerRadius: 10))
                            }
                            .buttonStyle(.plain)
                        }
                        .padding(14)
                        .background(palette.panel)
                        .overlay(RoundedRectangle(cornerRadius: 12).stroke(palette.line, lineWidth: 1))
                        .clipShape(RoundedRectangle(cornerRadius: 12))

                        sectionHeader("恢复凭据 (.pokey)")
                        VStack(alignment: .leading, spacing: 10) {
                            Text("请将 .pokey 恢复密钥与加密快照分开离线存放，切勿上传至公共云盘。")
                                .font(.system(size: 12))
                                .foregroundStyle(palette.muted)

                            HStack {
                                Button("导出 .pokey 文件") {
                                    do {
                                        exportDoc = try BinaryBackupDocument(data: VaultBackup.recoveryFile(viewModel.payload.backupIdentity))
                                        exportFilename = "protoorigin-recovery.pokey"
                                        showExporter = true
                                    } catch {
                                        restoreError = error.localizedDescription
                                    }
                                }
                                Button(viewModel.clipboard.copiedLabel == ".pokey" ? "已复制" : "复制恢复凭据") {
                                    do {
                                        let file = try VaultBackup.recoveryFile(viewModel.payload.backupIdentity)
                                        viewModel.clipboard.copySecret(String(decoding: file, as: UTF8.self), label: ".pokey",
                                                                        clearAfterSeconds: viewModel.payload.clipboardClearSeconds)
                                    } catch {
                                        restoreError = error.localizedDescription
                                    }
                                }
                            }
                            .buttonStyle(.bordered)
                        }
                        .padding(14)
                        .background(palette.panel)
                        .overlay(RoundedRectangle(cornerRadius: 12).stroke(palette.line, lineWidth: 1))
                        .clipShape(RoundedRectangle(cornerRadius: 12))

                    }
                    sectionHeader("恢复为独立的新库 · 保留已有保险库")
                    Text("恢复后请重新导出本机恢复凭据，同步需重新配对。")
                        .font(.caption).foregroundStyle(palette.muted)
                    VStack(alignment: .leading, spacing: 10) {
                        Button {
                            restoreError = nil
                            importingKey = false
                            showImporter = true
                        } label: {
                            HStack {
                                EndfieldIcon(.folder, size: 16, color: palette.marker)
                                Text(selectedSnapshotName ?? "选择 .pobackup 或旧版 .poenc")
                                    .font(.system(size: 13, weight: .medium))
                                    .foregroundStyle(palette.ink)
                                Spacer()
                                EndfieldIcon(.right, size: 12, color: palette.faint)
                            }
                            .padding(.horizontal, 12)
                            .frame(minHeight: 42)
                            .background(palette.soft)
                            .overlay(RoundedRectangle(cornerRadius: 9).stroke(palette.line, lineWidth: 1))
                            .clipShape(RoundedRectangle(cornerRadius: 9))
                        }
                        .buttonStyle(.plain)

                        Picker("解封方式", selection: $unlockMode) {
                            Text("使用主密码").tag(RestoreUnlockMode.password)
                            Text("使用 .pokey 密钥").tag(RestoreUnlockMode.pokey)
                        }
                        .pickerStyle(.segmented)

                        if unlockMode == .password {
                            SecureField("输入快照对应的主密码", text: $restorePassword)
                                .font(.system(size: 14))
                                .foregroundStyle(palette.ink)
                                .padding(12)
                                .background(palette.soft)
                                .overlay(RoundedRectangle(cornerRadius: 9).stroke(palette.line, lineWidth: 1))
                                .clipShape(RoundedRectangle(cornerRadius: 9))
                        } else {
                            Button(recoveryFile == nil ? "选择 .pokey 文件" : "已选择凭据，点击更换") {
                                importingKey = true
                                showImporter = true
                            }
                            .buttonStyle(.bordered)
                            PasteButton(payloadType: String.self) { values in
                                if let value = values.first { recoveryFile = Data(value.utf8) }
                            }
                            SecureField("设置新主密码（至少 4 位）", text: $newPassword)
                            SecureField("确认新主密码", text: $confirmPassword)
                        }

                        if let restoreError {
                            Text(restoreError)
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(palette.danger)
                        }

                        Button {
                            performRestore()
                        } label: {
                            Text("解密并恢复到本机")
                                .font(.system(size: 13, weight: .bold))
                                .foregroundStyle(palette.onAccent)
                                .frame(maxWidth: .infinity, minHeight: 42)
                                .background(selectedSnapshotData == nil ? palette.faint : palette.accent)
                                .clipShape(RoundedRectangle(cornerRadius: 10))
                        }
                        .buttonStyle(.plain)
                        .disabled(selectedSnapshotData == nil)
                    }
                    .padding(14)
                    .background(palette.panel)
                    .overlay(RoundedRectangle(cornerRadius: 12).stroke(palette.line, lineWidth: 1))
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                }
                .padding(16)
            }
            .background(palette.bg.ignoresSafeArea())
            .navigationTitle("备份与恢复")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("关闭") { dismiss() }
                }
            }
            .fileExporter(
                isPresented: $showExporter,
                document: exportDoc,
                contentType: .data,
                defaultFilename: exportFilename
            ) { result in
                exportDoc = nil
                switch result {
                case .success:
                    viewModel.showToast("导出成功")
                case .failure(let err):
                    viewModel.showToast("导出失败：\(err.localizedDescription)")
                }
            }
            .fileImporter(
                isPresented: $showImporter,
                allowedContentTypes: [.data]
            ) { result in
                switch result {
                case .success(let url):
                    let accessed = url.startAccessingSecurityScopedResource()
                    defer { if accessed { url.stopAccessingSecurityScopedResource() } }
                    do {
                        if importingKey {
                            recoveryFile = try Data(contentsOf: url)
                        } else {
                            selectedSnapshotData = try Data(contentsOf: url)
                            selectedSnapshotName = url.lastPathComponent
                        }
                        restoreError = nil
                    } catch {
                        restoreError = "读取快照失败：\(error.localizedDescription)"
                    }
                case .failure(let err):
                    restoreError = err.localizedDescription
                }
            }
        }
    }

    private func sectionHeader(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 11, weight: .bold))
            .foregroundStyle(palette.faint)
    }

    private func performRestore() {
        guard let data = selectedSnapshotData else { return }
        do {
            let credential: RestoreCredential
            if unlockMode == .password {
                credential = .password(restorePassword)
            } else {
                guard let recoveryFile else { throw VaultError("请选择恢复凭据") }
                guard newPassword == confirmPassword else { throw VaultError("两次输入的新密码不一致") }
                credential = .recovery(recoveryFile, newPassword: newPassword)
            }
            try viewModel.restoreFromSnapshot(data: data, credential: credential)
            viewModel.showToast("已从快照恢复保险库")
            dismiss()
        } catch {
            restoreError = error.localizedDescription
        }
    }
}
