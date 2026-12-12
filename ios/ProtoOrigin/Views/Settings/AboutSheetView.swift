import SwiftUI

struct AboutSheetView: View {
    @Bindable var viewModel: VaultViewModel
    @Environment(\.palette) private var palette
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    VStack(spacing: 10) {
                        EndfieldIcon(.crystal, size: 36, color: palette.volt)
                            .padding(16)
                            .background(palette.panel)
                            .overlay(RoundedRectangle(cornerRadius: 18).stroke(palette.volt, lineWidth: 1.5))
                            .clipShape(RoundedRectangle(cornerRadius: 18))

                        Text("ProtoOrigin")
                            .font(.system(size: 22, weight: .bold))
                            .foregroundStyle(palette.ink)

                        Text("协议源石 · 离线优先个人密钥库")
                            .font(.system(size: 13))
                            .foregroundStyle(palette.muted)

                        TerraScriptText(text: "PROTOCOL-ORIGINIUM", size: 12, tracking: 1.4, color: palette.muted)
                    }
                    .padding(.top, 12)

                    VStack(spacing: 0) {
                        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "—"
                        infoRow("当前版本", "v\(version) (iOS)")
                        Divider().overlay(palette.line)
                        infoRow("本地加密", "ChaCha20-Poly1305")
                        Divider().overlay(palette.line)
                        infoRow("开源协议", "MIT License")
                        Divider().overlay(palette.line)
                        infoRow("终末地字体", "EndfieldByButan (CC BY-NC 4.0)")
                    }
                    .background(palette.panel)
                    .overlay(RoundedRectangle(cornerRadius: 12).stroke(palette.line, lineWidth: 1))
                    .clipShape(RoundedRectangle(cornerRadius: 12))

                    Button {
                        dismiss()
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                            viewModel.showAuditLogSheet = true
                        }
                    } label: {
                        HStack {
                            EndfieldIcon(.safe, size: 16, color: palette.marker)
                            Text("查看本地操作日志（\(viewModel.payload.auditLogs.count) 条）")
                                .font(.system(size: 14, weight: .medium))
                                .foregroundStyle(palette.ink)
                            Spacer()
                            EndfieldIcon(.right, size: 13, color: palette.faint)
                        }
                        .padding(.horizontal, 14)
                        .frame(minHeight: 48)
                        .background(palette.panel)
                        .overlay(RoundedRectangle(cornerRadius: 12).stroke(palette.line, lineWidth: 1))
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                .padding(16)
            }
            .background(palette.bg.ignoresSafeArea())
            .navigationTitle("关于 ProtoOrigin")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                }
            }
        }
    }

    private func infoRow(_ label: String, _ value: String) -> some View {
        HStack {
            Text(label)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(palette.muted)
            Spacer()
            Text(value)
                .font(EndfieldTypography.mono(size: 12))
                .foregroundStyle(palette.ink)
        }
        .padding(.horizontal, 14)
        .frame(minHeight: 48)
    }
}
