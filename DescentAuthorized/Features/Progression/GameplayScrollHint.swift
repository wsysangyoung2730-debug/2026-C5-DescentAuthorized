import SwiftUI

struct GameplayScrollHint: View {
    var body: some View {
        Label("아래로 스크롤", systemImage: "arrow.down")
            .font(.caption.weight(.semibold))
            .foregroundStyle(DAColor.gold)
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .background(DAColor.background.opacity(0.94), in: Capsule())
            .padding(.trailing, 18)
            .padding(.top, 12)
            .allowsHitTesting(false)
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
