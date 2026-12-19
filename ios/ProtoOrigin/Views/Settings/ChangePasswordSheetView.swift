import SwiftUI

struct ChangePasswordSheetView: View {
    @Bindable var viewModel: VaultViewModel
    @Environment(\.palette) private var palette
    @Environment(\.dismiss) private var dismiss

    @State private var currentPassword = ""
    @State private var newPassword = ""
    @State private var confirmPassword = ""
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text("修改主密码后，将使用新的随机盐值重新加密本地保险库，Face ID 自动解锁需重新启用。")
                        .font(.system(size: 12))
                        .foregroundStyle(palette.muted)

                    VStack(spacing: 0) {
                        SecureField("当前主密码", text: $currentPassword)
                            .textContentType(.password)
                            .padding(14)
                        Divider().overlay(palette.line)
                        SecureField("新主密码（至少 4 个字符）", text: $newPassword)
                            .textContentType(.newPassword)
                            .padding(14)
                        Divider().overlay(palette.line)
                        SecureField("确认新主密码", text: $confirmPassword)
                            .textContentType(.newPassword)
                            .padding(14)
                    }
                    .font(.system(size: 14))
                    .foregroundStyle(palette.ink)
                    .background(palette.panel)
                    .overlay(RoundedRectangle(cornerRadius: 12).stroke(palette.line, lineWidth: 1))
                    .clipShape(RoundedRectangle(cornerRadius: 12))

                    if let errorMessage {
                        Text(errorMessage)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(palette.danger)
                            .padding(.horizontal, 4)
                    }

                    Button {
                        submit()
                    } label: {
                        Text("确认修改主密码")
                            .font(.system(size: 14, weight: .bold))
                            .foregroundStyle(palette.onAccent)
                            .frame(maxWidth: .infinity, minHeight: 46)
                            .background(palette.accent)
                            .clipShape(RoundedRectangle(cornerRadius: 10))
                    }
                    .buttonStyle(.plain)
                }
                .padding(16)
            }
            .background(palette.bg.ignoresSafeArea())
            .navigationTitle("修改主密码")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("取消") { dismiss() }
                }
            }
        }
    }

    private func submit() {
        guard newPassword == confirmPassword else {
            errorMessage = "两次输入的新主密码不一致"
            return
        }
        do {
            try viewModel.changeMasterPassword(currentPassword: currentPassword, newPassword: newPassword)
            viewModel.showToast("主密码已更新，使用 Face ID 需重新启用")
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
