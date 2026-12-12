import SwiftUI

@main
struct ProtoOriginApp: App {
    @Environment(\.scenePhase) private var scenePhase
    @State private var viewModel = VaultViewModel()
    @State private var shield: UIWindow?

    var body: some Scene {
        WindowGroup {
            ZStack {
                Group {
                    if viewModel.isUnlocked {
                        MainTabView(viewModel: viewModel).id(viewModel.generation)
                    } else {
                        UnlockView(viewModel: viewModel)
                    }
                }
                .environment(\.palette, viewModel.palette)
                .preferredColorScheme(preferredScheme)

                if let toast = viewModel.statusToast {
                    VStack {
                        Spacer()
                        Text(toast)
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(viewModel.palette.onAccent)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 10)
                            .background(viewModel.palette.accent)
                            .clipShape(Capsule())
                            .padding(.bottom, 96)
                    }
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                    .animation(.easeOut(duration: 0.2), value: viewModel.statusToast)
                }
            }
            .onChange(of: scenePhase, initial: true) { _, phase in
                viewModel.handleScenePhaseChange(phase)
                if phase == .active {
                    shield?.isHidden = true
                    shield = nil
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.willResignActiveNotification)) { _ in
                // 另一个窗口覆盖所有已弹出的系统和编辑 Sheet，消除后台快照的动画间隙。
                guard let scene = UIApplication.shared.connectedScenes.first as? UIWindowScene, shield == nil else { return }
                let cover = UIWindow(windowScene: scene)
                cover.windowLevel = .alert + 1
                cover.rootViewController = UIHostingController(rootView: PrivacyShieldOverlay().environment(\.palette, viewModel.palette))
                cover.isHidden = false
                shield = cover
            }
            .onReceive(NotificationCenter.default.publisher(for: UITextField.textDidChangeNotification)) { _ in
                viewModel.recordActivity()
            }
            .onReceive(NotificationCenter.default.publisher(for: UITextView.textDidChangeNotification)) { _ in
                viewModel.recordActivity()
            }
            .background(ActivityObserver(viewModel: viewModel))
            .task(id: viewModel.isUnlocked && scenePhase == .active) {
                while viewModel.isUnlocked && scenePhase == .active && !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(1))
                    if !Task.isCancelled { viewModel.checkIdleLock() }
                }
            }
            .task(id: scenePhase == .active ? viewModel.payload.syncSession?.deviceId : nil) {
                var tick = 0
                while scenePhase == .active && viewModel.payload.syncSession != nil && !Task.isCancelled {
                    if tick % 5 == 0 { await viewModel.triggerSyncNow(automatic: true) }
                    if !Task.isCancelled { await viewModel.receiveSignals(refresh: tick % 10 == 0) }
                    tick += 1
                    try? await Task.sleep(for: .seconds(3))
                }
            }
        }
    }

    private var preferredScheme: ColorScheme? {
        switch viewModel.themeMode {
        case .system: return nil
        case .dark: return .dark
        case .light: return .light
        }
    }
}

private struct PrivacyShieldOverlay: View {
    @Environment(\.palette) private var palette

    var body: some View {
        ZStack {
            palette.bg.ignoresSafeArea()
            VStack(spacing: 14) {
                EndfieldIcon(.crystal, size: 42, color: palette.volt)
                TerraScriptText(text: "PROTOCOL-ORIGINIUM", size: 13, tracking: 1.5, color: palette.muted)
            }
        }
    }
}

// 在主窗口观察触摸，弹窗、菜单和滚动都算活动，不抢占控件的手势。
private struct ActivityObserver: UIViewRepresentable {
    let viewModel: VaultViewModel

    final class Observer: UIGestureRecognizer {
        weak var model: VaultViewModel?
        override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
            model?.recordActivity()
            state = .failed
        }
    }

    func makeCoordinator() -> Observer { Observer() }
    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        let observer = context.coordinator
        observer.model = viewModel
        DispatchQueue.main.async { view.window?.addGestureRecognizer(observer) }
        return view
    }
    func updateUIView(_ view: UIView, context: Context) {}
    static func dismantleUIView(_ view: UIView, coordinator: Observer) {
        coordinator.view?.removeGestureRecognizer(coordinator)
    }
}
