import Foundation
private struct DescentSealLayoutMetrics {
    let horizontalPadding: CGFloat
    let columnSpacing: CGFloat
    let sideWidth: CGFloat
    let inputWidth: CGFloat
    let contentHeight: CGFloat
    let recordHeight: CGFloat
    let informationHeight: CGFloat
    let inputSpacing: CGFloat
    let inputPadSize: CGSize

    init(size: CGSize, showsStageProgress: Bool) {
        horizontalPadding = min(42, max(20, size.width * 0.025))
        columnSpacing = min(24, max(12, size.width * 0.015))
        let columnWidth = max(1, size.width - horizontalPadding * 2 - columnSpacing * 2)
        sideWidth = min(350, columnWidth * 0.29)
        inputWidth = min(590, columnWidth - sideWidth * 2)
        // Leave the existing top-bar clearance intact. Size the input canvas
        // from the remaining height instead of letting its aspect ratio overflow.
        contentHeight = max(1, size.height - 62 - 14 - 28)
        recordHeight = min(contentHeight, max(440, sideWidth * 1448 / 1086))
        informationHeight = min(contentHeight, max(420, sideWidth * 1402 / 1122))
        inputSpacing = contentHeight < 560 ? 8 : 10
        let controlsHeight: CGFloat = 78 + 52
            + inputSpacing * (showsStageProgress ? 3 : 2)
            + (showsStageProgress ? 4 : 0)
        let padHeight = max(1, min(inputWidth / 0.78, contentHeight - controlsHeight))
        inputPadSize = CGSize(width: padHeight * 0.78, height: padHeight)
    }
}

let sizes: [CGSize] = [
    .init(width: 900, height: 600), .init(width: 960, height: 600),
    .init(width: 1024, height: 600), .init(width: 1024, height: 768),
    .init(width: 1180, height: 820), .init(width: 1366, height: 600),
    .init(width: 1366, height: 1024), .init(width: 2048, height: 1152)
]
let nodes: [CGPoint] = [
    .init(x:0.50,y:0.08), .init(x:0.22,y:0.25), .init(x:0.78,y:0.25), .init(x:0.50,y:0.33),
    .init(x:0.27,y:0.50), .init(x:0.73,y:0.50), .init(x:0.50,y:0.68), .init(x:0.30,y:0.82),
    .init(x:0.70,y:0.82), .init(x:0.50,y:0.94)
]
for size in sizes {
    for stages in [false, true] {
        let m = DescentSealLayoutMetrics(size: size, showsStageProgress: stages)
        let width = m.sideWidth * 2 + m.inputWidth + m.columnSpacing * 2 + m.horizontalPadding * 2
        let inputHeight = 78 + 52 + m.inputSpacing * (stages ? 3 : 2) + (stages ? 4 : 0) + m.inputPadSize.height
        precondition(width <= size.width + 0.001, "horizontal overflow")
        precondition(inputHeight <= m.contentHeight + 0.001, "input vertical overflow")
        precondition(m.recordHeight <= m.contentHeight && m.informationHeight <= m.contentHeight)
        precondition(m.contentHeight + 62 + 14 + 28 <= size.height + 0.001)
        precondition(m.inputPadSize.width <= m.inputWidth)
        precondition(m.inputPadSize.width >= 260 && m.inputPadSize.height >= 338)
        let nearest = nodes.enumerated().flatMap { i, a in nodes.dropFirst(i + 1).map { b in
            hypot((a.x - b.x) * m.inputPadSize.width, (a.y - b.y) * m.inputPadSize.height)
        }}.min()!
        precondition(nearest >= 64, "adjacent input hit targets overlap")
        print("PASS \(Int(size.width))x\(Int(size.height)) stages=\(stages ? 2 : 1) columns=\(Int(m.sideWidth))/\(Int(m.inputWidth))/\(Int(m.sideWidth)) pad=\(Int(m.inputPadSize.width))x\(Int(m.inputPadSize.height)) nodeGap=\(Int(nearest))")
    }
}
