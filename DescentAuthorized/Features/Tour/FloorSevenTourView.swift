import Combine
import SwiftUI

struct TourRoomView: View {
    let sceneID: FloorSceneID
    let onExit: () -> Void

    var body: some View {
        if let geometry = TourGeometry.catalog[sceneID.rawValue] {
            TourRoomStage(sceneID: sceneID, geometry: geometry, onExit: onExit)
                .id(sceneID)
        } else {
            ContentUnavailableView {
                Label("탐방 공간을 불러올 수 없습니다", systemImage: "door.left.hand.closed")
            } actions: {
                Button("층 선택", action: onExit)
            }
        }
    }
}

private struct TourRoomStage: View {
    let sceneID: FloorSceneID
    let geometry: TourGeometry
    let onExit: () -> Void

    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reducedMotion
    @StateObject private var scene = RealitySceneController()
    @StateObject private var input: TourInput
    @GestureState private var stickOffset = CGSize.zero
    @State private var previousLook = CGSize.zero

    init(sceneID: FloorSceneID, geometry: TourGeometry, onExit: @escaping () -> Void) {
        self.sceneID = sceneID
        self.geometry = geometry
        self.onExit = onExit
        _input = StateObject(wrappedValue: TourInput(geometry: geometry))
    }

    private var roomReady: Bool {
        scene.loadState == RealitySceneController.LoadState.ready(sceneID)
    }

    var body: some View {
        GeometryReader { viewport in
            roomStage(size: viewport.size)
        }
        .onChange(of: roomReady, initial: true) { _, ready in
            if ready { input.connect(to: scene, sceneID: sceneID, geometry: geometry) }
            else { input.disconnect() }
        }
        .onChange(of: scenePhase, initial: true) { _, phase in
            input.suspended = phase != .active
            input.stick = .zero
            previousLook = .zero
        }
        .onChange(of: stickOffset) { _, offset in
            input.stick = SIMD2<Float>(Float(offset.width / 38), Float(-offset.height / 38))
        }
        .statusBarHidden(true)
        .onDisappear {
            input.disconnect()
            scene.unload()
        }
    }

    private func roomStage(size: CGSize) -> some View {
        ZStack {
            RealityStageView(sceneID: sceneID, reducedMotion: reducedMotion, controller: scene)
            if roomReady {
                Color.clear
                    .contentShape(Rectangle())
                    .frame(width: size.width * 0.60)
                    .gesture(lookGesture(size: size))
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .accessibilityHidden(true)
                controls
            }
        }
        .overlay(alignment: .topTrailing) {
            Button(action: onExit) {
                Image(systemName: "rectangle.portrait.and.arrow.right")
                    .font(.system(size: 18, weight: .medium))
                    .foregroundStyle(Color(red: 0.94, green: 0.87, blue: 0.74))
                    .frame(width: 44, height: 44)
                    .background(.black.opacity(0.72), in: Circle())
                    .overlay { Circle().strokeBorder(.white.opacity(0.25)) }
            }
            .buttonStyle(.plain)
            .accessibilityLabel("층 선택")
            .accessibilityValue(scene.loadState == .loading(sceneID) ? "공간 불러오는 중" : "")
            .padding(.trailing, 22)
            .padding(.top, 15)
        }
    }

    private var controls: some View {
        VStack {
            Text(sceneID.tourTitle)
                .font(.system(size: 18, weight: .semibold, design: .serif))
                .foregroundStyle(Color(red: 0.97, green: 0.86, blue: 0.66))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .padding(.horizontal, 26)
                .frame(height: 46)
                .background { Image("PostgameBrassPlate").resizable() }
                .allowsHitTesting(false)
            Spacer()
            HStack(alignment: .bottom) {
                movementStick
                Spacer()
                Label("드래그로 시점 회전", systemImage: "hand.draw")
                    .font(.caption.weight(.medium))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(.black.opacity(0.64), in: Capsule())
                    .allowsHitTesting(false)
            }
        }
        .foregroundStyle(Color(red: 0.94, green: 0.87, blue: 0.74))
        .padding(.horizontal, 22)
        .padding(.vertical, 14)
    }

    private var movementStick: some View {
        let diameter: CGFloat = 120
        let distance = hypot(stickOffset.width, stickOffset.height)
        let factor = 38 / max(38, distance)
        return ZStack {
            Circle()
                .fill(Color(white: 0.12).opacity(0.36))
                .overlay { Circle().strokeBorder(Color(white: 0.86).opacity(0.58), lineWidth: 1) }
            Group {
                Image(systemName: "arrowtriangle.up.fill").offset(y: -41)
                Image(systemName: "arrowtriangle.down.fill").offset(y: 41)
                Image(systemName: "arrowtriangle.left.fill").offset(x: -41)
                Image(systemName: "arrowtriangle.right.fill").offset(x: 41)
            }
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(Color(white: 0.92).opacity(0.87))
            .shadow(color: .black.opacity(0.55), radius: 1)
            Circle()
                .fill(RadialGradient(colors: [Color(white: 0.75), Color(white: 0.48)],
                                     center: .topLeading, startRadius: 1, endRadius: 34))
                .overlay { Circle().strokeBorder(.white.opacity(0.58), lineWidth: 1) }
                .shadow(color: .black.opacity(0.4), radius: 2, y: 1)
                .frame(width: 31, height: 31)
                .offset(x: stickOffset.width * factor, y: stickOffset.height * factor)
        }
        .frame(width: diameter, height: diameter)
        .contentShape(Circle())
        .gesture(DragGesture(minimumDistance: 0).updating($stickOffset) { value, offset, _ in
            offset = CGSize(width: value.location.x - diameter / 2, height: value.location.y - diameter / 2)
        })
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("이동 조이스틱")
        .accessibilityHint("두 번 탭하면 앞으로 한 걸음 이동합니다. 동작에서 다른 방향을 선택할 수 있습니다.")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { input.step([0, 1]) }
        .accessibilityAction(named: Text("앞으로 이동")) { input.step([0, 1]) }
        .accessibilityAction(named: Text("뒤로 이동")) { input.step([0, -1]) }
        .accessibilityAction(named: Text("왼쪽으로 이동")) { input.step([-1, 0]) }
        .accessibilityAction(named: Text("오른쪽으로 이동")) { input.step([1, 0]) }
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
    var pose: TourMovement

    init(geometry: TourGeometry) {
        pose = TourMovement(geometry: geometry)
    }

    var stick = SIMD2<Float>.zero
    var suspended = false
    private var frames: (any Cancellable)?

    #if DEBUG
    private var captureTask: Task<Void, Never>?
    #endif

    func connect(to scene: RealitySceneController, sceneID: FloorSceneID, geometry: TourGeometry) {
        frames?.cancel()
        pose = TourMovement(geometry: geometry)
        #if DEBUG
        if let flag = CommandLine.arguments.firstIndex(of: "-tour-qa-view"),
           CommandLine.arguments.indices.contains(flag + 1) {
            let viewpoint = CommandLine.arguments[flag + 1]
            pose = TourMovement.preview(viewpoint, geometry: geometry, sceneID: sceneID.rawValue)
            if viewpoint == "sweep" {
                captureTask?.cancel()
                captureTask = Task { [weak self] in
                    await scene.captureTourSweep(sceneID: sceneID, geometry: geometry) { self?.pose = $0 }
                }
            }
        }
        #endif
        frames = scene.startTour(sceneID: sceneID, geometry: geometry) { [weak self] elapsed in
            guard let self else { return TourMovement(geometry: geometry) }
            if !suspended { pose.advance(stick: stick, elapsed: elapsed) }
            return pose
        }
    }

    func step(_ direction: SIMD2<Float>) {
        guard !suspended else { return }
        // One VoiceOver action takes a short step through the same collision checks as a drag.
        for _ in 0..<3 { pose.advance(stick: direction, elapsed: 0.08) }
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
