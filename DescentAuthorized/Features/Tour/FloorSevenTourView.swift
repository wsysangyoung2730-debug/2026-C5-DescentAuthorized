import Combine
import SwiftUI

struct FloorSevenTourView: View {
    let onExit: () -> Void

    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reducedMotion
    @StateObject private var scene = RealitySceneController()
    @StateObject private var input = TourInput()
    @GestureState private var stickOffset = CGSize.zero
    @State private var previousLook = CGSize.zero

    var body: some View {
        GeometryReader { viewport in
            ZStack {
                RealityStageView(sceneID: .floor07CoordinateResidue, reducedMotion: reducedMotion,
                                 controller: scene, onReturnToTitle: onExit)
                if scene.loadState == .ready(.floor07CoordinateResidue) {
                    Color.clear
                        .contentShape(Rectangle())
                        .frame(width: viewport.size.width * 0.60)
                        .frame(maxWidth: .infinity, alignment: .trailing)
                        .gesture(lookGesture(size: viewport.size))
                        .accessibilityHidden(true)
                    VStack {
                        HStack {
                            Button(action: onExit) { Label("층 선택", systemImage: "chevron.left") }
                                .buttonStyle(.plain)
                                .padding(12)
                                .background(.black.opacity(0.65), in: Capsule())
                            Spacer()
                            Text("제7층 · 좌표 교정 구역")
                                .font(.headline)
                                .padding(12)
                                .background(.black.opacity(0.65), in: Capsule())
                        }
                        Spacer()
                        HStack(alignment: .bottom) {
                            movementStick
                            Spacer()
                            Label("드래그로 둘러보기", systemImage: "hand.draw")
                                .font(.caption)
                                .padding(10)
                                .background(.black.opacity(0.65), in: Capsule())
                                .allowsHitTesting(false)
                        }
                    }
                    .foregroundStyle(.white)
                    .padding(22)
                }
            }
        }
        .onChange(of: scene.loadState, initial: true) { _, state in
            guard state == .ready(.floor07CoordinateResidue) else { return }
            input.connect(to: scene)
        }
        .onChange(of: scenePhase, initial: true) { _, phase in
            input.suspended = phase != .active
            input.stick = .zero
            previousLook = .zero
        }
        .onChange(of: stickOffset) { _, offset in
            input.stick = SIMD2<Float>(Float(offset.width / 38), Float(-offset.height / 38))
        }
        .onDisappear {
            input.disconnect()
            scene.unload()
        }
    }

    private var movementStick: some View {
        let distance = hypot(stickOffset.width, stickOffset.height)
        let factor = 38 / max(38, distance)
        return ZStack {
            Circle().fill(.black.opacity(0.54))
            Circle().stroke(.white.opacity(0.55), lineWidth: 1)
            Image(systemName: "arrow.up.and.down.and.arrow.left.and.right")
                .foregroundStyle(.white.opacity(0.65))
                .font(.title)
            Circle().fill(.white.opacity(0.55))
                .frame(width: 31, height: 31)
                .offset(x: stickOffset.width * factor, y: stickOffset.height * factor)
        }
        .frame(width: 106, height: 106)
        .contentShape(Circle())
        .gesture(DragGesture(minimumDistance: 0).updating($stickOffset) { value, offset, _ in
            offset = CGSize(width: value.location.x - 53, height: value.location.y - 53)
        })
        .accessibilityLabel("이동 조이스틱")
        .accessibilityHint("가고 싶은 방향으로 밀어서 이동합니다.")
    }

    private func lookGesture(size: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                let deltaX = value.translation.width - previousLook.width
                let deltaY = value.translation.height - previousLook.height
                previousLook = value.translation
                guard !input.suspended else { return }
                input.pose.look(horizontal: Float(deltaX / max(1, size.width)) * .pi * 1.8,
                                vertical: Float(-deltaY / max(1, size.height)) * .pi * 0.65)
            }
            .onEnded { _ in previousLook = .zero }
    }
}

@MainActor
private final class TourInput: ObservableObject {
    var pose = FloorSevenTourMovement()
    var stick = SIMD2<Float>.zero
    var suspended = false
    private var frames: (any Cancellable)?

    #if DEBUG
    private var captureTask: Task<Void, Never>?
    #endif

    func connect(to scene: RealitySceneController) {
        frames?.cancel()
        #if DEBUG
        if let flag = CommandLine.arguments.firstIndex(of: "-tour-qa-view"),
           CommandLine.arguments.indices.contains(flag + 1) {
            let viewpoint = CommandLine.arguments[flag + 1]
            pose = FloorSevenTourMovement.preview(viewpoint)
            if viewpoint == "sweep" {
                captureTask?.cancel()
                captureTask = Task { [weak self] in
                    await scene.captureFloorSevenTourSweep { self?.pose = $0 }
                }
            }
        }
        #endif
        frames = scene.startFloorSevenTour { [weak self] elapsed in
            guard let self else { return FloorSevenTourMovement() }
            if !suspended { pose.advance(stick: stick, elapsed: elapsed) }
            return pose
        }
    }

    func disconnect() {
        #if DEBUG
        captureTask?.cancel()
        captureTask = nil
        #endif
        frames?.cancel()
        frames = nil
        stick = .zero
    }
}
