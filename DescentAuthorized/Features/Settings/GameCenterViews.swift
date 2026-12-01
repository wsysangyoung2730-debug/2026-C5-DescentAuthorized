import GameKit
import SwiftUI
import UIKit

struct GameCenterAuthenticationView: UIViewControllerRepresentable {
    let viewController: UIViewController

    func makeUIViewController(context: Context) -> UIViewController {
        let container = UIViewController()
        container.view.backgroundColor = .black
        container.addChild(viewController)
        viewController.view.translatesAutoresizingMaskIntoConstraints = false
        container.view.addSubview(viewController.view)
        NSLayoutConstraint.activate([
            viewController.view.leadingAnchor.constraint(equalTo: container.view.leadingAnchor),
            viewController.view.trailingAnchor.constraint(equalTo: container.view.trailingAnchor),
            viewController.view.topAnchor.constraint(equalTo: container.view.topAnchor),
            viewController.view.bottomAnchor.constraint(equalTo: container.view.bottomAnchor)
        ])
        viewController.didMove(toParent: container)
        return container
    }

    func updateUIViewController(_ uiViewController: UIViewController, context: Context) {}

    static func dismantleUIViewController(
        _ uiViewController: UIViewController,
        coordinator: Void
    ) {
        guard let child = uiViewController.children.first else { return }
        child.willMove(toParent: nil)
        child.view.removeFromSuperview()
        child.removeFromParent()
    }
}

struct GameCenterDashboardView: UIViewControllerRepresentable {
    @Environment(\.dismiss) private var dismiss

    func makeCoordinator() -> Coordinator {
        Coordinator(onDismiss: dismiss.callAsFunction)
    }

    func makeUIViewController(context: Context) -> GKGameCenterViewController {
        let viewController = GKGameCenterViewController(state: .achievements)
        viewController.gameCenterDelegate = context.coordinator
        return viewController
    }

    func updateUIViewController(
        _ uiViewController: GKGameCenterViewController,
        context: Context
    ) {}

    final class Coordinator: NSObject, GKGameCenterControllerDelegate {
        private let onDismiss: () -> Void

        init(onDismiss: @escaping () -> Void) {
            self.onDismiss = onDismiss
        }

        func gameCenterViewControllerDidFinish(
            _ gameCenterViewController: GKGameCenterViewController
        ) {
            onDismiss()
        }
    }
}

struct ActOneLeaderboardButton: View {
    @EnvironmentObject private var gameCenter: GameCenterManager
    @State private var isOpening = false
    @State private var message: String?

    var body: some View {
        VStack(spacing: 6) {
            Button {
                message = nil
                if gameCenter.isAuthenticated {
                    isOpening = true
                } else {
                    message = "순위표를 보려면 기기 설정에서 Game Center 로그인을 확인해 주세요."
                    gameCenter.authenticate(force: true)
                }
            } label: {
                Label("Game Center 순위표", systemImage: "trophy")
            }
            .buttonStyle(PostgameButtonStyle())
            .disabled(isOpening)

            if let message {
                Text(message)
                    .font(.caption)
                    .multilineTextAlignment(.center)
            } else if gameCenter.hasPendingActOneClearTime {
                Text("이 계정의 최단 기록을 전송 대기 중입니다.")
                    .font(.caption)
            }
        }
        .onChange(of: gameCenter.isAuthenticated) { _, isAuthenticated in
            if isAuthenticated {
                message = nil
            }
        }
        .task(id: isOpening) {
            guard isOpening else { return }
            defer { isOpening = false }
            do {
                try await gameCenter.openActOneLeaderboard()
            } catch {
                if !Task.isCancelled { message = error.localizedDescription }
            }
        }
    }
}
