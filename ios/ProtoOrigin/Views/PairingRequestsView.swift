import SwiftUI

struct PairingRequestsView: View {
    @Bindable var viewModel: VaultViewModel
    @State private var requests: [PairingRequest] = []
    @State private var verified: Set<String> = []
    @State private var errorMessage: String?
    @State private var busy = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Button("刷新配对请求", systemImage: "arrow.clockwise") {
                Task { await refresh() }
            }
            if let errorMessage { Text(errorMessage).foregroundStyle(.red) }
            ForEach(requests) { request in
                let fp = request.fingerprint
                Text(request.label).font(.headline)
                Text(RelaySyncService.formatFingerprintBlocks(fp)).font(.system(.caption, design: .monospaced))
                Toggle("已与新设备核对完整指纹", isOn: Binding(
                    get: { verified.contains(fp) },
                    set: { if $0 { verified.insert(fp) } else { verified.remove(fp) } }))
                HStack {
                    Button("拒绝", role: .destructive) { decide(request, verifiedFingerprint: nil) }
                    Spacer()
                    Button("批准访问保险库") { decide(request, verifiedFingerprint: fp) }
                        .disabled(!verified.contains(fp))
                }
            }
        }
        .font(.subheadline)
        .disabled(busy)
        .task { await refresh() }
    }

    private func refresh() async {
        guard let session = viewModel.payload.syncSession else { return }
        busy = true
        defer { busy = false }
        do {
            let data = try await viewModel.relay.request(endpoint: viewModel.payload.relayEndpoint, path: "/pairings",
                session: session, pinnedCertSHA256: viewModel.payload.trustedRelayCertSHA256)
            requests = try JSONDecoder().decode([PairingRequest.Raw].self, from: data).map { try PairingRequest($0, session: session) }
            errorMessage = requests.isEmpty ? "暂无待配对设备" : nil
        } catch { errorMessage = error.localizedDescription }
    }

    private func decide(_ request: PairingRequest, verifiedFingerprint: String?) {
        let current = viewModel.generation
        busy = true
        Task {
            defer { busy = false }
            do {
                if verifiedFingerprint != nil {
                    _ = try await viewModel.bioAuth.evaluateFaceID(reason: "批准新设备加入保险库")
                }
                guard current == viewModel.generation, let session = viewModel.payload.syncSession,
                      request.expires_at > Int64(Date().timeIntervalSince1970) else { throw VaultError("配对申请已失效") }
                try await viewModel.relay.decide(request, fingerprint: verifiedFingerprint, session: session,
                    endpoint: viewModel.payload.relayEndpoint, pin: viewModel.payload.trustedRelayCertSHA256)
                requests.removeAll { $0.id == request.id }
                errorMessage = nil
            } catch { errorMessage = error.localizedDescription }
        }
    }
}
