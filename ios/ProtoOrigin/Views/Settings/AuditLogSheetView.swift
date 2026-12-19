import SwiftUI

struct AuditLogSheetView: View {
    @Bindable var viewModel: VaultViewModel
    @Environment(\.palette) private var palette
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Group {
                if viewModel.payload.auditLogs.isEmpty {
                    VStack(spacing: 12) {
                        EndfieldIcon(.safe, size: 28, color: palette.faint)
                        Text("暂无本地操作日志")
                            .font(.system(size: 14))
                            .foregroundStyle(palette.muted)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    List {
                        ForEach(viewModel.payload.auditLogs) { log in
                            HStack {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(log.actionCode)
                                        .font(EndfieldTypography.mono(size: 12, weight: .bold))
                                        .foregroundStyle(palette.marker)
                                }
                                Spacer()
                                Text(log.timestamp.formatted(date: .omitted, time: .standard))
                                    .font(EndfieldTypography.mono(size: 11))
                                    .foregroundStyle(palette.muted)
                            }
                            .padding(.vertical, 6)
                            .listRowBackground(palette.panel)
                        }
                    }
                    .scrollContentBackground(.hidden)
                }
            }
            .background(palette.bg.ignoresSafeArea())
            .navigationTitle("本地操作日志（最近 200 条）")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("关闭") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("清理") {
                        viewModel.update { $0.auditLogs.removeAll() }
                    }
                    .foregroundStyle(palette.danger)
                    .disabled(viewModel.payload.auditLogs.isEmpty)
                }
            }
        }
    }
}
