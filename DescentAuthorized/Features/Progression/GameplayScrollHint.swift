import SwiftUI

struct GameplayScrollHint: View {
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @EnvironmentObject private var appSettings: AppSettings

    var body: some View {
        Group {
            if systemReduceMotion || appSettings.reducedMotion {
                badge
            } else {
                badge.phaseAnimator([false, true]) { content, isLowered in
                    content.offset(y: isLowered ? 4 : 0)
                } animation: { _ in
                    .easeInOut(duration: 0.85)
                }
            }
        }
        .padding(.trailing, 18)
        .padding(.top, 12)
        .allowsHitTesting(false)
    }

    private var badge: some View {
        Label("아래로 스크롤", systemImage: "arrow.down")
            .font(.caption.weight(.semibold))
            .foregroundStyle(DAColor.gold)
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .background(DAColor.background.opacity(0.94), in: Capsule())
    }
}

private struct GameplayScrollHintModifier: ViewModifier {
    let isEnabled: Bool
    @State private var hasContentBelow = false

    func body(content: Content) -> some View {
        content
            .onScrollGeometryChange(for: Bool.self) { geometry in
                let bottom = geometry.contentSize.height + geometry.contentInsets.bottom
                let viewport = geometry.containerSize.height
                return viewport > 0 && bottom + geometry.contentInsets.top > viewport + 1
                    && bottom - (geometry.contentOffset.y + viewport) > 1
            } action: { _, hasMore in
                hasContentBelow = hasMore
            }
            .overlay(alignment: .topTrailing) {
                if isEnabled && hasContentBelow { GameplayScrollHint() }
            }
    }
}

extension View {
    func gameplayScrollHint(when enabled: Bool = true) -> some View {
        modifier(GameplayScrollHintModifier(isEnabled: enabled))
    }
}
