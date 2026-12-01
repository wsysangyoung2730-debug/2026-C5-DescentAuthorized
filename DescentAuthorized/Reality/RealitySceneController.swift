import Combine
import Foundation
import RealityKit
import UIKit
import ImageIO
import os
import Darwin

struct BattleCameraInteractionConfiguration: Equatable, Sendable {
    let maximumYaw: Float
    let maximumUpwardPitch: Float
    let maximumDownwardPitch: Float
    let yawRadiansPerViewport: Float
    let pitchRadiansPerViewport: Float
    let minimumFieldOfViewScale: Float
    let maximumFieldOfViewScale: Float

    static let standard = BattleCameraInteractionConfiguration(
        maximumYaw: .pi * 28 / 180,
        maximumUpwardPitch: .pi * 6 / 180,
        maximumDownwardPitch: .pi * 3 / 180,
        yawRadiansPerViewport: .pi * 48 / 180,
        pitchRadiansPerViewport: .pi * 18 / 180,
        minimumFieldOfViewScale: 0.95,
        maximumFieldOfViewScale: 1.10
    )

    static let floor10Investigation = investigation(maximumYawDegrees: 24)
    static let floor8Investigation = investigation(maximumYawDegrees: 28)
    static let floor9Investigation = investigation(maximumYawDegrees: 65)

    /// Creates a floor investigation camera with a shared drag response while
    /// allowing each scene to expose the horizontal range its clues require.
    static func investigation(maximumYawDegrees: Float) -> Self {
        BattleCameraInteractionConfiguration(
            maximumYaw: .pi * maximumYawDegrees / 180,
            maximumUpwardPitch: .pi * 10 / 180,
            maximumDownwardPitch: .pi * 12 / 180,
            yawRadiansPerViewport: .pi * 48 / 180,
            pitchRadiansPerViewport: .pi * 22 / 180,
            minimumFieldOfViewScale: 1,
            maximumFieldOfViewScale: 1
        )
    }
}

struct RealityProjectedInvestigationAnchor: Equatable, Sendable {
    let point: CGPoint
}

enum Floor10OpeningCameraFocus: Equatable, Sendable {
    case rising
    case trainingTarget
    case surroundingDesk(Int)
    case damagedRoom
    case lockedDoor
    case settled
}

@MainActor
final class RealitySceneController: ObservableObject {
    private struct AuthoredCameraSnapshot {
        let transformMatrix: simd_float4x4
        let camera: PerspectiveCameraComponent
    }

    private struct InvestigationAnchorDefinition {
        let id: String
        let entityName: String
        let normalizedPosition: SIMD3<Float>
    }

    enum LoadState: Equatable {
        case idle
        case loading(FloorSceneID)
        case ready(FloorSceneID)
        case failed(FloorSceneID, String)
    }

    @Published private(set) var loadState: LoadState = .idle
    @Published private(set) var missingEntityRoles: [RealityEntityRole] = []
    @Published private(set) var projectedMagicBoard: RealityProjectedBoard?
    @Published private(set) var projectedEnemyIntentFrame: CGRect?
    @Published private(set) var projectedInvestigationAnchors: [String: RealityProjectedInvestigationAnchor] = [:]
    @Published private(set) var cameraFadeOpacity: Double = 0
    @Published private(set) var isCameraTransitioning = false
    @Published private(set) var isBossRoomSweepActive = false
    @Published private(set) var isBattleCameraInteractionEnabled = false
    @Published private(set) var isBattleCameraAdjusted = false
    @Published private(set) var isDescentFailurePresentationActive = false
    @Published private(set) var loadingProgress: Double = 0

    @Published private(set) var isRewardAppearanceComplete = false
    private var rewardAppearanceStartTask: Task<Void, Never>?

    let registry = RealityEntityRegistry()

    private weak var arView: ARView?
    private var graphicsQuality: GraphicsQuality = .medium
    private var appliedGraphicsQuality: GraphicsQuality?
    private weak var graphicsQualityView: ARView?
    private var sceneAnchor: AnchorEntity?
    private var cameraEntity: PerspectiveCamera?
    private var loadCancellable: AnyCancellable?
    private var actorLoadCancellable: AnyCancellable?
    private var environmentTask: Task<Void, Never>?
    private var loadMeasurements: [String: Double] = [:]
    private var loadStartedAt = Date()
    private var actorStartedAt = Date()
    private static let loadLog = Logger(subsystem: "com.wsysangyoung.DescentAuthorized", category: "SceneLoading")
    private var cameraTransitionTask: Task<Void, Never>?
    private var bossRoomSweepGeneration: UInt64 = 0
    private var bossRoomSweepSuspended = false
    private var bossRoomSweepSkipRequested = false
    private var battleCameraImpactTask: Task<Void, Never>?
    private var actorMotionSuspended = false
    private let actorMotion = RealityActorMotionPlayer()
    private var enemyPreviewRevealTask: Task<Void, Never>?
    private var investigationAnchorEntities: [String: Entity] = [:]
    private var isProjectionRefreshScheduled = false
    private weak var revealingEnemyPreviewActor: Entity?
    private var enemyPreviewFinalTransform: Transform?
    private var sceneLoadGeneration: UInt64 = 0
    private var cameraTransitionGeneration: UInt64 = 0
    private var battleCameraImpactGeneration: UInt64 = 0
    private var descentCameraEffectGeneration: UInt64 = 0
    private var floor10OpeningCameraGeneration: UInt64 = 0
    private var enemyPreviewRevealGeneration: UInt64 = 0
    private var requestedSceneID: FloorSceneID?
    private var prefetchCombatBusy = false
    private var prefetchEncounterActive = false
    private var prefetchFrameSubscription: (any Cancellable)?
    private var lastFrameStall = Date.distantPast
    private var lastInteractiveWork = Date.distantPast

    func setPrefetchCombatBusy(_ busy: Bool) {
        prefetchCombatBusy = busy
        if busy { noteInteractiveWork() }
    }

    func noteInteractiveWork() { lastInteractiveWork = Date() }

    private var canStartSpeculativeResource: Bool {
        guard case .ready = loadState else { return false }
        return !prefetchCombatBusy && !isCameraTransitioning
            && Date().timeIntervalSince(lastInteractiveWork) > 1.2
            && Date().timeIntervalSince(lastFrameStall) > 2
            && UIApplication.shared.applicationState == .active
            && ProcessInfo.processInfo.thermalState != .serious
            && ProcessInfo.processInfo.thermalState != .critical
            && (os_proc_available_memory() == 0 || os_proc_available_memory() > 256 * 1024 * 1024)
    }

    private var requestedCameraPreset: RealityCameraPreset = .main
    private var activeCameraName: String?
    private var pendingCameraName: String?
    private var authoredCameraSnapshots: [String: AuthoredCameraSnapshot] = [:]
    private var battleSubjectSnapshot: (name: String, snapshot: AuthoredCameraSnapshot)?
    private var activeUsesBattleFraming = false

    private func resolvedCameraSnapshot(_ name: String) -> AuthoredCameraSnapshot? {
        if requestedCameraPreset == .battle, let subject = battleSubjectSnapshot, subject.name == name {
            return subject.snapshot
        }
        return authoredCameraSnapshots[name]
    }
    private var battleCameraYaw: Float = 0
    private var battleCameraPitch: Float = 0
    private var battleCameraFieldOfViewScale: Float = 1
    private var battleCameraLookStartYaw: Float = 0
    private var battleCameraLookStartPitch: Float = 0
    private var battleCameraZoomStartFieldOfViewScale: Float = 1
    private var requestedErasureZones: [ErasureZone] = []
    private var requestedBattleState: BattleState?
    private var requestedReducedMotion = false
    private var requestedEnemyPreviewVisibility = true
    private var requestedDescentState: RealityDescentPresentationState = .inactive
    private var requestedRewardState: RealityRewardPresentationState = .inactive
    private var isRewardPresentationSuspended = false
    private var pendingCombatCues: [RealityCombatCue] = []
    private let erasureZoneRenderer = RealityErasureZoneRenderer()
    private let combatVFXRenderer = RealityCombatVFXRenderer()
    private let combatStatusRenderer = RealityCombatStatusRenderer()
    private let progressionVFXRenderer = RealityProgressionVFXRenderer()
    private let observatoryAmbientMotion = ObservatoryAmbientMotion()

    func attach(to arView: ARView) {
        combatVFXRenderer.onIntentLayoutChanged = { [weak self] in
            self?.scheduleBoardProjectionRefresh()
        }
        guard self.arView !== arView else {
            scheduleBoardProjectionRefresh()
            return
        }

        if let sceneAnchor {
            self.arView?.scene.removeAnchor(sceneAnchor)
            arView.scene.addAnchor(sceneAnchor)
        }
        self.arView = arView
        prefetchFrameSubscription?.cancel()
        prefetchFrameSubscription = arView.scene.subscribe(to: SceneEvents.Update.self) { [weak self] event in
            guard event.deltaTime > 0.04 else { return }
            Task { @MainActor [weak self] in self?.lastFrameStall = Date() }
        }
        scheduleBoardProjectionRefresh()
    }

    func load(sceneID: FloorSceneID, cameraPreset: RealityCameraPreset, bundle: Bundle = .main) {
        requestedCameraPreset = cameraPreset
        if requestedSceneID == sceneID {
            switch loadState {
            case .loading:
                return
            case .ready:
                transitionCamera(to: cameraPreset)
                return
            default:
                break
            }
        }

        guard let arView else { return }
        let descriptor = RealitySceneDescriptor.descriptor(for: sceneID)
        guard let url = bundle.url(
            forResource: graphicsQuality.resourceName(for: sceneID),
            withExtension: "usdc",
            subdirectory: descriptor.resourceSubdirectory
        ) else {
            fail(sceneID: sceneID, message: "3D 장면 파일을 찾을 수 없습니다: \(descriptor.resourceName).usdc")
            return
        }

        unload()
        requestedSceneID = sceneID
        requestedCameraPreset = cameraPreset
        loadState = .loading(sceneID)
        loadingProgress = 0.12
        let loadGeneration = sceneLoadGeneration
        loadingProgress = 0.2
        loadStartedAt = Date()
        loadMeasurements = [:]
        Self.loadLog.notice("room.begin \(sceneID.rawValue, privacy: .public) quality=\(self.graphicsQuality.rawValue, privacy: .public)")
        let prepared = PreparedRealityAssets.shared
        let auxiliaryURLs = auxiliaryAssetURLs(descriptor: descriptor, quality: graphicsQuality, bundle: bundle)
        prepared.prepareAuxiliary(urls: auxiliaryURLs)
        let rewards = rewardAssetURLs(descriptor: descriptor, quality: graphicsQuality, bundle: bundle)
            + Array(RealityCombatEffectLibrary.resources(for: descriptor, bundle: bundle).values)
        let rewardResources: AnyPublisher<[URL: Entity], Error>
        if rewards.isEmpty {
            // Residual rooms have no reward device. Zip still needs one value
            // before it can hand the decoded room to install().
            rewardResources = Just([URL: Entity]())
                .setFailureType(to: Error.self).eraseToAnyPublisher()
        } else {
            rewardResources = Publishers.MergeMany(rewards.map { resourceURL in
                prepared.cloneAuxiliary(url: resourceURL).map { (resourceURL, $0) }.eraseToAnyPublisher()
            }).collect().map { Dictionary(uniqueKeysWithValues: $0) }.eraseToAnyPublisher()
        }
        loadCancellable = prepared.takeRoom(url: url)
            .handleEvents(receiveOutput: { [weak self] _ in
                guard let self else { return }
                self.loadMeasurements["decodedSeconds"] = Date().timeIntervalSince(self.loadStartedAt)
                Self.loadLog.notice("room.decoded seconds=\(Date().timeIntervalSince(self.loadStartedAt))")
            })
            .zip(rewardResources)
            .receive(on: DispatchQueue.main)
            .sink(
                receiveCompletion: { [weak self] completion in
                    guard
                        let self,
                        self.sceneLoadGeneration == loadGeneration,
                        self.requestedSceneID == sceneID,
                        case let .failure(error) = completion
                    else { return }
                    self.fail(sceneID: sceneID, message: error.localizedDescription)
                },
                receiveValue: { [weak self] root, rewards in
                    guard
                        let self,
                        let arView = self.arView,
                        self.sceneLoadGeneration == loadGeneration,
                        self.requestedSceneID == sceneID
                    else { return }
                    Self.loadLog.notice("room.dependenciesReady seconds=\(Date().timeIntervalSince(self.loadStartedAt))")
                    self.loadingProgress = 0.72
                    let installationStarted = Date()
                    self.install(root: root, descriptor: descriptor, in: arView, bundle: bundle, rewards: rewards)
                    self.loadMeasurements["installCPUSeconds"] = Date().timeIntervalSince(installationStarted)
                    Self.loadLog.notice("room.installCPU seconds=\(Date().timeIntervalSince(installationStarted))")
                }
            )
    }

    func applyCameraPreset(_ preset: RealityCameraPreset) {
        requestedCameraPreset = preset
        transitionCamera(to: preset)
    }

    func prepareFloor10FallenCamera(reducedMotion: Bool) {
        guard requestedSceneID == .floor10ClosedOffice,
              requestedCameraPreset == .tutorial,
              let activeCameraName,
              let snapshot = resolvedCameraSnapshot(activeCameraName),
              let cameraEntity else { return }

        floor10OpeningCameraGeneration &+= 1
        cameraEntity.stopAllAnimations(recursive: false)
        let fallen = floor10OpeningTransform(
            from: snapshot,
            yaw: -0.12,
            pitch: 0.2,
            roll: -0.28,
            verticalOffset: reducedMotion ? -0.18 : -0.72,
            forwardOffset: -0.08
        )
        cameraEntity.setTransformMatrix(fallen.matrix, relativeTo: nil)
        scheduleBoardProjectionRefresh()
    }

    func restoreFloor10OpeningCamera() {
        floor10OpeningCameraGeneration &+= 1
        guard requestedSceneID == .floor10ClosedOffice,
              let activeCameraName,
              let snapshot = resolvedCameraSnapshot(activeCameraName),
              let cameraEntity else { return }
        cameraEntity.stopAllAnimations(recursive: false)
        cameraEntity.setTransformMatrix(snapshot.transformMatrix, relativeTo: nil)
        cameraEntity.camera = snapshot.camera
        scheduleBoardProjectionRefresh()
    }

    func playFloor10OpeningCamera(
        reducedMotion: Bool,
        onFocus: @escaping @MainActor (Floor10OpeningCameraFocus) -> Void
    ) async {
        guard requestedSceneID == .floor10ClosedOffice,
              requestedCameraPreset == .tutorial,
              let activeCameraName,
              let snapshot = resolvedCameraSnapshot(activeCameraName),
              let cameraEntity else { return }

        floor10OpeningCameraGeneration &+= 1
        let generation = floor10OpeningCameraGeneration
        let movementDuration = reducedMotion ? 0.01 : 0.72
        let holdDuration = reducedMotion ? 0.04 : 1.05

        @MainActor
        func move(
            focus: Floor10OpeningCameraFocus,
            yaw: Float = 0,
            pitch: Float = 0,
            roll: Float = 0,
            verticalOffset: Float = 0,
            forwardOffset: Float = 0
        ) async -> Bool {
            guard generation == floor10OpeningCameraGeneration,
                  !Task.isCancelled else { return false }
            onFocus(focus)
            let transform = floor10OpeningTransform(
                from: snapshot,
                yaw: yaw,
                pitch: pitch,
                roll: roll,
                verticalOffset: verticalOffset,
                forwardOffset: forwardOffset
            )
            cameraEntity.move(
                to: transform,
                relativeTo: nil,
                duration: movementDuration,
                timingFunction: .easeInOut
            )
            try? await Task.sleep(for: .seconds(movementDuration + holdDuration))
            return generation == floor10OpeningCameraGeneration && !Task.isCancelled
        }

        guard await move(focus: .rising) else { return }
        guard await move(focus: .trainingTarget, yaw: -0.34, pitch: -0.04) else { return }
        guard await move(focus: .surroundingDesk(1), yaw: 0.28, pitch: 0.05) else { return }
        guard await move(focus: .surroundingDesk(2), yaw: -0.08, pitch: 0.1) else { return }
        guard await move(focus: .damagedRoom, yaw: 0.16, pitch: -0.14) else { return }
        guard await move(focus: .lockedDoor, yaw: 0.02, forwardOffset: 0.34) else { return }
        guard await move(focus: .settled) else { return }

        cameraEntity.stopAllAnimations(recursive: false)
        cameraEntity.setTransformMatrix(snapshot.transformMatrix, relativeTo: nil)
        cameraEntity.camera = snapshot.camera
        scheduleBoardProjectionRefresh()
    }

    func setBattleCameraInteractionEnabled(_ isEnabled: Bool) {
        guard isBattleCameraInteractionEnabled != isEnabled else { return }
        isBattleCameraInteractionEnabled = isEnabled
        if !isEnabled {
            resetBattleCamera(animated: false)
        }
    }

    func setLimitedCameraInteractionEnabled(_ isEnabled: Bool) {
        setBattleCameraInteractionEnabled(isEnabled)
    }

    func setEnemyPreviewVisible(_ isVisible: Bool) {
        cancelEnemyPreviewReveal(restoreActor: true)
        requestedEnemyPreviewVisibility = isVisible && !actorMotion.isDefeated
        registry.setEnabled(requestedEnemyPreviewVisibility, for: .enemyActor)
    }

    func revealEnemyPreview(reducedMotion: Bool) {
        requestedEnemyPreviewVisibility = true
        cancelEnemyPreviewReveal(restoreActor: true)

        guard let actor = registry.entity(for: .enemyActor) else {
            registry.setEnabled(true, for: .enemyActor)
            return
        }
        guard !reducedMotion else {
            actor.components.set(OpacityComponent(opacity: 1))
            registry.setEnabled(true, for: .enemyActor)
            return
        }

        enemyPreviewRevealGeneration &+= 1
        let generation = enemyPreviewRevealGeneration
        let finalTransform = actor.transform
        revealingEnemyPreviewActor = actor
        enemyPreviewFinalTransform = finalTransform
        var concealedTransform = finalTransform
        concealedTransform.scale *= 0.96

        actor.stopAllAnimations(recursive: false)
        actor.transform = concealedTransform
        actor.components.set(OpacityComponent(opacity: 0))
        registry.setEnabled(true, for: .enemyActor)
        actor.move(
            to: finalTransform,
            relativeTo: actor.parent,
            duration: 0.72,
            timingFunction: .easeInOut
        )

        let opacitySteps: [Float]
        let stepDuration: Duration
        if requestedSceneID == .floor08ResidueIsolation {
            // 잔류체는 신호가 끊겼다 이어지듯 잠깐 흔들린 뒤 응집된다.
            opacitySteps = [0.08, 0.2, 0.11, 0.34, 0.28, 0.52, 0.68, 0.84, 1]
            stepDuration = .milliseconds(72)
        } else {
            opacitySteps = [0.08, 0.18, 0.31, 0.46, 0.62, 0.78, 0.91, 1]
            stepDuration = .milliseconds(82)
        }

        enemyPreviewRevealTask = Task { @MainActor [weak self, weak actor] in
            guard let self, let actor else { return }
            for opacity in opacitySteps {
                do {
                    try await Task.sleep(for: stepDuration)
                } catch {
                    return
                }
                guard generation == self.enemyPreviewRevealGeneration else { return }
                actor.components.set(OpacityComponent(opacity: opacity))
            }
            guard generation == self.enemyPreviewRevealGeneration else { return }
            actor.transform = finalTransform
            self.revealingEnemyPreviewActor = nil
            self.enemyPreviewFinalTransform = nil
            self.enemyPreviewRevealTask = nil
        }
    }

    func centerAndLockEntranceCamera(
        previewYaw: Float,
        reducedMotion: Bool,
        completion: @escaping @MainActor () -> Void
    ) {
        isBattleCameraInteractionEnabled = false
        cancelBattleCameraImpact(restoreCamera: false)
        clearBattleCameraAdjustmentState()

        guard [.main, .battle, .tutorial].contains(requestedCameraPreset),
              let activeCameraName,
              let snapshot = resolvedCameraSnapshot(activeCameraName),
              let cameraEntity else {
            completion()
            return
        }

        let targetMatrix = adjustedBattleCameraMatrix(
            from: snapshot,
            transientYaw: previewYaw
        )
        cameraEntity.stopAllAnimations(recursive: false)
        cameraEntity.camera = snapshot.camera

        if reducedMotion {
            cameraEntity.setTransformMatrix(targetMatrix, relativeTo: nil)
        } else {
            cameraEntity.move(
                to: Transform(matrix: targetMatrix),
                relativeTo: nil,
                duration: 0.28,
                timingFunction: .easeInOut
            )
        }
        isBattleCameraAdjusted = abs(previewYaw) > 0.001
        scheduleBoardProjectionRefresh()

        guard !reducedMotion else {
            completion()
            return
        }

        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(280))
            completion()
        }
    }

    /// The tour owns a separate controller. It shares the room, quality and lighting
    /// pipeline with the game and only updates its own perspective camera.
    func startFloorSevenTour(
        room: FloorSevenTourRoom,
        nextPose: @escaping (TimeInterval) -> FloorSevenTourMovement
    ) -> (any Cancellable)? {
        guard isReady(sceneID: room.sceneID, cameraPreset: .main),
              let arView, let cameraEntity, let sceneAnchor else { return nil }
        setEnemyPreviewVisible(false)
        setActorMotionSuspended(true)
        cameraEntity.stopAllAnimations(recursive: false)
        cameraEntity.camera = PerspectiveCameraComponent(
            near: 0.04, far: 55, fieldOfViewInDegrees: 64, fieldOfViewOrientation: .vertical
        )

        // Back the authored floor, walls, ceiling and closed passage with an opaque
        // inward-facing shell. The visitor stays inside the original room mesh.
        if sceneAnchor.findEntity(named: "TourOuterShell") == nil {
            var backing = UnlitMaterial(color: UIColor(white: 0.075, alpha: 1))
            backing.faceCulling = .front
            let size: SIMD3<Float> = room == .boss ? [25.04, 13.04, 29.04] : [22.96, 6.82, 25.90]
            let shell = ModelEntity(mesh: .generateBox(size: size), materials: [backing])
            shell.name = "TourOuterShell"
            shell.position = room == .boss ? [0, 6, -5] : [0, 2.86, -3.40]
            sceneAnchor.addChild(shell)
        }

        func apply(_ pose: FloorSevenTourMovement) {
            cameraEntity.position = [pose.position.x, FloorSevenTourMovement.eyeHeight, -pose.position.y]
            cameraEntity.orientation = simd_quatf(angle: -pose.yaw, axis: [0, 1, 0])
                * simd_quatf(angle: pose.pitch, axis: [1, 0, 0])
        }
        var lastPose = nextPose(0)
        apply(lastPose)
        return arView.scene.subscribe(to: SceneEvents.Update.self) { event in
            let pose = nextPose(event.deltaTime)
            if pose != lastPose {
                apply(pose)
                lastPose = pose
            }
        }
    }

    #if DEBUG
    /// Produces actual camera and render evidence from the installed tour without
    /// writing game progress. Magenta behind the enclosed room makes voids visible.
    func captureFloorSevenTourSweep(room: FloorSevenTourRoom, setPose: (FloorSevenTourMovement) -> Void) async {
        guard let arView, let cameraEntity else { return }
        let directory = URL.documentsDirectory.appending(path: room == .boss ? "TourQA-boss" : "TourQA")
        var samples: [[String: Any]] = []
        let background = arView.environment.background
        arView.environment.background = .color(.magenta)
        defer { arView.environment.background = background }
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            for name in ["spawn", "left", "right", "back", "door", "diagonal", "pitch-up", "pitch-down"] {
                let pose = FloorSevenTourMovement.preview(name, room: room)
                setPose(pose)
                try await Task.sleep(for: .milliseconds(600))
                let data: Data? = await withCheckedContinuation { continuation in
                    arView.snapshot(saveToHDR: false) {
                        continuation.resume(returning: $0?.jpegData(compressionQuality: 0.88))
                    }
                }
                try Task.checkCancellation()
                guard let data else { throw CocoaError(.fileWriteUnknown) }
                try data.write(to: directory.appending(path: name + ".jpg"), options: .atomic)
                let position = cameraEntity.position(relativeTo: nil)
                let rotation = cameraEntity.orientation(relativeTo: nil)
                let direction = rotation.act(SIMD3<Float>(0, 0, -1))
                let expectedForward = SIMD3<Float>(sin(pose.yaw) * cos(pose.pitch),
                                                   sin(pose.pitch), -cos(pose.yaw) * cos(pose.pitch))
                let expectedPosition = SIMD3<Float>(pose.position.x, FloorSevenTourMovement.eyeHeight, -pose.position.y)
                samples.append(["view": name, "room": room.rawValue, "scene": room.sceneID.rawValue, "cameraXYZ": [position.x, position.y, position.z],
                                "directionXYZ": [direction.x, direction.y, direction.z],
                                "positionErrorMetres": simd_distance(position, expectedPosition),
                                "directionError": simd_distance(direction, expectedForward),
                                "insideWalkableArea": FloorSevenTourMovement.canStand(at: [position.x, -position.z], in: room)])
            }
            try JSONSerialization.data(withJSONObject: samples, options: [.prettyPrinted, .sortedKeys])
                .write(to: directory.appending(path: "result.json"), options: .atomic)
        } catch {
            if !Task.isCancelled {
                try? Data(error.localizedDescription.utf8).write(to: directory.appending(path: "error.txt"))
            }
        }
    }
    #endif

    func beginBattleCameraLook() {
        guard canAdjustBattleCamera else { return }
        noteInteractiveWork()
        cancelBattleCameraImpact(restoreCamera: true)
        battleCameraLookStartYaw = battleCameraYaw
        battleCameraLookStartPitch = battleCameraPitch
    }

    func updateBattleCameraLook(
        translation: CGSize,
        viewportSize: CGSize,
        configuration: BattleCameraInteractionConfiguration = .standard
    ) {
        guard canAdjustBattleCamera,
              viewportSize.width > 0,
              viewportSize.height > 0 else { return }

        noteInteractiveWork()
        let horizontalProgress = Float(translation.width / viewportSize.width)
        let verticalProgress = Float(translation.height / viewportSize.height)
        let horizontalSweep = configuration.yawRadiansPerViewport
        let verticalSweep = configuration.pitchRadiansPerViewport

        // 손가락 이동과 시선 이동은 반대 방향이다. 오른쪽으로 끌면 왼쪽을 본다.
        battleCameraYaw = clamp(
            battleCameraLookStartYaw + (horizontalProgress * horizontalSweep),
            minimum: -configuration.maximumYaw,
            maximum: configuration.maximumYaw
        )
        battleCameraPitch = clamp(
            battleCameraLookStartPitch + (verticalProgress * verticalSweep),
            minimum: -configuration.maximumDownwardPitch,
            maximum: configuration.maximumUpwardPitch
        )
        applyBattleCameraTransform()
    }

    func beginBattleCameraZoom() {
        guard canAdjustBattleCamera else { return }
        noteInteractiveWork()
        cancelBattleCameraImpact(restoreCamera: true)
        battleCameraZoomStartFieldOfViewScale = battleCameraFieldOfViewScale
    }

    func updateBattleCameraZoom(
        magnification: CGFloat,
        configuration: BattleCameraInteractionConfiguration = .standard
    ) {
        guard canAdjustBattleCamera, magnification > 0 else { return }
        noteInteractiveWork()
        battleCameraFieldOfViewScale = clamp(
            battleCameraZoomStartFieldOfViewScale / Float(magnification),
            minimum: configuration.minimumFieldOfViewScale,
            maximum: configuration.maximumFieldOfViewScale
        )
        applyBattleCameraTransform()
    }

    func resetBattleCamera(animated: Bool) {
        cancelBattleCameraImpact(restoreCamera: false)
        battleCameraYaw = 0
        battleCameraPitch = 0
        battleCameraFieldOfViewScale = 1
        battleCameraLookStartYaw = 0
        battleCameraLookStartPitch = 0
        battleCameraZoomStartFieldOfViewScale = 1
        isBattleCameraAdjusted = false

        guard !isBossRoomSweepActive,
              [.main, .battle, .tutorial].contains(requestedCameraPreset),
              let activeCameraName,
              let snapshot = resolvedCameraSnapshot(activeCameraName),
              let cameraEntity else { return }

        if animated {
            cameraEntity.move(
                to: Transform(matrix: snapshot.transformMatrix),
                relativeTo: nil,
                duration: 0.25,
                timingFunction: .easeInOut
            )
        } else {
            cameraEntity.stopAllAnimations(recursive: false)
            cameraEntity.setTransformMatrix(snapshot.transformMatrix, relativeTo: nil)
        }
        cameraEntity.camera = snapshot.camera
        scheduleBoardProjectionRefresh()
    }

    func playStrongAttackCameraImpact(
        guarded: Bool,
        reducedMotion: Bool,
        strong: Bool = true
    ) {
        guard !reducedMotion,
              canAdjustBattleCamera,
              let activeCameraName,
              let snapshot = resolvedCameraSnapshot(activeCameraName),
              let cameraEntity else { return }

        cancelBattleCameraImpact(restoreCamera: true)
        battleCameraImpactGeneration &+= 1
        let generation = battleCameraImpactGeneration
        let baseMatrix = adjustedBattleCameraMatrix(from: snapshot)
        let strength: Float = (guarded ? 0.25 : 1) * (strong ? 0.55 : 0.24)
        let keyframes: [(yawDegrees: Float, milliseconds: Int64)] = [
            (-6.5, 42),
            (7.5, 68),
            (-3.8, 72),
            (1.6, 78),
            (0, 90)
        ]

        battleCameraImpactTask = Task { @MainActor [weak self, weak cameraEntity] in
            guard let self, let cameraEntity else { return }
            for keyframe in keyframes {
                guard !Task.isCancelled,
                      generation == self.battleCameraImpactGeneration else { return }
                let yawOffset = keyframe.yawDegrees * (.pi / 180) * strength
                let impactMatrix = self.adjustedBattleCameraMatrix(
                    from: snapshot,
                    transientYaw: yawOffset
                )
                guard await self.animateBattleCamera(
                    cameraEntity,
                    to: Transform(matrix: impactMatrix),
                    duration: Double(keyframe.milliseconds) / 1_000,
                    easeIn: false
                ) else { return }
            }
            guard generation == self.battleCameraImpactGeneration else { return }
            cameraEntity.stopAllAnimations(recursive: false)
            cameraEntity.setTransformMatrix(baseMatrix, relativeTo: nil)
            self.battleCameraImpactTask = nil
            self.scheduleBoardProjectionRefresh()
        }
    }

    func playBattleDefeatCamera(reducedMotion: Bool) async {
        cancelBattleCameraImpact(restoreCamera: false)
        setBattleCameraInteractionEnabled(false)
        guard requestedCameraPreset == .battle,
              let activeCameraName,
              let snapshot = resolvedCameraSnapshot(activeCameraName),
              let cameraEntity else { return }

        cameraEntity.stopAllAnimations(recursive: false)
        cameraEntity.setTransformMatrix(snapshot.transformMatrix, relativeTo: nil)
        cameraEntity.camera = snapshot.camera
        clearBattleCameraAdjustmentState()

        let baseTransform = Transform(matrix: snapshot.transformMatrix)
        let settledTransform = battleDefeatCameraTransform(
            from: baseTransform,
            roll: .pi * 7 / 180,
            pitch: -.pi * 3 / 180,
            verticalDrop: 0.12
        )
        let fallenTransform = battleDefeatCameraTransform(
            from: baseTransform,
            roll: .pi * 38 / 180,
            pitch: -.pi * 9 / 180,
            verticalDrop: 0.68
        )

        if reducedMotion {
            cameraEntity.setTransformMatrix(fallenTransform.matrix, relativeTo: nil)
            return
        }

        guard await animateBattleCamera(cameraEntity, to: settledTransform,
                                        duration: 0.16, easeIn: true) else { return }
        _ = await animateBattleCamera(cameraEntity, to: fallenTransform,
                                     duration: 0.58, easeIn: true)
    }

    /// RealityKit's move animation keeps running under a SwiftUI cover. Advance
    /// the camera on the same active-time clock as the suspended combat actors.
    private func animateBattleCamera(
        _ camera: PerspectiveCamera,
        to target: Transform,
        duration: TimeInterval,
        easeIn: Bool,
        isSuspended: (() -> Bool)? = nil,
        isCurrent: () -> Bool = { true }
    ) async -> Bool {
        let origin = Transform(matrix: camera.transformMatrix(relativeTo: nil))
        let scene = requestedSceneID
        var playback = BossRoomSweepPlayback(duration: duration)
        var previousTick = ProcessInfo.processInfo.systemUptime
        while !Task.isCancelled, camera === cameraEntity, requestedSceneID == scene, isCurrent() {
            let now = ProcessInfo.processInfo.systemUptime
            let delta = now - previousTick
            previousTick = now
            let suspended = (isSuspended?() ?? actorMotionSuspended) || UIApplication.shared.applicationState != .active
            playback.advance(elapsed: delta, isSuspended: suspended)
            if !suspended {
                let fraction = Float(playback.elapsedTime / duration)
                let eased = easeIn ? fraction * fraction : fraction * fraction * (3 - 2 * fraction)
                let transform = Transform(
                    scale: simd_mix(origin.scale, target.scale, SIMD3(repeating: eased)),
                    rotation: simd_slerp(origin.rotation, target.rotation, eased),
                    translation: simd_mix(origin.translation, target.translation, SIMD3(repeating: eased))
                )
                camera.setTransformMatrix(transform.matrix, relativeTo: nil)
                if playback.isFinished { return true }
            }
            do { try await Task.sleep(for: .milliseconds(16)) }
            catch { return false }
        }
        return false
    }

    func playDescentSealRejectionCamera(reducedMotion: Bool) async {
        cancelDescentCameraEffect(restoreCamera: true)
        guard requestedCameraPreset == .descentInput,
              let activeCameraName,
              let snapshot = resolvedCameraSnapshot(activeCameraName),
              let cameraEntity else { return }

        descentCameraEffectGeneration &+= 1
        let generation = descentCameraEffectGeneration
        defer {
            if generation == descentCameraEffectGeneration {
                restoreDescentCamera(snapshot: snapshot, cameraEntity: cameraEntity)
            }
        }

        if reducedMotion {
            _ = await waitForDescentPresentation(
                milliseconds: 280,
                isSuspended: { self.bossRoomSweepSuspended || UIApplication.shared.applicationState != .active },
                isCurrent: { generation == self.descentCameraEffectGeneration }
            )
            return
        }

        let baseMatrix = snapshot.transformMatrix
        let keyframes: [(horizontalOffset: Float, milliseconds: Int64)] = [
            (-0.045, 48),
            (0.052, 66),
            (-0.028, 70),
            (0.013, 76),
            (0, 88)
        ]

        for keyframe in keyframes {
            guard !Task.isCancelled,
                  generation == descentCameraEffectGeneration else { return }
            let transform = Transform(matrix: descentRejectionCameraMatrix(
                from: baseMatrix,
                horizontalOffset: keyframe.horizontalOffset
            ))
            guard await animateBattleCamera(
                cameraEntity,
                to: transform,
                duration: Double(keyframe.milliseconds) / 1_000,
                easeIn: false,
                isSuspended: { self.bossRoomSweepSuspended },
                isCurrent: { generation == self.descentCameraEffectGeneration }
            ) else { return }
        }
    }

    func playDescentSealFailureCamera(reducedMotion: Bool) async {
        cancelDescentCameraEffect(restoreCamera: true)
        guard requestedCameraPreset == .descentInput,
              let activeCameraName,
              let snapshot = resolvedCameraSnapshot(activeCameraName),
              let cameraEntity else { return }

        descentCameraEffectGeneration &+= 1
        let generation = descentCameraEffectGeneration
        isDescentFailurePresentationActive = true
        let baseTransform = Transform(matrix: snapshot.transformMatrix)
        let bracedTransform = descentCameraTransform(
            from: baseTransform,
            roll: .pi * 4 / 180,
            pitch: -.pi * 1.5 / 180,
            verticalDrop: 0.05
        )
        let fallingTransform = descentCameraTransform(
            from: baseTransform,
            roll: .pi * 20 / 180,
            pitch: -.pi * 6 / 180,
            verticalDrop: 0.44
        )
        let impactTransform = descentCameraTransform(
            from: baseTransform,
            roll: .pi * 34 / 180,
            pitch: -.pi * 11 / 180,
            verticalDrop: 0.74
        )
        let groundedTransform = descentCameraTransform(
            from: baseTransform,
            roll: .pi * 31 / 180,
            pitch: -.pi * 9.5 / 180,
            verticalDrop: 0.69
        )

        cameraEntity.stopAllAnimations(recursive: false)
        cameraEntity.camera = snapshot.camera

        if reducedMotion {
            guard await waitForDescentPresentation(
                milliseconds: 0,
                isSuspended: { self.bossRoomSweepSuspended || UIApplication.shared.applicationState != .active },
                isCurrent: { generation == self.descentCameraEffectGeneration }
            ) else { return }
            cameraEntity.setTransformMatrix(groundedTransform.matrix, relativeTo: nil)
            _ = await waitForDescentPresentation(
                milliseconds: 650,
                isSuspended: { self.bossRoomSweepSuspended || UIApplication.shared.applicationState != .active },
                isCurrent: { generation == self.descentCameraEffectGeneration }
            )
            return
        }

        let stages: [(transform: Transform, duration: TimeInterval, easeIn: Bool)] = [
            (bracedTransform, 0.24, true),
            (fallingTransform, 0.86, true),
            (impactTransform, 0.34, true),
            (groundedTransform, 0.22, false)
        ]
        for stage in stages {
            guard await animateBattleCamera(
                cameraEntity,
                to: stage.transform,
                duration: stage.duration,
                easeIn: stage.easeIn,
                isSuspended: { self.bossRoomSweepSuspended },
                isCurrent: { generation == self.descentCameraEffectGeneration }
            ) else { return }
        }
        _ = await waitForDescentPresentation(
            milliseconds: 700,
            isSuspended: { self.bossRoomSweepSuspended || UIApplication.shared.applicationState != .active },
            isCurrent: { generation == self.descentCameraEffectGeneration }
        )
    }

    func resetDescentCamera() {
        cancelDescentCameraEffect(restoreCamera: true)
    }

    private func transitionCamera(to preset: RealityCameraPreset) {
        // SwiftUI keeps synchronizing its scene preset while the cinematic owns the camera.
        guard !isBossRoomSweepActive else { return }
        guard
            let descriptor = registry.descriptor,
            let cameraName = descriptor.cameraName(for: preset)
        else { return }
        guard cameraName != pendingCameraName else { return }
        guard cameraName != activeCameraName || activeUsesBattleFraming != (preset == .battle) else {
            if pendingCameraName != nil || isCameraTransitioning {
                cancelCameraTransition()
            }
            return
        }

        cancelBattleCameraImpact(restoreCamera: false)
        cancelDescentCameraEffect(restoreCamera: false)
        cameraTransitionTask?.cancel()
        cameraTransitionGeneration &+= 1
        let transitionGeneration = cameraTransitionGeneration
        pendingCameraName = cameraName
        isCameraTransitioning = true
        cameraTransitionTask = Task { @MainActor [weak self] in
            guard let self else { return }
            cameraFadeOpacity = 1
            do {
                try await Task.sleep(for: .milliseconds(180))
            } catch {
                return
            }
            guard cameraTransitionGeneration == transitionGeneration,
                  pendingCameraName == cameraName else { return }
            applyCamera(named: cameraName)
            guard cameraTransitionGeneration == transitionGeneration else { return }
            pendingCameraName = nil
            cameraFadeOpacity = 0
            isCameraTransitioning = false
            cameraTransitionTask = nil
        }
    }

    private func cancelCameraTransition() {
        cameraTransitionGeneration &+= 1
        cameraTransitionTask?.cancel()
        cameraTransitionTask = nil
        pendingCameraName = nil
        cameraFadeOpacity = 0
        isCameraTransitioning = false
    }

    func isReady(sceneID: FloorSceneID, cameraPreset: RealityCameraPreset) -> Bool {
        guard
            loadState == .ready(sceneID),
            registry.descriptor?.sceneID == sceneID,
            let expectedCameraName = registry.descriptor?.cameraName(for: cameraPreset)
        else { return false }
        return activeCameraName == expectedCameraName && !isCameraTransitioning
    }

    private func applyCamera(named cameraName: String) {
        guard !isBossRoomSweepActive else { return }
        guard
            let snapshot = resolvedCameraSnapshot(cameraName),
            let cameraEntity
        else { return }

        cameraEntity.setTransformMatrix(
            snapshot.transformMatrix,
            relativeTo: nil
        )
        cameraEntity.camera = snapshot.camera
        activeCameraName = cameraName
        activeUsesBattleFraming = requestedCameraPreset == .battle
        clearBattleCameraAdjustmentState()
        scheduleBoardProjectionRefresh()
    }

    private var canAdjustBattleCamera: Bool {
        isBattleCameraInteractionEnabled
            && [.main, .battle, .tutorial].contains(requestedCameraPreset)
            && !isCameraTransitioning
            && activeCameraName != nil
            && cameraEntity != nil
    }

    private func applyBattleCameraTransform() {
        guard canAdjustBattleCamera,
              let activeCameraName,
              let snapshot = resolvedCameraSnapshot(activeCameraName),
              let cameraEntity else { return }

        let adjustedMatrix = adjustedBattleCameraMatrix(from: snapshot)
        var adjustedCamera = snapshot.camera
        adjustedCamera.fieldOfViewInDegrees = snapshot.camera.fieldOfViewInDegrees
            * battleCameraFieldOfViewScale

        cameraEntity.stopAllAnimations(recursive: false)
        cameraEntity.setTransformMatrix(adjustedMatrix, relativeTo: nil)
        cameraEntity.camera = adjustedCamera
        isBattleCameraAdjusted = abs(battleCameraYaw) > 0.001
            || abs(battleCameraPitch) > 0.001
            || abs(battleCameraFieldOfViewScale - 1) > 0.001
        scheduleBoardProjectionRefresh()
    }

    private func adjustedBattleCameraMatrix(
        from snapshot: AuthoredCameraSnapshot,
        transientYaw: Float = 0
    ) -> simd_float4x4 {
        let baseMatrix = snapshot.transformMatrix
        let worldUp = SIMD3<Float>(0, 1, 0)
        let yawRotation = simd_quatf(
            angle: battleCameraYaw + transientYaw,
            axis: worldUp
        )
        let baseRight = normalizedAxis(
            baseMatrix.columns.0,
            fallback: SIMD3<Float>(1, 0, 0)
        )
        let pitchAxis = yawRotation.act(baseRight)
        let pitchRotation = simd_quatf(angle: battleCameraPitch, axis: pitchAxis)
        let lookRotation = pitchRotation * yawRotation

        // Keep the resolved battle viewpoint fixed and rotate only the viewing axes.
        var adjustedMatrix = baseMatrix
        for columnIndex in 0..<3 {
            let column = baseMatrix[columnIndex]
            let axis = SIMD3<Float>(column.x, column.y, column.z)
            let adjustedAxis = lookRotation.act(axis)
            adjustedMatrix[columnIndex] = SIMD4<Float>(adjustedAxis, column.w)
        }

        return adjustedMatrix
    }

    private func floor10OpeningTransform(
        from snapshot: AuthoredCameraSnapshot,
        yaw: Float,
        pitch: Float,
        roll: Float,
        verticalOffset: Float,
        forwardOffset: Float
    ) -> Transform {
        var transform = Transform(matrix: snapshot.transformMatrix)
        let yawRotation = simd_quatf(angle: yaw, axis: SIMD3<Float>(0, 1, 0))
        let pitchRotation = simd_quatf(angle: pitch, axis: SIMD3<Float>(1, 0, 0))
        let rollRotation = simd_quatf(angle: roll, axis: SIMD3<Float>(0, 0, 1))
        transform.rotation = transform.rotation * yawRotation * pitchRotation * rollRotation

        let forward = -normalizedAxis(
            snapshot.transformMatrix.columns.2,
            fallback: SIMD3<Float>(0, 0, -1)
        )
        transform.translation += forward * forwardOffset
        transform.translation.y += verticalOffset
        return transform
    }

    private func cancelBattleCameraImpact(restoreCamera: Bool) {
        guard battleCameraImpactTask != nil else { return }
        battleCameraImpactTask?.cancel()
        battleCameraImpactTask = nil
        battleCameraImpactGeneration &+= 1
        if restoreCamera {
            applyBattleCameraTransform()
        }
    }

    private func normalizedAxis(
        _ column: SIMD4<Float>,
        fallback: SIMD3<Float>
    ) -> SIMD3<Float> {
        let axis = SIMD3<Float>(column.x, column.y, column.z)
        let length = simd_length(axis)
        return length > 0.0001 ? axis / length : fallback
    }

    private func battleDefeatCameraTransform(
        from baseTransform: Transform,
        roll: Float,
        pitch: Float,
        verticalDrop: Float
    ) -> Transform {
        var transform = baseTransform
        let rollRotation = simd_quatf(
            angle: roll,
            axis: SIMD3<Float>(0, 0, 1)
        )
        let pitchRotation = simd_quatf(
            angle: pitch,
            axis: SIMD3<Float>(1, 0, 0)
        )
        transform.rotation = baseTransform.rotation * rollRotation * pitchRotation
        transform.translation.y -= verticalDrop
        return transform
    }

    private func descentCameraTransform(
        from baseTransform: Transform,
        roll: Float,
        pitch: Float,
        verticalDrop: Float
    ) -> Transform {
        var transform = baseTransform
        let rollRotation = simd_quatf(angle: roll, axis: SIMD3<Float>(0, 0, 1))
        let pitchRotation = simd_quatf(angle: pitch, axis: SIMD3<Float>(1, 0, 0))
        transform.rotation = baseTransform.rotation * rollRotation * pitchRotation
        transform.translation.y -= verticalDrop
        return transform
    }

    private func descentRejectionCameraMatrix(
        from baseMatrix: simd_float4x4,
        horizontalOffset: Float
    ) -> simd_float4x4 {
        let cameraRight = normalizedAxis(
            baseMatrix.columns.0,
            fallback: SIMD3<Float>(1, 0, 0)
        )
        var matrix = baseMatrix
        let translatedPosition = SIMD3<Float>(
            baseMatrix.columns.3.x,
            baseMatrix.columns.3.y,
            baseMatrix.columns.3.z
        ) + cameraRight * horizontalOffset
        matrix.columns.3 = SIMD4<Float>(translatedPosition, baseMatrix.columns.3.w)
        return matrix
    }

    private func cancelDescentCameraEffect(restoreCamera: Bool) {
        descentCameraEffectGeneration &+= 1
        isDescentFailurePresentationActive = false
        guard restoreCamera,
              requestedCameraPreset == .descentInput,
              let activeCameraName,
              let snapshot = resolvedCameraSnapshot(activeCameraName),
              let cameraEntity else { return }
        restoreDescentCamera(snapshot: snapshot, cameraEntity: cameraEntity)
    }

    private func restoreDescentCamera(
        snapshot: AuthoredCameraSnapshot,
        cameraEntity: PerspectiveCamera
    ) {
        cameraEntity.stopAllAnimations(recursive: false)
        cameraEntity.setTransformMatrix(snapshot.transformMatrix, relativeTo: nil)
        cameraEntity.camera = snapshot.camera
        scheduleBoardProjectionRefresh()
    }

    private func clamp(_ value: Float, minimum: Float, maximum: Float) -> Float {
        min(max(value, minimum), maximum)
    }

    private func clearBattleCameraAdjustmentState() {
        battleCameraYaw = 0
        battleCameraPitch = 0
        battleCameraFieldOfViewScale = 1
        battleCameraLookStartYaw = 0
        battleCameraLookStartPitch = 0
        battleCameraZoomStartFieldOfViewScale = 1
        isBattleCameraAdjusted = false
    }

    private func perspectiveCamera(in entity: Entity) -> PerspectiveCamera? {
        if let camera = entity as? PerspectiveCamera {
            return camera
        }
        for child in entity.children {
            if let camera = perspectiveCamera(in: child) {
                return camera
            }
        }
        return nil
    }

    func setErasureZones(_ zones: [ErasureZone]) {
        requestedErasureZones = zones
        guard let board = registry.entity(for: .magicInputBoard) else { return }
        erasureZoneRenderer.render(zones: zones, on: board)
    }

    func prepareExpansionActor() {
        actorMotion.prepareEncounter()
    }

    func setActorMotionSuspended(_ suspended: Bool) {
        actorMotionSuspended = suspended
        actorMotion.setSuspended(suspended)
        combatVFXRenderer.setIntentEffectsSuspended(suspended)
        combatStatusRenderer.setSuspended(suspended)
    }

    func playExpansionActorMotion(_ name: String) {
        actorMotion.play(name)
    }

    func setEnemyIdleMotion(reducedMotion: Bool) {
        actorMotion.setReducedMotion(reducedMotion)
        requestedReducedMotion = reducedMotion
        observatoryAmbientMotion.setReducedMotion(reducedMotion)
    }

    func presentCombat(
        events: [DemoSessionEvent],
        battleState: BattleState?,
        reducedMotion: Bool,
        enemyActionPresentation: EnemyActionPresentation? = nil,
        onProjectileLaunch: (() -> Void)? = nil,
        onProjectileImpact: (() -> Void)? = nil
    ) {
        combatVFXRenderer.onProjectileImpact = { [weak self] in
            self?.actorMotion.reactToProjectileImpact()
            onProjectileImpact?()
        }
        var didPlayLaunch = false
        combatVFXRenderer.onProjectileLaunch = {
            guard !didPlayLaunch else { return }
            didPlayLaunch = true
            onProjectileLaunch?()
        }
        requestedBattleState = battleState
        requestedReducedMotion = reducedMotion
        actorMotion.setReducedMotion(reducedMotion)
        actorMotion.present(events, state: battleState, enemyActionPresentation: enemyActionPresentation)
        observatoryAmbientMotion.setReducedMotion(reducedMotion)
        let cues = RealityCombatPresentationMapper.cues(for: events, battleState: battleState)
        guard registry.root != nil else {
            pendingCombatCues.append(contentsOf: cues)
            return
        }
        combatStatusRenderer.present(battleState, registry: registry, reducedMotion: reducedMotion)
        combatVFXRenderer.present(
            cues,
            registry: registry,
            reducedMotion: reducedMotion
        )
        combatVFXRenderer.presentEnemyAction(events, state: battleState, reducedMotion: reducedMotion,
                                            enemyActionPresentation: enemyActionPresentation)
    }

    func synchronizeCombatState(_ battleState: BattleState?, reducedMotion: Bool) {
        prefetchEncounterActive = battleState.map { $0.phase != .victory && $0.phase != .defeat } ?? false
        actorMotion.setReducedMotion(reducedMotion)
        if battleState?.phase == .victory {
            actorMotion.play("death")
        } else if battleState != nil {
            actorMotion.prepareEncounter()
        }
        requestedBattleState = battleState
        requestedReducedMotion = reducedMotion
        observatoryAmbientMotion.setReducedMotion(reducedMotion)
        combatStatusRenderer.present(battleState, registry: registry, reducedMotion: reducedMotion)
        guard let battleState, registry.root != nil else { return }
        combatVFXRenderer.present(
            RealityCombatPresentationMapper.cues(for: [], battleState: battleState),
            registry: registry,
            reducedMotion: reducedMotion
        )
    }

    func setDescentPresentation(
        _ state: RealityDescentPresentationState,
        reducedMotion: Bool
    ) {
        requestedDescentState = state
        requestedReducedMotion = reducedMotion
        progressionVFXRenderer.presentDescent(
            state,
            registry: registry,
            reducedMotion: reducedMotion
        )
    }

    func prepareMiddleDoorPreview(floorNumber: Int) {
        guard let sceneID = requestedSceneID else { return }
        progressionVFXRenderer.prepareMiddleDoorPreview(sceneID: sceneID)
    }

    func waitForDescentDoorOpening() async -> Bool {
        await progressionVFXRenderer.waitForDoorOpening()
    }

    func setDescentOpeningSuspended(_ suspended: Bool) {
        progressionVFXRenderer.setDoorOpeningSuspended(suspended)
    }

    func setRewardPresentationSuspended(_ suspended: Bool) {
        isRewardPresentationSuspended = suspended
        progressionVFXRenderer.setRewardPresentationSuspended(suspended)
    }

    func setRewardPresentation(
        _ state: RealityRewardPresentationState,
        reducedMotion: Bool
    ) {
        rewardAppearanceStartTask?.cancel()
        rewardAppearanceStartTask = nil
        requestedRewardState = state
        requestedReducedMotion = reducedMotion
        if state == .inactive || state == .appearing { isRewardAppearanceComplete = false }
        if let sceneID = requestedSceneID,
           ([.floor09ArchiveRedesign, .floor08AdministratorObservatory].contains(sceneID) || sceneID.isExpansion), state == .appearing {
            // Wait for loading and camera travel; otherwise the rise occurs off-screen.
            rewardAppearanceStartTask = Task { @MainActor [weak self] in
                guard let self else { return }
                while !Task.isCancelled {
                    guard self.requestedRewardState == .appearing else { return }
                    if case .failed = self.loadState { return }
                    if case .ready(let readyScene) = self.loadState, readyScene == sceneID,
                       !self.isRewardPresentationSuspended,
                       UIApplication.shared.applicationState == .active,
                       self.isReady(sceneID: sceneID, cameraPreset: .rewardSelection) {
                        self.progressionVFXRenderer.presentReward(.appearing, registry: self.registry, reducedMotion: reducedMotion)
                        return
                    }
                    do { try await Task.sleep(for: .milliseconds(30)) } catch { return }
                }
            }
            return
        }
        progressionVFXRenderer.presentReward(
            state,
            registry: registry,
            reducedMotion: reducedMotion
        )
    }

    func waitForRewardAppearance() async -> Bool {
        while !Task.isCancelled {
            if isRewardAppearanceComplete { return true }
            if case .failed = loadState { return false }
            do { try await Task.sleep(for: .milliseconds(30)) } catch { return false }
        }
        return false
    }

    func resetProgressionPresentation(reducedMotion: Bool) {
        setDescentPresentation(.inactive, reducedMotion: reducedMotion)
        setRewardPresentation(.inactive, reducedMotion: reducedMotion)
    }

    func normalizedMagicBoardPoint(for screenPoint: CGPoint) -> NormalizedPoint? {
        projectedMagicBoard?.normalizedPoint(for: screenPoint)
    }

    func unload() {
        cancelBossRoomSweep(restoreCamera: false)
        PreparedRealityAssets.shared.stopSpeculativeWork()
        actorMotion.reset()
        finalRewardTemplates.removeAll()
        finalRewardModelTransforms.removeAll()
        observatoryAmbientMotion.reset()
        environmentTask?.cancel()
        environmentTask = nil
        arView?.environment.lighting.resource = nil
        arView?.environment.lighting.intensityExponent = 0
        rewardAppearanceStartTask?.cancel()
        rewardAppearanceStartTask = nil
        isRewardAppearanceComplete = false
        sceneLoadGeneration &+= 1
        floor10OpeningCameraGeneration &+= 1
        loadCancellable?.cancel()
        loadCancellable = nil
        actorLoadCancellable?.cancel()
        actorLoadCancellable = nil
        cancelEnemyPreviewReveal(restoreActor: false)
        cancelBattleCameraImpact(restoreCamera: false)
        cancelDescentCameraEffect(restoreCamera: false)
        cancelCameraTransition()
        if let sceneAnchor, let arView {
            arView.scene.removeAnchor(sceneAnchor)
        }
        sceneAnchor = nil
        cameraEntity = nil
        activeCameraName = nil
        authoredCameraSnapshots = [:]
        isBattleCameraInteractionEnabled = false
        clearBattleCameraAdjustmentState()
        registry.reset()
        missingEntityRoles = []
        projectedMagicBoard = nil
        projectedEnemyIntentFrame = nil
        projectedInvestigationAnchors = [:]
        investigationAnchorEntities = [:]
        isProjectionRefreshScheduled = false
        combatVFXRenderer.reset()
        combatStatusRenderer.reset()
        progressionVFXRenderer.reset()
        requestedSceneID = nil
        requestedCameraPreset = .main
        requestedErasureZones = []
        requestedBattleState = nil
        requestedReducedMotion = false
        requestedDescentState = .inactive
        requestedRewardState = .inactive
        pendingCombatCues.removeAll()
        loadingProgress = 0
        loadState = .idle
    }

    private func install(
        root: Entity,
        descriptor: RealitySceneDescriptor,
        in arView: ARView,
        bundle: Bundle,
        rewards: [URL: Entity]
    ) {
        let anchor = AnchorEntity(world: .zero)
        anchor.name = "DA_RUNTIME_SCENE_ANCHOR"
        // These room exports have an identity default prim, authored in meters/Z-up.
        // Entity.load adds a 0.01 scale without converting the scene's up axis.
        // Normalize that import wrapper before capturing world-space cameras. This
        // also gives physical lights and camera animation offsets meter distances.
        root.transform = Transform(
            scale: SIMD3<Float>(repeating: 1),
            rotation: simd_quatf(angle: -.pi / 2, axis: SIMD3<Float>(1, 0, 0)),
            translation: .zero
        )
        anchor.addChild(root)

        authoredCameraSnapshots = captureAuthoredCameras(in: root, descriptor: descriptor)
        removeAuthoredCameras(from: root)
        loadingProgress = 0.82

        let camera = PerspectiveCamera()
        camera.name = "DA_RUNTIME_CAMERA"
        anchor.addChild(camera)
        arView.scene.addAnchor(anchor)

        sceneAnchor = anchor
        cameraEntity = camera
        combatVFXRenderer.cameraEntity = camera
        registry.rebuild(root: root, descriptor: descriptor)
        combatVFXRenderer.effects.install(descriptor: descriptor, resources: rewards, bundle: bundle)
        combatStatusRenderer.effects = combatVFXRenderer.effects
        if descriptor.sceneID.isExpansion, descriptor.entityNames[.rewardStand] != nil {
            do { try installExpansionRewards(bundle: bundle, resources: rewards) }
            catch { fail(sceneID: descriptor.sceneID, message: error.localizedDescription); return }
        }
        if descriptor.sceneID == .floor08AdministratorObservatory {
            // Remove the added flat optical discs, keeping the textured sensor pods.
            for entity in Self.observatoryOpticalDiscs(in: root) {
                entity.removeFromParent()
            }
            observatoryAmbientMotion.install(in: root, view: arView)
            observatoryAmbientMotion.setReducedMotion(requestedReducedMotion)
        }
        if descriptor.sceneID == .floor09ArchiveRedesign {
            installFloor9Lighting(in: root)
        } else {
            installPortableRoomLighting(in: root, descriptor: descriptor)
        }
        applyFloor9ShadowQuality()
        installRoomEnvironment(bundle: bundle, sceneID: descriptor.sceneID)
        installInvestigationAnchors(
            in: root,
            sceneAnchor: anchor,
            descriptor: descriptor
        )
        loadingProgress = 0.9
        registry.setDoorOpen(false)
        // The authored entities are the inactive barrier pylons. They remain
        // visible while the renderer adds and removes the active energy shell.
        registry.setEnabled(true, for: .generalShield)
        registry.setEnabled(true, for: .absoluteShield)
        progressionVFXRenderer.onRewardAppearanceCompleted = { [weak self] in
            self?.isRewardAppearanceComplete = true
        }
        progressionVFXRenderer.attach(to: registry, bundle: bundle)
        if let error = progressionVFXRenderer.rewardMotionError {
            fail(sceneID: descriptor.sceneID, message: error)
            return
        }
        if let cameraName = descriptor.cameraName(for: requestedCameraPreset) {
            applyCamera(named: cameraName)
        }

        // Investigation becomes usable without waiting for the hidden boss.
        let isBackgroundActor = descriptor.sceneID == .floor09ArchiveRedesign
            && !requestedEnemyPreviewVisibility
        if isBackgroundActor { completeInstallation(descriptor: descriptor) }
        guard let actor = descriptor.actor else {
            completeInstallation(descriptor: descriptor)
            return
        }
        guard let spawn = registry.entity(for: .enemySpawn) else {
            fail(sceneID: descriptor.sceneID, message: "보스 배치 지점을 찾을 수 없습니다.")
            return
        }
        guard let actorURL = bundle.url(
            forResource: graphicsQuality != .high
                ? actor.resourceName + "_" + graphicsQuality.rawValue : actor.resourceName,
            withExtension: "usdc",
            subdirectory: actor.resourceSubdirectory
        ) else {
            fail(sceneID: descriptor.sceneID, message: "보스 모델을 찾을 수 없습니다: \(actor.resourceName).usdc")
            return
        }

        if !isBackgroundActor { loadingProgress = 0.88 }
        actorStartedAt = Date()
        Self.loadLog.notice("actor.begin background=\(isBackgroundActor)")
        let actorLoadGeneration = sceneLoadGeneration
        actorLoadCancellable = PreparedRealityAssets.shared.cloneAuxiliary(url: actorURL, consume: true)
            .receive(on: DispatchQueue.main)
            .sink(
                receiveCompletion: { [weak self] completion in
                    guard
                        let self,
                        self.sceneLoadGeneration == actorLoadGeneration,
                        self.requestedSceneID == descriptor.sceneID,
                        case let .failure(error) = completion
                    else { return }
                    self.fail(
                        sceneID: descriptor.sceneID,
                        message: "보스 모델을 불러오지 못했습니다: \(error.localizedDescription)"
                    )
                },
                receiveValue: { [weak self] actorRoot in
                    guard
                        let self,
                        self.sceneLoadGeneration == actorLoadGeneration,
                        self.requestedSceneID == descriptor.sceneID
                    else { return }
                    guard actorRoot.name == actor.expectedEntityName
                            || actorRoot.findEntity(named: actor.expectedEntityName) != nil else {
                        self.fail(
                            sceneID: descriptor.sceneID,
                            message: "보스 모델의 기준 객체가 없습니다: \(actor.expectedEntityName)"
                        )
                        return
                    }

                    let actorContainer = Entity()
                    actorContainer.name = "DA_RUNTIME_ENEMY_ACTOR"
                    let installedActor = actorRoot
                    installedActor.removeFromParent()
                    // Retain skeletal binding paths; the room already owns unit/up-axis conversion.
                    installedActor.transform = .identity
                    actorContainer.addChild(installedActor)
                    self.normalizeActor(
                        installedActor,
                        in: actorContainer,
                        targetHeight: actor.targetHeight
                    )
                    spawn.addChild(actorContainer)
                    self.registry.register(actorContainer, for: .enemyActor)
                    self.frameBattleSubject(descriptor: descriptor)
                    self.registry.setEnabled(
                        self.requestedEnemyPreviewVisibility,
                        for: .enemyActor
                    )
                    do {
                        try self.actorMotion.install(root: installedActor, descriptor: actor, bundle: bundle)
                        self.actorMotion.setReducedMotion(self.requestedReducedMotion)
                    } catch {
                        self.fail(sceneID: descriptor.sceneID, message: error.localizedDescription)
                        return
                    }
                    Self.loadLog.notice("actor.ready seconds=\(Date().timeIntervalSince(self.actorStartedAt))")
                    if !isBackgroundActor {
                        self.loadingProgress = 0.94
                        self.completeInstallation(descriptor: descriptor)
                    } else {
                        self.scheduleBoardProjectionRefresh()
                    }
                }
            )
    }

    private func installExpansionRewards(bundle: Bundle, resources: [URL: Entity]) throws {
        if let id = registry.descriptor?.sceneID, let contract = FinalSceneContract.contract(for: id) {
            try installFinalRewardScrolls(contract: contract, bundle: bundle, resources: resources)
            return
        }
        let directory = "Reality/Interactables/RewardDevice"
        let name = graphicsQuality == .high ? "reward_device" : "reward_device_\(graphicsQuality.rawValue)"
        guard let url = bundle.url(forResource: name, withExtension: "usdc", subdirectory: directory),
              let room = registry.root,
              let oldStand = registry.entity(for: .rewardStand) else {
            throw NSError(domain: "RewardAsset", code: 1, userInfo: [NSLocalizedDescriptionKey: "공용 보상 장치가 없습니다."])
        }
        // Room wrappers contain scene offsets. Use the physical pedestal pivot,
        // not the wrapper origin or the frame-one (submerged) scroll anchors.
        func pedestal(in entity: Entity) -> Entity? {
            if entity.name.hasSuffix("RewardStand") { return entity }
            for child in entity.children {
                if let found = pedestal(in: child) { return found }
            }
            return nil
        }
        guard let pivot = pedestal(in: oldStand) else {
            throw NSError(domain: "RewardAsset", code: 2, userInfo: [NSLocalizedDescriptionKey: "보상 장치 배치 기준점이 없습니다."])
        }
        let placement = Transform(matrix: pivot.transformMatrix(relativeTo: room))
        guard let resource = resources[url] else { throw CocoaError(.fileReadCorruptFile) }
        guard let device = resource.findEntity(named: "DA_SharedRewardDevice"),
              let stand = device.findEntity(named: "F08B_RewardStand") else {
            throw NSError(domain: "RewardAsset", code: 3, userInfo: [NSLocalizedDescriptionKey: "공용 보상 장치 구조가 올바르지 않습니다."])
        }
        try configureExpansionRewardScrolls(in: device, bundle: bundle, resources: resources)
        device.removeFromParent()
        device.transform = Transform(scale: placement.scale / SIMD3(repeating: 3),
                                     rotation: placement.rotation, translation: placement.translation)
        room.addChild(device)
        oldStand.isEnabled = false
        registry.register(stand, for: .rewardStand)
        let roles: [RealityEntityRole] = [.rewardScrollLeft, .rewardScrollCenter, .rewardScrollRight]
        for (slot, role) in zip(["Left", "Center", "Right"], roles) {
            registry.entity(for: role)?.isEnabled = false
            guard let scroll = device.findEntity(named: "F08B_RewardScroll_\(slot)_Idle") else {
                throw NSError(domain: "RewardAsset", code: 4, userInfo: [NSLocalizedDescriptionKey: "공용 두루마리 기준점이 없습니다."])
            }
            scroll.isEnabled = false
            registry.register(scroll, for: role)
        }
    }

    /// Final rooms use the complete 8F device: lift, lids and scroll controller chains.
    private var finalRewardTemplates: [ScrollTier: Entity] = [:]
    private var finalRewardModelTransforms: [RealityEntityRole: Transform] = [:]
    private var requestedFinalRewardTiers: [ScrollTier]?

    func configureFinalRewardCandidates(_ candidates: [RewardCandidate]) {
        requestedFinalRewardTiers = candidates.map(\.tier)
        applyFinalRewardCandidates()
    }

    private func applyFinalRewardCandidates() {
        guard let id = registry.descriptor?.sceneID, let contract = FinalSceneContract.contract(for: id),
              !finalRewardTemplates.isEmpty else { return }
        let tiers = requestedFinalRewardTiers ?? RewardCatalog.candidates(forFloorNumber: contract.floor).map(\.tier)
        for (index, role) in [RealityEntityRole.rewardScrollLeft, .rewardScrollCenter, .rewardScrollRight].enumerated() {
            guard let holder = registry.entity(for: role),
                  let modelTransform = finalRewardModelTransforms[role] else { continue }
            for child in Array(holder.children) { child.removeFromParent() }
            guard tiers.indices.contains(index), let template = finalRewardTemplates[tiers[index]] else { continue }
            let scroll = template.clone(recursive: true); holder.addChild(scroll)
            // Keep the source slot's lean and unit-height convention. The parent
            // controllers own emergence; candidate changes never reset their pose.
            scroll.transform = modelTransform
        }
    }

    private func installFinalRewardScrolls(contract: FinalSceneContract, bundle: Bundle, resources: [URL: Entity]) throws {
        guard let room = registry.root, let oldStand = registry.entity(for: .rewardStand) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        let suffix = graphicsQuality == .high ? "" : "_\(graphicsQuality.rawValue)"
        guard let url = bundle.url(forResource: "reward_scroll" + suffix, withExtension: "usdc", subdirectory: "Reality/Interactables/RewardScroll"),
              let engraved = resources[url]?.findEntity(named: "F09_RewardScroll_Center"),
              let deviceURL = bundle.url(forResource: "reward_device" + suffix, withExtension: "usdc", subdirectory: "Reality/Interactables/RewardDevice"),
              let source = resources[deviceURL]?.findEntity(named: "DA_SharedRewardDevice") else {
            throw CocoaError(.fileReadCorruptFile)
        }
        let device = source.clone(recursive: true)
        guard let stand = device.findEntity(named: "F08B_RewardStand") else { throw CocoaError(.fileReadCorruptFile) }
        finalRewardTemplates = [.engraved: engraved.clone(recursive: true)]
        for (tier, slot): (ScrollTier, String) in [(.worn,"Left"),(.sealed,"Center"),(.forbidden,"Right")] {
            guard let model = device.findEntity(named: "F08B_RewardScroll_" + slot) else { throw CocoaError(.fileReadCorruptFile) }
            finalRewardTemplates[tier] = model.clone(recursive: true)
        }
        // Some room wrappers have large inherited offsets; fit physical pedestal
        // bounds in that wrapper's local space instead of using its origin/slots.
        let oldBounds = oldStand.visualBounds(relativeTo: oldStand)
        let sourceBounds = stand.visualBounds(relativeTo: device)
        guard oldBounds.extents.x > 0.01, sourceBounds.extents.x > 0.01 else { throw CocoaError(.fileReadCorruptFile) }
        let scale = oldBounds.extents.x / sourceBounds.extents.x
        let oldBase = SIMD3<Float>(oldBounds.center.x, oldBounds.center.y, oldBounds.min.z)
        let sourceBase = SIMD3<Float>(sourceBounds.center.x, sourceBounds.center.y, sourceBounds.min.z)
        let localFit = Transform(scale: SIMD3(repeating: scale), rotation: simd_quatf(angle: 0, axis: [0, 0, 1]),
                                 translation: oldBase - sourceBase * scale)
        let placement = oldStand.transformMatrix(relativeTo: room) * localFit.matrix
        room.addChild(device)
        device.setTransformMatrix(placement, relativeTo: room)
        oldStand.isEnabled = false
        registry.register(stand, for: .rewardStand)
        let roles: [RealityEntityRole] = [.rewardScrollLeft, .rewardScrollCenter, .rewardScrollRight]
        for (slot, role) in zip(["Left", "Center", "Right"], roles) {
            guard let holder = device.findEntity(named: "F08B_RewardScroll_\(slot)_Idle"),
                  let model = device.findEntity(named: "F08B_RewardScroll_\(slot)") else { throw CocoaError(.fileReadCorruptFile) }
            registry.entity(for: role)?.isEnabled = false
            finalRewardModelTransforms[role] = model.transform
            holder.isEnabled = false
            registry.register(holder, for: role)
        }
        applyFinalRewardCandidates()
    }

    /// Replace only the visible models: authored hole, rise and idle pivots stay intact.
    private func configureExpansionRewardScrolls(in device: Entity, bundle: Bundle, resources: [URL: Entity]) throws {
        let floor: Int
        switch registry.descriptor?.sceneID {
        case .floor07CoordinateAdministrator: floor = 7
        case .floor06CausalityAdministrator: floor = 6
        case .floor05OriginalMemoryAdministrator: floor = 5
        default: throw CocoaError(.fileReadCorruptFile)
        }
        let candidates = RewardCatalog.candidates(forFloorNumber: floor)
        let slots = ["Left", "Center", "Right"]
        guard candidates.count == slots.count else { throw CocoaError(.fileReadCorruptFile) }

        let engravedName = graphicsQuality == .high ? "reward_scroll" : "reward_scroll_\(graphicsQuality.rawValue)"
        guard let url = bundle.url(forResource: engravedName, withExtension: "usdc",
                                   subdirectory: "Reality/Interactables/RewardScroll") else {
            throw CocoaError(.fileNoSuchFile)
        }
        guard let engravedResource = resources[url] else { throw CocoaError(.fileReadCorruptFile) }
        guard let engraved = engravedResource.findEntity(named: "F09_RewardScroll_Center"),
              let worn = device.findEntity(named: "F08B_RewardScroll_Left"),
              let sealed = device.findEntity(named: "F08B_RewardScroll_Center"),
              let forbidden = device.findEntity(named: "F08B_RewardScroll_Right") else {
            throw CocoaError(.fileReadCorruptFile)
        }
        // Snapshot before replacing any slot; later slots may reuse the same grade.
        let templates: [ScrollTier: Entity] = [
            .worn: worn.clone(recursive: true), .engraved: engraved.clone(recursive: true),
            .sealed: sealed.clone(recursive: true), .forbidden: forbidden.clone(recursive: true)
        ]
        for (slot, candidate) in zip(slots, candidates) {
            let name = "F08B_RewardScroll_\(slot)"
            guard let oldModel = device.findEntity(named: name), let parent = oldModel.parent,
                  let template = templates[candidate.tier] else {
                throw CocoaError(.fileReadCorruptFile)
            }
            let model = template.clone(recursive: true)
            model.name = name
            // All four source meshes use the same Z-up, base-zero, unit-height convention.
            // Keep the slot's authored size and lean, not the donor slot's placement.
            model.transform = oldModel.transform
            oldModel.removeFromParent()
            parent.addChild(model)
        }
    }

    private func normalizeActor(
        _ actorRoot: Entity,
        in container: Entity,
        targetHeight: Float
    ) {
        enableHierarchy(actorRoot)
        var bounds = actorRoot.visualBounds(relativeTo: container)
        var size = bounds.max - bounds.min
        guard size.x > 0.01, size.y > 0.01, size.z > 0.01 else { return }

        // The authored Reality scenes use Blender's Z-up coordinate system.
        // Scale by the visible Z height so enlarging an actor does not stretch
        // its depth toward the camera instead.
        let uniformScale = targetHeight / size.z
        actorRoot.scale *= SIMD3(repeating: uniformScale)

        bounds = actorRoot.visualBounds(relativeTo: container)
        size = bounds.max - bounds.min
        guard size.x > 0.01, size.y > 0.01, size.z > 0.01 else { return }
        actorRoot.position -= SIMD3(
            (bounds.min.x + bounds.max.x) * 0.5,
            (bounds.min.y + bounds.max.y) * 0.5,
            bounds.min.z
        )
    }

    private func enableHierarchy(_ entity: Entity) {
        entity.isEnabled = true
        for child in entity.children {
            enableHierarchy(child)
        }
    }

    private func cancelEnemyPreviewReveal(restoreActor: Bool) {
        enemyPreviewRevealGeneration &+= 1
        enemyPreviewRevealTask?.cancel()
        enemyPreviewRevealTask = nil
        if restoreActor,
           let actor = revealingEnemyPreviewActor ?? registry.entity(for: .enemyActor) {
            actor.stopAllAnimations(recursive: false)
            if let enemyPreviewFinalTransform {
                actor.transform = enemyPreviewFinalTransform
            }
            actor.components.set(OpacityComponent(opacity: 1))
        }
        revealingEnemyPreviewActor = nil
        enemyPreviewFinalTransform = nil
    }

    private func restoreDarkSubjectDetail(_ entity: Entity) {
        if var model = entity.components[ModelComponent.self] {
            model.materials = model.materials.map { source in
                guard var material = source as? PhysicallyBasedMaterial else { return source }
                // Reduce mirror-like metal response so the front light reveals the bronze detail.
                // Keep the authored color, normal, roughness and emissive textures untouched.
                material.metallic.scale = min(material.metallic.scale, 0.35)
                return material
            }
            entity.components.set(model)
        }
        for child in entity.children { restoreDarkSubjectDetail(child) }
    }

    /// Use a lower viewer height and mid-body aim for a grounded face-to-face view.
    /// Keep horizontal retreat within the authored camera distance for each room.
    private func frameBattleSubject(descriptor: RealitySceneDescriptor) {
        guard let actor = registry.entity(for: .enemyActor),
              let name = descriptor.cameraName(for: .battle),
              let snapshot = authoredCameraSnapshots[name] else { return }
        if descriptor.sceneID == .floor06CausalityResidue {
            restoreDarkSubjectDetail(actor)
        }
        let bounds = actor.visualBounds(relativeTo: nil)
        let height = bounds.extents.y
        guard height > 0.1 else { return }
        let center = bounds.center
        let oldPosition = SIMD3<Float>(snapshot.transformMatrix.columns.3.x,
                                      snapshot.transformMatrix.columns.3.y,
                                      snapshot.transformMatrix.columns.3.z)
        var towardViewer = oldPosition - center
        towardViewer.y = 0
        let oldDistance = simd_length(towardViewer)
        guard oldDistance > 0.1 else { return }
        towardViewer /= oldDistance
        // Retreat about 9% from the previous 2.65-height framing without crossing
        // the authored horizontal distance. Height and aim are independent so
        // lowering the viewer also reduces the excess ceiling above the enemy.
        let distance = min(oldDistance, height * 2.90)
        let target = SIMD3<Float>(center.x, bounds.min.y + height * 0.48, center.z)
        let viewer = SIMD3<Float>(center.x, bounds.min.y + height * 0.50, center.z)
        let lateral = SIMD3<Float>(towardViewer.z, 0, -towardViewer.x)
        // A slight off-axis viewpoint separates crowns/halos from the central door machinery.
        let position = viewer + towardViewer * distance + lateral * height * 0.18
        let framing = PerspectiveCamera()
        framing.look(at: target, from: position, relativeTo: nil)
        var optics = snapshot.camera
        optics.fieldOfViewInDegrees = 48
        battleSubjectSnapshot = (name, AuthoredCameraSnapshot(
            transformMatrix: framing.transformMatrix(relativeTo: nil), camera: optics))
        if activeCameraName == name { applyCamera(named: name) }

        // Actor-local illumination keeps dark silhouettes readable without lifting the room.
        guard let root = registry.root else { return }
        for (index, side) in [Float(-1), Float(1)].enumerated() {
            let lamp = SpotLight()
            lamp.name = "DA_SUBJECT_LIGHT_\(index)"
            lamp.light.color = index == 0 ? UIColor(red: 1, green: 0.94, blue: 0.85, alpha: 1)
                : UIColor(red: 0.70, green: 0.83, blue: 1, alpha: 1)
            let detailBoost: Float = descriptor.sceneID == .floor06CausalityResidue ? 4 : 1
            lamp.light.intensity = (index == 0 ? 700 : 500) * height * height * detailBoost
            lamp.light.innerAngleInDegrees = 22
            lamp.light.outerAngleInDegrees = 48
            lamp.light.attenuationRadius = height * 3
            root.addChild(lamp)
            let right = SIMD3<Float>(towardViewer.z, 0, -towardViewer.x)
            let source = center + right * side * height * 0.65
                + towardViewer * (index == 0 ? height : -height * 0.45)
                + SIMD3<Float>(0, height * 0.6, 0)
            lamp.look(at: center, from: source, relativeTo: nil)
        }
        applyFloor9ShadowQuality()
    }

    private func completeInstallation(descriptor: RealitySceneDescriptor) {
        setErasureZones(requestedErasureZones)
        combatVFXRenderer.attach(to: registry)
        combatStatusRenderer.present(requestedBattleState, registry: registry, reducedMotion: requestedReducedMotion)
        let restoredCues = pendingCombatCues + RealityCombatPresentationMapper.cues(
            for: [],
            battleState: requestedBattleState
        )
        pendingCombatCues.removeAll()
        combatVFXRenderer.present(
            restoredCues,
            registry: registry,
            reducedMotion: requestedReducedMotion
        )
        progressionVFXRenderer.presentDescent(
            requestedDescentState,
            registry: registry,
            reducedMotion: requestedReducedMotion
        )
        if ([.floor09ArchiveRedesign, .floor08AdministratorObservatory].contains(descriptor.sceneID) || descriptor.sceneID.isExpansion), requestedRewardState == .appearing {
            setRewardPresentation(.appearing, reducedMotion: requestedReducedMotion)
        } else {
            progressionVFXRenderer.presentReward(
                requestedRewardState, registry: registry, reducedMotion: requestedReducedMotion
            )
        }
        loadingProgress = 0.97
        missingEntityRoles = registry.missingRequiredRoles
        if descriptor.sceneID.isExpansion, !missingEntityRoles.isEmpty {
            fail(sceneID: descriptor.sceneID, message: "장면의 필수 연결이 누락됐습니다: " + missingEntityRoles.map(\.rawValue).sorted().joined(separator: ", "))
            return
        }
        guard
            let expectedCameraName = descriptor.cameraName(for: requestedCameraPreset),
            activeCameraName == expectedCameraName
        else {
            fail(sceneID: descriptor.sceneID, message: "지정된 카메라를 준비하지 못했습니다.")
            return
        }
        loadingProgress = 1
        scheduleBoardProjectionRefresh()

        let readyGeneration = sceneLoadGeneration
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { [weak self] in
            guard
                let self,
                self.sceneLoadGeneration == readyGeneration,
                self.requestedSceneID == descriptor.sceneID
            else { return }
            self.loadMeasurements["readySeconds"] = Date().timeIntervalSince(self.loadStartedAt)
            Self.loadLog.notice("room.ready seconds=\(Date().timeIntervalSince(self.loadStartedAt))")
            if case .failed = self.loadState { return }
            self.loadState = .ready(descriptor.sceneID)
        }
    }

    private func captureAuthoredCameras(
        in root: Entity,
        descriptor: RealitySceneDescriptor
    ) -> [String: AuthoredCameraSnapshot] {
        battleSubjectSnapshot = nil
        var snapshots: [String: AuthoredCameraSnapshot] = [:]
        for cameraName in Set(descriptor.cameraNames.values) {
            guard
                let cameraContainer = root.findEntity(named: cameraName),
                let authoredCamera = perspectiveCamera(in: cameraContainer)
            else { continue }
            var transform = Transform(matrix: authoredCamera.transformMatrix(relativeTo: nil))
            var optics = authoredCamera.camera
            if let room = FinalSceneContract.contract(for: descriptor.sceneID) {
                // RealityKit's perspective camera omits USD aperture offsets.
                let pitch = room.cameraPitchDegrees?[cameraName] ?? 0
                transform.rotation *= simd_quatf(angle: pitch * .pi / 180, axis: [1, 0, 0])
                optics.fieldOfViewInDegrees *= room.cameraFOVScale?[cameraName] ?? 1
                if cameraName == descriptor.cameraName(for: .rewardSelection) {
                    // The shared device raises scrolls above the old static slots.
                    // Leave room for the entire ascent, including the center cap.
                    optics.fieldOfViewInDegrees = max(optics.fieldOfViewInDegrees, 55)
                }
            }
            if FinalSceneContract.contract(for: descriptor.sceneID)?.floor == 5,
               FinalSceneContract.contract(for: descriptor.sceneID)?.role == "residualA",
               cameraName == descriptor.cameraName(for: .descentInput) {
                // Dolly along the authored view axis, preserving its aim and perspective.
                transform.translation += transform.rotation.act(SIMD3<Float>(0, 0, -0.45))
            }
            snapshots[cameraName] = AuthoredCameraSnapshot(transformMatrix: transform.matrix, camera: optics)
        }
        return snapshots
    }

    private func removeAuthoredCameras(from entity: Entity) {
        for child in Array(entity.children) {
            removeAuthoredCameras(from: child)
        }
        if entity is PerspectiveCamera {
            entity.removeFromParent()
        }
    }

    private func scheduleBoardProjectionRefresh() {
        guard !isProjectionRefreshScheduled else { return }
        isProjectionRefreshScheduled = true
        DispatchQueue.main.async { [weak self] in
            self?.isProjectionRefreshScheduled = false
            self?.refreshBoardProjection()
            self?.refreshEnemyIntentProjection()
            self?.refreshInvestigationProjections()
        }
    }

    private func installInvestigationAnchors(
        in root: Entity,
        sceneAnchor: AnchorEntity,
        descriptor: RealitySceneDescriptor
    ) {
        investigationAnchorEntities = [:]
        projectedInvestigationAnchors = [:]

        let definitions: [InvestigationAnchorDefinition]
        switch descriptor.sceneID {
        case .floor10ClosedOffice:
            definitions = [
                .init(
                    id: "floor10.clue.training-target",
                    entityName: "TargetPanel_R",
                    normalizedPosition: SIMD3(0.5, 0.5, 0.94)
                ),
                .init(
                    id: "floor10.clue.impact-scar",
                    entityName: "BrokenMonitor_R",
                    normalizedPosition: SIMD3(0.5, 0.5, 0.88)
                ),
                .init(
                    id: "floor10.clue.glyph-archive",
                    entityName: "BeginnerSpellCabinet",
                    normalizedPosition: SIMD3(0.5, 0.5, 0.9)
                )
            ]
        case .floor09ArchiveRedesign:
            definitions = [
                .init(
                    id: "9-entrance-01",
                    entityName: "F09_SetDress_CableCoil_LeftRear",
                    normalizedPosition: SIMD3(0.5, 0.62, 0.55)
                ),
                .init(
                    id: "floor9.entrance.erased-monitor",
                    entityName: "F09_SetDress_Monitor_Right",
                    normalizedPosition: SIMD3(0.5, 0.5, 0.9)
                )
            ]
        case .floor08ResidueIsolation:
            definitions = [
                .init(
                    id: "floor8.entrance.warning-tags",
                    entityName: "IsolationWarningTags",
                    normalizedPosition: SIMD3(0.5, 0.55, 0.9)
                ),
                .init(
                    id: "floor8.entrance.floor-anchor",
                    entityName: "Anchor_0",
                    normalizedPosition: SIMD3(0.5, 0.72, 0.5)
                )
            ]
        case .floor07CoordinateResidue, .floor06CausalityResidue, .floor05MemoryOmissionResidue:
            let floor = descriptor.sceneID == .floor07CoordinateResidue ? 7
                : descriptor.sceneID == .floor06CausalityResidue ? 6 : 5
            definitions = ExpansionInvestigationCatalog.records(for: floor).map {
                .init(id: $0.id, entityName: $0.entityName,
                      normalizedPosition: SIMD3(0.5, 0.8, 0.5))
            }
        default:
            definitions = []
        }

        for definition in definitions {
            guard let target = root.findEntity(named: definition.entityName) else { continue }
            let bounds = target.visualBounds(relativeTo: nil)
            let size = bounds.max - bounds.min
            guard size.x > 0.001, size.y > 0.001, size.z > 0.001 else { continue }

            let worldPosition = bounds.min + (size * definition.normalizedPosition)
            let anchor = Entity()
            anchor.name = "DA_INVESTIGATION_\(definition.id)"
            sceneAnchor.addChild(anchor)
            anchor.setPosition(worldPosition, relativeTo: nil)
            investigationAnchorEntities[definition.id] = anchor
        }
    }

    private func refreshInvestigationProjections() {
        guard requestedSceneID != nil,
              let arView,
              let cameraEntity else {
            projectedInvestigationAnchors = [:]
            return
        }

        let cameraMatrix = cameraEntity.transformMatrix(relativeTo: nil)
        let cameraPosition = SIMD3<Float>(
            cameraMatrix.columns.3.x,
            cameraMatrix.columns.3.y,
            cameraMatrix.columns.3.z
        )
        let cameraForward = simd_normalize(-SIMD3<Float>(
            cameraMatrix.columns.2.x,
            cameraMatrix.columns.2.y,
            cameraMatrix.columns.2.z
        ))
        let extendedViewport = arView.bounds.insetBy(dx: -640, dy: -480)

        var next: [String: RealityProjectedInvestigationAnchor] = [:]
        for (id, anchor) in investigationAnchorEntities {
            let worldPosition = anchor.position(relativeTo: nil)
            let direction = worldPosition - cameraPosition
            guard simd_length_squared(direction) > 0.0001,
                  simd_dot(simd_normalize(direction), cameraForward) > 0,
                  let point = arView.project(worldPosition),
                  extendedViewport.contains(point) else { continue }
            next[id] = RealityProjectedInvestigationAnchor(point: point)
        }

        if projectedInvestigationAnchors != next {
            projectedInvestigationAnchors = next
        }
    }

    private func refreshEnemyIntentProjection() {
        guard let arView else {
            projectedEnemyIntentFrame = nil
            return
        }
        let nextFrame = combatVFXRenderer.projectedIntentFrame(in: arView)
        if projectedEnemyIntentFrame != nextFrame {
            projectedEnemyIntentFrame = nextFrame
        }
    }

    private func refreshBoardProjection() {
        guard let arView, let board = registry.entity(for: .magicInputBoard) else {
            projectedMagicBoard = nil
            return
        }

        let bounds = board.visualBounds(relativeTo: nil)
        let corners = [
            SIMD3(bounds.min.x, bounds.min.y, bounds.min.z),
            SIMD3(bounds.min.x, bounds.min.y, bounds.max.z),
            SIMD3(bounds.min.x, bounds.max.y, bounds.min.z),
            SIMD3(bounds.min.x, bounds.max.y, bounds.max.z),
            SIMD3(bounds.max.x, bounds.min.y, bounds.min.z),
            SIMD3(bounds.max.x, bounds.min.y, bounds.max.z),
            SIMD3(bounds.max.x, bounds.max.y, bounds.min.z),
            SIMD3(bounds.max.x, bounds.max.y, bounds.max.z)
        ]
        let projected = corners.compactMap(arView.project)
        guard projected.count >= 4 else {
            projectedMagicBoard = nil
            return
        }

        let minX = projected.map(\.x).min() ?? 0
        let maxX = projected.map(\.x).max() ?? 0
        let minY = projected.map(\.y).min() ?? 0
        let maxY = projected.map(\.y).max() ?? 0
        let frame = CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
            .intersection(arView.bounds)
        guard frame.width >= 44, frame.height >= 44 else {
            projectedMagicBoard = nil
            return
        }

        let nextProjection = RealityProjectedBoard(frame: frame)
        if projectedMagicBoard != nextProjection {
            projectedMagicBoard = nextProjection
        }
    }

    private func fail(sceneID: FloorSceneID, message: String) {
        loadCancellable = nil
        actorLoadCancellable = nil
        loadingProgress = 0
        loadState = .failed(sceneID, message)
    }
}


// MARK: - Authored boss-room reveal

extension RealitySceneController {
    /// Runs only after the encounter dialogue. The caller owns progression and awaits
    /// this result before starting combat; this controller only owns the camera.
    func playBossRoomSweep(floor: Int, reducedMotion: Bool) async -> Bool {
        guard !isBossRoomSweepActive,
              let sceneID = requestedSceneID,
              bossRoomFloor(sceneID) == floor,
              loadState == .ready(sceneID),
              let root = registry.root, let cameraEntity,
              let battle = bossRoomBattleCamera() else { return false }
        guard let track = BossRoomSweepCatalog.track(for: floor) else {
            Self.loadLog.error("sweep.missing floor=\(floor)")
            finishBossRoomSweepCamera(named: battle.name, snapshot: battle.snapshot)
            return true
        }

        cancelCameraTransition()
        cancelBattleCameraImpact(restoreCamera: false)
        cancelDescentCameraEffect(restoreCamera: false)
        clearBattleCameraAdjustmentState()
        cameraEntity.stopAllAnimations(recursive: false)
        bossRoomSweepGeneration &+= 1
        let generation = bossRoomSweepGeneration
        isBossRoomSweepActive = true
        isCameraTransitioning = true
        bossRoomSweepSkipRequested = false
        var completed = false
        defer {
            if generation == bossRoomSweepGeneration {
                if !completed, let activeCameraName,
                   let snapshot = resolvedCameraSnapshot(activeCameraName) {
                    cameraEntity.setTransformMatrix(snapshot.transformMatrix, relativeTo: nil)
                    cameraEntity.camera = snapshot.camera
                }
                isBossRoomSweepActive = false
                isCameraTransitioning = false
                cameraFadeOpacity = 0
                bossRoomSweepSkipRequested = false
                scheduleBoardProjectionRefresh()
            }
        }

        // Fade conceals the intentional cut from the dialogue's still to the left
        // object. Subsequent motion is the authored positional path, not a yaw pan.
        if !reducedMotion {
            cameraFadeOpacity = 1
            guard await waitDuringBossRoomSweep(0.18, generation: generation) else { return false }
        }
        guard generation == bossRoomSweepGeneration, !Task.isCancelled else { return false }
        if reducedMotion || requestedReducedMotion {
            finishBossRoomSweepCamera(named: battle.name, snapshot: battle.snapshot)
            completed = true
            recordBossRoomSweepDiagnostic(floor: floor, label: "reduced-motion", elapsed: 0,
                                         maximumStep: 0, target: battle.snapshot)
            return true
        }

        let roomMatrix = root.transformMatrix(relativeTo: nil)
        var clock = BossRoomSweepPlayback(duration: track.duration)
        var previousTick = ProcessInfo.processInfo.systemUptime
        var previousPosition: SIMD3<Float>?
        var maximumStep: Float = 0
        var diagnosticStep = 0
        let milestones: [(TimeInterval, String)] = [(0, "left"), (3.4, "wide"), (7.2, "right"), (11.2, "return")]

        Self.loadLog.notice("sweep.begin floor=\(floor) generation=\(generation)")
        while !Task.isCancelled, generation == bossRoomSweepGeneration,
              requestedSceneID == sceneID {
            let now = ProcessInfo.processInfo.systemUptime
            let delta = now - previousTick
            previousTick = now
            let suspended = bossRoomSweepSuspended || UIApplication.shared.applicationState != .active
            if !suspended {
                // Skip also handles enabling Reduce Motion while the tour is open.
                // Conceal the cut rather than sweeping rapidly across the room.
                if bossRoomSweepSkipRequested || requestedReducedMotion {
                    cameraFadeOpacity = 1
                    guard await waitDuringBossRoomSweep(0.18, generation: generation) else { return false }
                    break
                }
                clock.advance(elapsed: delta, isSuspended: false)
                let snapshot = bossRoomSweepCamera(track: track, elapsed: clock.elapsedTime,
                    roomMatrix: roomMatrix, battle: bossRoomBattleCamera()?.snapshot ?? battle.snapshot)
                cameraEntity.setTransformMatrix(snapshot.transformMatrix, relativeTo: nil)
                cameraEntity.camera = snapshot.camera
                cameraFadeOpacity = 0
                let position = Transform(matrix: snapshot.transformMatrix).translation
                if let previousPosition { maximumStep = max(maximumStep, simd_distance(previousPosition, position)) }
                previousPosition = position
                if diagnosticStep < milestones.count,
                   clock.elapsedTime >= milestones[diagnosticStep].0 {
                    recordBossRoomSweepDiagnostic(floor: floor, label: milestones[diagnosticStep].1,
                        elapsed: clock.elapsedTime, maximumStep: maximumStep)
                    diagnosticStep += 1
                }
                if clock.isFinished { break }
            }
            do { try await Task.sleep(for: .milliseconds(16)) } catch { return false }
        }
        guard !Task.isCancelled, generation == bossRoomSweepGeneration,
              requestedSceneID == sceneID else { return false }
        let target = bossRoomBattleCamera() ?? battle
        finishBossRoomSweepCamera(named: target.name, snapshot: target.snapshot)
        completed = true
        recordBossRoomSweepDiagnostic(floor: floor,
            label: bossRoomSweepSkipRequested ? "skipped" : "battle", elapsed: clock.elapsedTime,
            maximumStep: maximumStep, target: target.snapshot)
        Self.loadLog.notice("sweep.complete floor=\(floor) skipped=\(self.bossRoomSweepSkipRequested)")
        return true
    }

    func setBossRoomSweepSuspended(_ suspended: Bool) {
        guard bossRoomSweepSuspended != suspended else { return }
        bossRoomSweepSuspended = suspended
        if isBossRoomSweepActive, let sceneID = requestedSceneID, let floor = bossRoomFloor(sceneID) {
            recordBossRoomSweepDiagnostic(floor: floor, label: suspended ? "paused" : "resumed",
                                         elapsed: 0, maximumStep: 0)
        }
    }

    func skipBossRoomSweep() {
        guard isBossRoomSweepActive else { return }
        bossRoomSweepSkipRequested = true
    }

    func cancelBossRoomSweep(restoreCamera: Bool = true) {
        bossRoomSweepGeneration &+= 1
        guard isBossRoomSweepActive else { return }
        isBossRoomSweepActive = false
        isCameraTransitioning = false
        cameraFadeOpacity = 0
        bossRoomSweepSkipRequested = false
        if restoreCamera, let activeCameraName,
           let snapshot = resolvedCameraSnapshot(activeCameraName), let cameraEntity {
            cameraEntity.stopAllAnimations(recursive: false)
            cameraEntity.setTransformMatrix(snapshot.transformMatrix, relativeTo: nil)
            cameraEntity.camera = snapshot.camera
            scheduleBoardProjectionRefresh()
        }
    }

    private func waitDuringBossRoomSweep(_ duration: TimeInterval, generation: UInt64) async -> Bool {
        var clock = BossRoomSweepPlayback(duration: duration)
        var previous = ProcessInfo.processInfo.systemUptime
        while !clock.isFinished {
            guard !Task.isCancelled, generation == bossRoomSweepGeneration else { return false }
            let now = ProcessInfo.processInfo.systemUptime
            clock.advance(elapsed: now - previous,
                          isSuspended: bossRoomSweepSuspended || UIApplication.shared.applicationState != .active)
            previous = now
            do { try await Task.sleep(for: .milliseconds(16)) } catch { return false }
        }
        return true
    }

    private func bossRoomBattleCamera() -> (name: String, snapshot: AuthoredCameraSnapshot)? {
        guard let name = registry.descriptor?.cameraName(for: .battle) else { return nil }
        // Dialogue may still request `.main`; use the actual actor-based battle
        // framing explicitly, especially for the interior return poses on floors 1–3.
        if let subject = battleSubjectSnapshot, subject.name == name { return (name, subject.snapshot) }
        return authoredCameraSnapshots[name].map { (name, $0) }
    }

    private func finishBossRoomSweepCamera(named name: String, snapshot: AuthoredCameraSnapshot) {
        guard let cameraEntity else { return }
        cameraEntity.stopAllAnimations(recursive: false)
        cameraEntity.setTransformMatrix(snapshot.transformMatrix, relativeTo: nil)
        cameraEntity.camera = snapshot.camera
        requestedCameraPreset = .battle
        activeCameraName = name
        activeUsesBattleFraming = true
        clearBattleCameraAdjustmentState()
    }

    private func bossRoomSweepCamera(track: BossRoomSweepTrack, elapsed: TimeInterval,
                                     roomMatrix: simd_float4x4,
                                     battle: AuthoredCameraSnapshot) -> AuthoredCameraSnapshot {
        let pose = track.pose(at: elapsed)
        let aspect = arView.map { Float($0.bounds.width / max(1, $0.bounds.height)) }
            ?? track.authoredAspectRatio
        let optics = PerspectiveCameraComponent(near: track.nearClip, far: track.farClip,
            fieldOfViewInDegrees: track.verticalFieldOfView(lensMillimeters: pose.lensMillimeters,
                                                            aspectRatio: aspect),
            fieldOfViewOrientation: .vertical)
        let local = Transform(scale: .one, rotation: pose.orientation, translation: pose.position)
        let authored = AuthoredCameraSnapshot(transformMatrix: roomMatrix * local.matrix, camera: optics)
        // Keep the Blender room route, then land on the exact runtime camera so
        // revealing the battle HUD cannot cause a second camera jump.
        let blendDuration: TimeInterval = 1.2
        let fraction = Float((elapsed - (track.duration - blendDuration)) / blendDuration)
        return blendedSweepCamera(from: authored, to: battle, fraction: fraction)
    }

    private func blendedSweepCamera(from start: AuthoredCameraSnapshot, to end: AuthoredCameraSnapshot,
                                    fraction: Float) -> AuthoredCameraSnapshot {
        let t = min(1, max(0, fraction))
        let eased = t * t * t * (t * (t * 6 - 15) + 10)
        let a = Transform(matrix: start.transformMatrix)
        let b = Transform(matrix: end.transformMatrix)
        let transform = Transform(scale: .one,
            rotation: simd_slerp(a.rotation, b.rotation, eased),
            translation: simd_mix(a.translation, b.translation, SIMD3(repeating: eased)))
        var optics = start.camera
        let aspect = arView.map { Float($0.bounds.width / max(1, $0.bounds.height)) } ?? Float(4.0 / 3.0)
        func verticalFOV(_ camera: PerspectiveCameraComponent) -> Float {
            camera.fieldOfViewOrientation == .horizontal
                ? 2 * atan(tan(camera.fieldOfViewInDegrees * .pi / 360) / max(0.1, aspect)) * 180 / .pi
                : camera.fieldOfViewInDegrees
        }
        optics.fieldOfViewOrientation = .vertical
        optics.fieldOfViewInDegrees = verticalFOV(start.camera)
            + (verticalFOV(end.camera) - verticalFOV(start.camera)) * eased
        if t >= 1 { optics = end.camera }
        return AuthoredCameraSnapshot(transformMatrix: transform.matrix, camera: optics)
    }

    private func bossRoomFloor(_ scene: FloorSceneID) -> Int? {
        switch scene {
        case .floor09ArchiveRedesign: return 9
        case .floor08AdministratorObservatory: return 8
        case .floor07CoordinateAdministrator: return 7
        case .floor06CausalityAdministrator: return 6
        case .floor05OriginalMemoryAdministrator: return 5
        case .floor04ResponsibilityAuditAdministrator: return 4
        case .floor03VoluntaryQuarantineAdministrator: return 3
        case .floor02SealMaintenanceAdministrator: return 2
        case .floor01FinalAuthorizationAdministrator: return 1
        default: return nil
        }
    }

    private func recordBossRoomSweepDiagnostic(floor: Int, label: String, elapsed: TimeInterval,
                                              maximumStep: Float, target: AuthoredCameraSnapshot? = nil) {
        #if DEBUG
        guard ProcessInfo.processInfo.arguments.contains("--boss-sweep-diagnostics"),
              let cameraEntity, let arView else { return }
        let directory = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("BossRoomSweepDiagnostics", isDirectory: true)
        let prefix = String(format: "F%02d-%@", floor, label)
        func values(_ matrix: simd_float4x4) -> [Float] {
            (0..<4).flatMap { column in (0..<4).map { matrix[column][$0] } }
        }
        let matrix = cameraEntity.transformMatrix(relativeTo: nil)
        var report: [String: Any] = ["floor": floor, "phase": label, "elapsed": elapsed,
            "generation": bossRoomSweepGeneration, "scene": requestedSceneID?.rawValue ?? "",
            "position": [matrix.columns.3.x, matrix.columns.3.y, matrix.columns.3.z],
            "entityCamera": values(matrix), "renderedCamera": values(arView.cameraTransform.matrix),
            "rootMatrix": values(registry.root?.transformMatrix(relativeTo: nil) ?? matrix_identity_float4x4),
            "fieldOfView": cameraEntity.camera.fieldOfViewInDegrees, "maximumFrameDistance": maximumStep,
            "viewport": [arView.bounds.width, arView.bounds.height], "paused": bossRoomSweepSuspended]
        if let target {
            let actual = Transform(matrix: matrix)
            let desired = Transform(matrix: target.transformMatrix)
            report["battlePositionError"] = simd_distance(actual.translation, desired.translation)
            report["battleRotationDot"] = abs(simd_dot(actual.rotation.vector, desired.rotation.vector))
            report["battleFieldOfViewError"] = abs(cameraEntity.camera.fieldOfViewInDegrees - target.camera.fieldOfViewInDegrees)
        }
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let data = try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys])
            try data.write(to: directory.appendingPathComponent(prefix + ".json"), options: .atomic)
            arView.snapshot(saveToHDR: false) { image in
                if let data = image?.pngData() {
                    try? data.write(to: directory.appendingPathComponent(prefix + ".png"), options: .atomic)
                }
            }
            print("C5_BOSS_SWEEP floor=\(floor) phase=\(label) time=\(elapsed) maxStep=\(maximumStep)")
        } catch { print("C5_BOSS_SWEEP diagnostic error=\(error)") }
        #endif
    }
}


extension RealitySceneController {
    /// Blender's Cycles area lights do not survive the RealityKit USD import.
    /// Positions and aim points use the authored F09 scene's local, Z-up coordinates.
    private func installFloor9Lighting(in root: Entity) {
        struct Fixture {
            let name: String
            let position: SIMD3<Float>
            let target: SIMD3<Float>
            let color: UIColor
            let intensity: Float
            let radius: Float
            let outerAngle: Float
        }

        let ceiling = UIColor(red: 1, green: 0.95, blue: 0.87, alpha: 1)
        let warm = UIColor(red: 1, green: 0.94, blue: 0.84, alpha: 1)
        let door = UIColor(red: 1, green: 0.70, blue: 0.36, alpha: 1)
        // The room root maps authored Z-up coordinates into the Y-up runtime.
        // Local fixture coordinates remain exactly as exported from Blender.
        // Six working fluorescent fixtures from DA_F09_Archive_Redesign in v022.
        var fixtures: [Fixture] = [
            Fixture(name: "CEILING_0", position: [-6, -3, 6.93], target: [-6, -3, 0], color: ceiling, intensity: 2700, radius: 12, outerAngle: 105),
            Fixture(name: "CEILING_1", position: [2, -3, 6.93], target: [2, -3, 0], color: ceiling, intensity: 2700, radius: 12, outerAngle: 105),
            Fixture(name: "CEILING_3", position: [-5, 4, 6.93], target: [-5, 4, 0], color: ceiling, intensity: 2700, radius: 12, outerAngle: 105),
            Fixture(name: "CEILING_4", position: [1, 7, 6.93], target: [1, 7, 0], color: ceiling, intensity: 2700, radius: 12, outerAngle: 105),
            Fixture(name: "CEILING_6", position: [4, 12, 6.93], target: [4, 12, 0], color: ceiling, intensity: 2700, radius: 12, outerAngle: 105),
            Fixture(name: "CEILING_7", position: [-2, 15, 6.93], target: [-2, 15, 0], color: ceiling, intensity: 2700, radius: 12, outerAngle: 105),
            // These broad spotlights stand in for the six 5 m Cycles area lights.
            Fixture(name: "BOSS_KEY", position: [-4.5, 8.5, 7.1], target: [-0.26, 10.29, 1.82], color: warm, intensity: 1500, radius: 12, outerAngle: 115),
            Fixture(name: "BOSS_RIM", position: [4.8, 13.8, 5.8], target: [0.15, 10.51, 1.73], color: warm, intensity: 1500, radius: 12, outerAngle: 115),
            Fixture(name: "INPUT_KEY", position: [-3.8, -3.5, 6.5], target: [-0.36, -1.87, 0.62], color: warm, intensity: 1500, radius: 12, outerAngle: 115),
            Fixture(name: "DOOR", position: [8, 12, 5.7], target: [8.2, 13.3, -0.15], color: door, intensity: 1700, radius: 10, outerAngle: 110),
            Fixture(name: "REWARD", position: [-8, 10.2, 5.4], target: [-8, 12.22, -0.25], color: warm, intensity: 1500, radius: 10, outerAngle: 110),
            Fixture(name: "FRONT_FILL", position: [0, -11, 4.5], target: [0, -2.31, 2.16], color: warm, intensity: 1900, radius: 16, outerAngle: 120)
        ]
        for fixture in fixtures {
            let lamp = SpotLight()
            lamp.name = "F09_RUNTIME_\(fixture.name)"
            lamp.light.color = fixture.color
            // Fixed -0.5 EV direct-light gain avoids flattening the material with added fill.
            lamp.light.intensity = fixture.intensity * pow(2, -0.5)
            lamp.light.innerAngleInDegrees = fixture.outerAngle * 0.64
            lamp.light.outerAngleInDegrees = fixture.outerAngle
            lamp.light.attenuationRadius = fixture.radius
            root.addChild(lamp)
            lamp.look(
                at: fixture.target,
                from: fixture.position,
                upVector: [0, 1, 0],
                relativeTo: root
            )
        }
    }

    private func installPortableRoomLighting(in root: Entity, descriptor: RealitySceneDescriptor) {
        // Blender area lights do not illuminate RealityKit. Keep a bounded set
        // of broad spots; the captured environment supplies indirect light.
        func removeImportedLights(from entity: Entity) {
            entity.components.remove(PointLightComponent.self)
            entity.components.remove(SpotLightComponent.self)
            entity.components.remove(DirectionalLightComponent.self)
            for child in entity.children { removeImportedLights(from: child) }
        }
        removeImportedLights(from: root)
        typealias Fixture = (position: SIMD3<Float>, target: SIMD3<Float>, power: Float)
        var fixtures: [Fixture]
        switch descriptor.sceneID {
        case .floor10ClosedOffice:
            fixtures = [([-4.8,1.2,6.82],[-4.8,1.2,0],2200), ([5,2.8,6.82],[5,2.8,0],2600),
                        ([-4.6,8.5,6.82],[-4.6,8.5,0],2300), ([4.8,8,6.82],[4.8,8,0],2000),
                        ([0,-6,6.82],[0,-6,0],2400), ([-10.6,4,6.1],[0,5,2],1600)]
        case .floor08ResidueIsolation:
            fixtures = [([-5,1,6.4],[0,5,1],2300), ([5,3,6.4],[0,6,1],2300),
                        ([0,11,6.4],[0,9,1],2000), ([0,-5,6],[0,2,1],1600)]
        case .floor08AdministratorObservatory:
            fixtures = [([-6,1,8],[0,7,2],2600), ([6,1,8],[0,7,2],2600),
                        ([0,12,9],[0,11,1],3000), ([0,-8,6],[0,7,3],1800),
                        ([-8,9,6],[-8,12,1],1700), ([8,10,6],[8,13,1],1700)]
        case .floor07CoordinateResidue, .floor06CausalityResidue, .floor05MemoryOmissionResidue,
             .floor04SignatureMimicResidual, .floor04RejectionExecutionResidual,
             .floor03ConsentCustodianResidual, .floor03QuarantineEnforcerResidual,
             .floor02OverloadResidual, .floor02BackflowBlockerResidual,
             .floor01IdentityComparisonResidual, .floor01ExitReviewResidual:
            fixtures = [([-5,1,6],[0,5,1],2000), ([5,3,6],[0,6,1],2000),
                        ([0,11,6],[0,9,1],1800), ([0,-5,6],[0,2,1],1600)]
        case .floor07CoordinateAdministrator, .floor06CausalityAdministrator, .floor05OriginalMemoryAdministrator,
             .floor04ResponsibilityAuditAdministrator, .floor03VoluntaryQuarantineAdministrator,
             .floor02SealMaintenanceAdministrator, .floor01FinalAuthorizationAdministrator:
            fixtures = [([-6,1,8],[0,7,2],2500), ([6,1,8],[0,7,2],2500),
                        ([0,12,9],[0,11,1],2600), ([0,-8,6],[0,7,3],1800),
                        ([-8,2,6],[-7,2,1],1700), ([8,10,6],[8,13,1],1700)]
        default: return
        }
        if FinalSceneContract.contract(for: descriptor.sceneID) != nil,
           let spawnName = descriptor.entityNames[.enemySpawn], let spawn = root.findEntity(named: spawnName) {
            let target = spawn.position(relativeTo: root) + SIMD3<Float>(0, 0, 1.8)
            fixtures[0] = (target + [-3.5, -5, 4], target, 2200)
            fixtures[1] = (target + [4, -2, 3], target, 1400)
        }
        for (index, fixture) in fixtures.enumerated() {
            let lamp = SpotLight(); lamp.name = "ROOM_RUNTIME_\(index)"
            lamp.light.color = UIColor(red: 1, green: 0.95, blue: 0.88, alpha: 1)
            lamp.light.intensity = fixture.power * pow(2, 0.5)
            lamp.light.innerAngleInDegrees = 70; lamp.light.outerAngleInDegrees = 115
            lamp.light.attenuationRadius = 20
            root.addChild(lamp)
            lamp.look(at: fixture.target, from: fixture.position,
                      upVector: [0, 1, 0], relativeTo: root)
        }
    }
}


extension RealitySceneController {
    func setGraphicsQuality(_ quality: GraphicsQuality) {
        graphicsQuality = quality
        guard appliedGraphicsQuality != quality || graphicsQualityView !== arView else { return }
        appliedGraphicsQuality = quality
        graphicsQualityView = arView
        // Preserve HDR brightness and UI resolution across all presets.
        arView?.renderOptions.insert(.disableMotionBlur)
        if quality == .low {
            arView?.renderOptions.formUnion([.disableDepthOfField, .disableGroundingShadows])
        } else {
            arView?.renderOptions.subtract([.disableDepthOfField, .disableGroundingShadows])
        }
        applyFloor9ShadowQuality()
    }

    private func applyFloor9ShadowQuality() {
        let subjectLight = registry.entity(named: "DA_SUBJECT_LIGHT_0") as? SpotLight
        subjectLight?.shadow = graphicsQuality.shadowLightCount > 0 ? SpotLightComponent.Shadow() : nil
        let roomShadowCount = max(0, graphicsQuality.shadowLightCount - (subjectLight == nil ? 0 : 1))
        for index in 0..<6 {
            guard let lamp = registry.entity(named: "ROOM_RUNTIME_\(index)") as? SpotLight else { continue }
            lamp.shadow = index < roomShadowCount ? SpotLightComponent.Shadow() : nil
        }
        // Alternate fixtures retain even coverage when only two shadows are enabled.
        for (rank, index) in [3, 4, 0, 7].enumerated() {
            guard let lamp = registry.entity(named: "F09_RUNTIME_CEILING_\(index)") as? SpotLight else { continue }
            lamp.shadow = rank < roomShadowCount ? SpotLightComponent.Shadow() : nil
        }
    }
}


extension RealitySceneController {
    private func rewardAssetURLs(descriptor: RealitySceneDescriptor, quality: GraphicsQuality, bundle: Bundle) -> [URL] {
        guard descriptor.sceneID.isExpansion, descriptor.entityNames[.rewardStand] != nil else { return [] }
        let suffix = quality == .high ? "" : "_\(quality.rawValue)"
        return [("reward_device", "RewardDevice"), ("reward_scroll", "RewardScroll")].compactMap { name, directory in
            bundle.url(forResource: name + suffix, withExtension: "usdc", subdirectory: "Reality/Interactables/\(directory)")
        }
    }

    private func auxiliaryAssetURLs(descriptor: RealitySceneDescriptor, quality: GraphicsQuality, bundle: Bundle) -> [URL] {
        var urls = rewardAssetURLs(descriptor: descriptor, quality: quality, bundle: bundle)
            + Array(RealityCombatEffectLibrary.resources(for: descriptor, bundle: bundle).values)
        if let actor = descriptor.actor,
           let url = bundle.url(forResource: actor.resourceName + (quality == .high ? "" : "_\(quality.rawValue)"),
                                withExtension: "usdc", subdirectory: actor.resourceSubdirectory) {
            urls.insert(url, at: 0)
        }
        return urls
    }

    func prefetchRoom(
        sceneID: FloorSceneID,
        quality: GraphicsQuality,
        bundle: Bundle = .main
    ) {
        let descriptor = RealitySceneDescriptor.descriptor(for: sceneID)
        guard let url = bundle.url(
            forResource: quality.resourceName(for: sceneID),
            withExtension: "usdc",
            subdirectory: descriptor.resourceSubdirectory
        ) else { return }
        guard sceneID != requestedSceneID else { return }
        PreparedRealityAssets.shared.prefetchSequentially(
            roomURL: url, auxiliaryURLs: auxiliaryAssetURLs(descriptor: descriptor, quality: quality, bundle: bundle),
            sceneID: sceneID, bundle: bundle,
            canStart: { [weak self] in self?.canStartSpeculativeResource == true },
            canDecode: { [weak self] in self?.prefetchEncounterActive == false }
        )
    }

    func prefetchFloor9(quality: GraphicsQuality, bundle: Bundle = .main) {
        prefetchRoom(sceneID: .floor09ArchiveRedesign, quality: quality, bundle: bundle)
    }

    func waitForEnemyReady() async -> Bool {
        let generation = sceneLoadGeneration
        while !Task.isCancelled, generation == sceneLoadGeneration {
            if registry.entity(for: .enemyActor) != nil { return true }
            if case .failed = loadState { return false }
            if registry.descriptor?.actor == nil, case .ready = loadState { return true }
            do { try await Task.sleep(for: .milliseconds(30)) } catch { return false }
        }
        return false
    }

    private func installRoomEnvironment(bundle: Bundle, sceneID: FloorSceneID) {
        let generation = sceneLoadGeneration
        environmentTask?.cancel()
        environmentTask = Task { @MainActor [weak self] in
            let resource = await PreparedRealityAssets.shared.environment(bundle: bundle, sceneID: sceneID)
            guard let self, !Task.isCancelled, self.sceneLoadGeneration == generation,
                  self.requestedSceneID == sceneID else { return }
            self.arView?.environment.lighting.resource = resource
            // Calibrate captured radiance for RealityKit; fixtures shape local shadows.
            let floor = FinalSceneContract.contract(for: sceneID)?.floor
            let exposure: [Int: Float] = [1: 1.2, 2: 2, 3: 0, 4: 3, 5: 1.2, 6: 1.5, 7: 2.5]
            self.arView?.environment.lighting.intensityExponent = floor.flatMap { exposure[$0] } ?? 2.5
        }
    }
}

/// At most one upcoming room. Consuming it releases the unmodified template;
/// the live scene receives a clone sharing mesh/texture resources.
@MainActor
private final class PreparedRealityAssets {
    static let shared = PreparedRealityAssets()
    @MainActor private final class Entry {
        let url: URL
        let result = CurrentValueSubject<Entity?, Error>(nil)
        var request: AnyCancellable?
        var failed = false
        init(url: URL) {
            self.url = url
            request = Entity.loadAsync(contentsOf: url).receive(on: DispatchQueue.main).sink(
                receiveCompletion: { [weak self] completion in
                    if case let .failure(error) = completion {
                        self?.failed = true
                        self?.result.send(completion: .failure(error))
                    }
                }, receiveValue: { [weak self] root in self?.result.send(root) })
        }
    }
    private var room: Entry?
    private var speculativeTask: Task<Void, Never>?
    private var speculativeURL: URL?
    private var filesWarmed = false
    private var memoryCooldownUntil = Date.distantPast

    func stopSpeculativeWork() {
        speculativeTask?.cancel()
        speculativeTask = nil
        speculativeURL = nil
        filesWarmed = false
    }

    /// Battle: stream resource bytes on a utility executor with bounded memory.
    /// After battle: decode one RealityKit entity at a time during dialogue/rewards.
    /// RealityKit requires its loader on the main queue and may stall on large USDs,
    /// so idle input alone is NOT sufficient permission to decode during combat.
    func prefetchSequentially(roomURL: URL, auxiliaryURLs: [URL], sceneID: FloorSceneID,
                              bundle: Bundle, canStart: @escaping @MainActor () -> Bool,
                              canDecode: @escaping @MainActor () -> Bool) {
        guard speculativeURL != roomURL else { return }
        stopSpeculativeWork()
        speculativeURL = roomURL
        speculativeTask = Task(priority: .background) { @MainActor [weak self] in
            guard let self else { return }
            @MainActor func waitForQuiet() async throws {
                try Task.checkCancellation()
                while !canStart() || Date() < self.memoryCooldownUntil {
                    try await Task.sleep(for: .milliseconds(200))
                }
            }
            @MainActor func awaitDecode(_ entry: Entry) async throws {
                while entry.result.value == nil && !entry.failed {
                    try await Task.sleep(for: .milliseconds(80))
                }
                try Task.checkCancellation()
            }
            do {
                let directories = Set(([roomURL] + auxiliaryURLs).map { $0.deletingLastPathComponent() })
                let files = await Task.detached(priority: .utility) {
                    directories.flatMap { directory -> [URL] in
                        guard let enumerator = FileManager.default.enumerator(at: directory,
                            includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles]) else { return [] }
                        return enumerator.compactMap { $0 as? URL }.filter {
                            ["usdc", "usdz", "png", "jpg", "jpeg", "hdr"].contains($0.pathExtension.lowercased())
                        }
                    }
                }.value
                for file in files {
                    try await waitForQuiet()
                    // Chunk reads never retain an entire model/texture or construct GPU resources.
                    var offset: UInt64 = 0
                    while true {
                        try await waitForQuiet()
                        let chunkOffset = offset
                        let count = await Task.detached(priority: .utility) { () -> Int in
                            guard let handle = try? FileHandle(forReadingFrom: file) else { return 0 }
                            defer { try? handle.close() }
                            try? handle.seek(toOffset: chunkOffset)
                            return (try? handle.read(upToCount: 1024 * 1024))?.count ?? 0
                        }.value
                        if count == 0 { break }
                        offset += UInt64(count)
                        try await Task.sleep(for: .milliseconds(8))
                    }
                }
                self.filesWarmed = true
                while !canDecode() { try await Task.sleep(for: .milliseconds(200)) }
                try await waitForQuiet()
                self.preloadRoom(url: roomURL)
                if let entry = self.room { try await awaitDecode(entry) }
                for url in auxiliaryURLs {
                    while !canDecode() { try await Task.sleep(for: .milliseconds(200)) }
                    try await waitForQuiet()
                    if self.auxiliary[url] == nil || self.auxiliary[url]?.failed == true {
                        self.auxiliary[url] = Entry(url: url)
                    }
                    if let entry = self.auxiliary[url] { try await awaitDecode(entry) }
                }
                try await waitForQuiet()
                self.prepareEnvironment(bundle: bundle, sceneID: sceneID)
            } catch { /* Foreground loading or navigation owns the next request. */ }
        }
    }

    // Only the selected scene's actor and two shared reward templates are retained.
    // In-flight subscribers own their entry even when another scene replaces the cache.
    private var auxiliary: [URL: Entry] = [:]
    private var memoryWarning: AnyCancellable?
    private var environmentTasks: [FloorSceneID: Task<EnvironmentResource?, Never>] = [:]
    private var environmentOrder: [FloorSceneID] = []
    private init() {
        memoryWarning = NotificationCenter.default.publisher(for: UIApplication.didReceiveMemoryWarningNotification)
            .receive(on: DispatchQueue.main).sink { [weak self] _ in
                self?.stopSpeculativeWork()
                self?.memoryCooldownUntil = Date().addingTimeInterval(30)
                self?.room = nil
                self?.auxiliary.removeAll()
                self?.environmentTasks.values.forEach { $0.cancel() }
                self?.environmentTasks.removeAll()
                self?.environmentOrder.removeAll()
            }
    }
    #if DEBUG
    var warmupFilesReady: Bool { filesWarmed }
    var warmupDecoded: Bool {
        room?.result.value != nil && !auxiliary.values.contains { $0.result.value == nil || $0.failed }
    }
    var hasSpeculativeRoom: Bool { room != nil }
    var cacheCounts: [String: Int] { ["rooms": room == nil ? 0 : 1, "auxiliary": auxiliary.count, "environments": environmentTasks.count] }
    #endif
    func prepareAuxiliary(urls: [URL]) {
        let wanted = Set(urls)
        auxiliary = auxiliary.filter { wanted.contains($0.key) }
        for url in urls where auxiliary[url] == nil || auxiliary[url]?.failed == true {
            auxiliary[url] = Entry(url: url)
        }
    }

    func cloneAuxiliary(url: URL, consume: Bool = false) -> AnyPublisher<Entity, Error> {
        let entry = auxiliary[url] ?? Entry(url: url)
        if consume { auxiliary[url] = nil }
        return entry.result.compactMap { $0 }.prefix(1)
            .map { $0.clone(recursive: true) }
            .handleEvents(receiveCompletion: { _ in _ = entry }, receiveCancel: { _ = entry })
            .eraseToAnyPublisher()
    }
    func preloadRoom(url: URL) {
        guard room?.url != url || room?.failed == true else { return }
        room = Entry(url: url)
    }
    func takeRoom(url: URL) -> AnyPublisher<Entity, Error> {
        guard let entry = room, entry.url == url else {
            room = nil
            return Entity.loadAsync(contentsOf: url).eraseToAnyPublisher()
        }
        room = nil
        return entry.result.compactMap { $0 }.prefix(1)
            .map { $0.clone(recursive: true) }
            .handleEvents(receiveCompletion: { _ in _ = entry }, receiveCancel: { _ = entry })
            .eraseToAnyPublisher()
    }
    func prepareEnvironment(bundle: Bundle, sceneID: FloorSceneID = .floor09ArchiveRedesign) {
        environmentOrder.removeAll { $0 == sceneID }
        environmentOrder.append(sceneID)
        while environmentOrder.count > 2 {
            let expired = environmentOrder.removeFirst()
            environmentTasks.removeValue(forKey: expired)?.cancel()
        }
        guard environmentTasks[sceneID] == nil else { return }
        let name: String
        switch sceneID {
        case .floor09ArchiveRedesign: name = "floor09_environment"
        case .floor10ClosedOffice: name = "floor10_environment"
        case .floor08ResidueIsolation: name = "floor08_residue_environment"
        case .floor08AdministratorObservatory: name = "floor08_boss_environment"
        default:
            guard sceneID.isExpansion else { return }
            name = "environment"
        }
        let directory = RealitySceneDescriptor.descriptor(for: sceneID).resourceSubdirectory
        environmentTasks[sceneID] = Task { @MainActor in
            guard let url = bundle.url(forResource: name, withExtension: "hdr",
                                       subdirectory: directory),
                  let source = CGImageSourceCreateWithURL(url as CFURL, nil),
                  let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
            do { return try await EnvironmentResource(equirectangular: image, withName: sceneID.rawValue) }
            catch {
                Logger(subsystem: "com.wsysangyoung.DescentAuthorized", category: "SceneLoading")
                    .error("environment.failed \(error.localizedDescription, privacy: .public)")
                return nil
            }
        }
    }
    func environment(bundle: Bundle, sceneID: FloorSceneID = .floor09ArchiveRedesign) async -> EnvironmentResource? {
        prepareEnvironment(bundle: bundle, sceneID: sceneID)
        return await environmentTasks[sceneID]?.value
    }
}


#if DEBUG
extension RealitySceneController {
    /// Opt-in, fixed-input comparison. Runs only inside the asset preview.
    /// Writes diagnostic images and transforms, never gameplay progress.
    func runDeviceRenderDiagnostics() async {
        guard ProcessInfo.processInfo.arguments.contains("--render-diagnostics"),
              let cameraEntity, let activeCameraName,
              let snapshot = resolvedCameraSnapshot(activeCameraName), let arView else { return }
        let directory = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("RenderDiagnostics", isDirectory: true)
        do { try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true) }
        catch { print("C5_RENDER_DIAGNOSTICS error=\(error)"); return }
        let initialMatrix = cameraEntity.transformMatrix(relativeTo: nil)
        let initialYaw = battleCameraYaw
        let initialPitch = battleCameraPitch
        defer {
            cameraEntity.setTransformMatrix(initialMatrix, relativeTo: nil)
            battleCameraYaw = initialYaw
            battleCameraPitch = initialPitch
        }
        func values(_ matrix: simd_float4x4) -> [Float] {
            (0..<4).flatMap { column in (0..<4).map { matrix[column][$0] } }
        }
        func capture(_ label: String) async {
            do { try await Task.sleep(for: .seconds(1)) } catch { return }
            let matrix = cameraEntity.transformMatrix(relativeTo: nil)
            let report: [String: Any] = [
                "event": label, "os": UIDevice.current.systemVersion,
                "scene": requestedSceneID?.rawValue ?? "", "quality": graphicsQuality.rawValue,
                "camera": activeCameraName, "yaw": battleCameraYaw, "pitch": battleCameraPitch,
                "rootMatrix": values(registry.root?.transformMatrix(relativeTo: nil) ?? matrix_identity_float4x4),
                "authoredCamera": values(snapshot.transformMatrix),
                "decomposedAuthored": values(Transform(matrix: snapshot.transformMatrix).matrix),
                "entityCamera": values(matrix), "renderedCamera": values(arView.cameraTransform.matrix),
                "fov": cameraEntity.camera.fieldOfViewInDegrees,
                "environmentExponent": arView.environment.lighting.intensityExponent,
                "environmentLoaded": arView.environment.lighting.resource != nil,
                "viewportWidth": arView.bounds.width, "viewportHeight": arView.bounds.height
            ]
            do {
                let data = try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys])
                try data.write(to: directory.appendingPathComponent(label + ".json"), options: .atomic)
                print("C5_RENDER_DIAGNOSTICS \(String(decoding: data, as: UTF8.self))")
            } catch { print("C5_RENDER_DIAGNOSTICS error=\(error)") }
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                arView.snapshot(saveToHDR: false) { image in
                    if let data = image?.pngData() {
                        try? data.write(to: directory.appendingPathComponent(label + ".png"), options: .atomic)
                    }
                    continuation.resume()
                }
            }
        }
        // Await the existing lighting task so both captures include the same environment.
        await environmentTask?.value
        guard !Task.isCancelled else { return }
        await capture("01-baseline")
        battleCameraYaw = 0.2
        battleCameraPitch = 0
        cameraEntity.setTransformMatrix(adjustedBattleCameraMatrix(from: snapshot), relativeTo: nil)
        await capture("02-yaw")
        guard !Task.isCancelled else { return }
        if requestedCameraPreset == .battle {
            await playBattleDefeatCamera(reducedMotion: false)
        } else {
            cameraEntity.setTransformMatrix(floor10OpeningTransform(from: snapshot, yaw: -0.12,
                pitch: 0.2, roll: -0.28, verticalOffset: -0.72, forwardOffset: -0.08).matrix, relativeTo: nil)
        }
        await capture("03-fallen")
        print("C5_RENDER_DIAGNOSTICS complete")
    }
}
#endif

#if DEBUG
extension RealitySceneController {
    func runObservatoryAmbientDiagnostics() async {
        guard requestedSceneID == .floor08AdministratorObservatory,
              let root = registry.root, let cameraEntity, let arView else { return }
        await environmentTask?.value
        let directory = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("AmbientDiagnostics", isDirectory: true)
        do { try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true) }
        catch { print("C5_AMBIENT error=\(error)"); return }
        cameraEntity.look(at: [0, 10, 7.3], from: [0, -5, 4.8], upVector: [0, 0, 1], relativeTo: root)
        cameraEntity.camera.fieldOfViewInDegrees = 65
        var frames: [[String: Any]] = []
        observatoryAmbientMotion.setReducedMotion(true)
        frames.append(observatoryAmbientMotion.diagnosticSnapshot)
        observatoryAmbientMotion.setReducedMotion(false)
        for index in 1...2 {
            do { try await Task.sleep(for: .seconds(3)) } catch { return }
            frames.append(observatoryAmbientMotion.diagnosticSnapshot)
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                arView.snapshot(saveToHDR: false) { image in
                    if let data = image?.pngData() {
                        try? data.write(to: directory.appendingPathComponent("motion-\(index).png"), options: .atomic)
                    }
                    continuation.resume()
                }
            }
        }
        observatoryAmbientMotion.setReducedMotion(true)
        frames.append(observatoryAmbientMotion.diagnosticSnapshot)
        do { try await Task.sleep(for: .milliseconds(250)) } catch { return }
        frames.append(observatoryAmbientMotion.diagnosticSnapshot)
        let report: [String: Any] = ["frames": frames,
            "remainingDiscs": Self.observatoryOpticalDiscs(in: root).count]
        do {
            try JSONSerialization.data(withJSONObject: report, options: [.sortedKeys, .prettyPrinted])
                .write(to: directory.appendingPathComponent("report.json"), options: .atomic)
            print("C5_AMBIENT complete")
        } catch { print("C5_AMBIENT error=\(error)") }
        observatoryAmbientMotion.setReducedMotion(requestedReducedMotion)
    }
}
#endif

private extension RealitySceneController {
    static func observatoryOpticalDiscs(in root: Entity) -> [Entity] {
        var result: [Entity] = []
        for child in root.children {
            if child.name == "F08B_Sensor_Lens" || child.name.hasPrefix("F08B_Sensor_Lens_") {
                result.append(child)
            } else {
                result.append(contentsOf: observatoryOpticalDiscs(in: child))
            }
        }
        return result
    }
}

#if DEBUG
extension RealitySceneController {
    /// Isolated preview diagnostics never modify gameplay or its save store.
    /// Runs only in isolated DEBUG previews. Exercises the actual loaded camera
    /// and entity hierarchy without synthesizing touches or changing player saves.
    func runExpansionExplorationDiagnostics(isBattle: Bool) async {
        guard let id = requestedSceneID, id.isExpansion, let cameraEntity,
              let arView else { return }
        await environmentTask?.value
        let mode = isBattle ? "battle" : "investigation"
        let directory = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("ExpansionExplorationDiagnostics/\(id.rawValue)/\(mode)")
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        func capture(_ name: String) async {
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                arView.snapshot(saveToHDR: false) { image in
                    try? image?.pngData()?.write(to: directory.appendingPathComponent(name + ".png"))
                    continuation.resume()
                }
            }
        }
        // Allow SwiftUI's nested investigation onAppear to finish before sampling.
        do { try await Task.sleep(for: .milliseconds(350)) } catch { return }
        let enabledOnEntry = isBattleCameraInteractionEnabled
        let actorVisibleOnEntry = registry.entity(for: .enemyActor)?.isEnabled == true
        let base = cameraEntity.transformMatrix(relativeTo: nil)
        let viewport = CGSize(width: 1000, height: 700)
        let config: BattleCameraInteractionConfiguration = isBattle ? .standard : .investigation(maximumYawDegrees: 65)
        await capture("entry")
        beginBattleCameraLook()
        updateBattleCameraLook(translation: CGSize(width: 500, height: 60), viewportSize: viewport, configuration: config)
        let left = cameraEntity.transformMatrix(relativeTo: nil)
        await capture("look-left")
        resetBattleCamera(animated: false)
        beginBattleCameraLook()
        updateBattleCameraLook(translation: CGSize(width: -500, height: -60), viewportSize: viewport, configuration: config)
        let right = cameraEntity.transformMatrix(relativeTo: nil)
        await capture("look-right")
        resetBattleCamera(animated: false)
        let reset = cameraEntity.transformMatrix(relativeTo: nil)
        centerAndLockEntranceCamera(previewYaw: 0, reducedMotion: true, completion: {})
        beginBattleCameraLook()
        updateBattleCameraLook(translation: CGSize(width: 400, height: 0), viewportSize: viewport)
        let locked = cameraEntity.transformMatrix(relativeTo: nil)
        let report: [String: Any] = [
            "scene": id.rawValue, "mode": mode,
            "enabledOnEntry": enabledOnEntry, "actorVisibleOnEntry": actorVisibleOnEntry,
            "lookLeftChanged": base != left, "lookRightChanged": base != right,
            "resetRestoredCamera": base == reset, "lockedCameraRejectsLook": base == locked,
            "anchorIDs": investigationAnchorEntities.keys.sorted(),
            "missingRoles": missingEntityRoles.map(\.rawValue)
        ]
        try? JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys])
            .write(to: directory.appendingPathComponent("report.json"))
        setBattleCameraInteractionEnabled(enabledOnEntry)
        print("C5_EXPLORATION_DIAGNOSTICS \(id.rawValue) \(mode) complete")
    }

    func runRoomWarmupDiagnostics() async {
        guard let arView else { return }
        let directory = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("RoomWarmupDiagnostics")
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var rows: [[String: Any]] = []
        for floor in [4, 3, 2, 1] {
            guard let source = FinalSceneContract.room(forWarmup: .init(floor: floor, role: "residualA")),
                  let target = FinalSceneContract.room(forWarmup: .init(floor: floor, role: "residualB")) else { continue }
            setPrefetchCombatBusy(false)
            load(sceneID: source, cameraPreset: .battle)
            let start = Date()
            while !isReady(sceneID: source, cameraPreset: .battle), Date().timeIntervalSince(start) < 60 {
                try? await Task.sleep(for: .milliseconds(100))
            }
            let cold = Date().timeIntervalSince(start)
            prefetchEncounterActive = true
            setPrefetchCombatBusy(true)
            prefetchRoom(sceneID: target, quality: graphicsQuality)
            try? await Task.sleep(for: .milliseconds(500))
            let deferred = !PreparedRealityAssets.shared.hasSpeculativeRoom
            setPrefetchCombatBusy(false)
            var frames: [Double] = []
            let subscription = arView.scene.subscribe(to: SceneEvents.Update.self) { frames.append($0.deltaTime * 1000) }
            let warmStart = Date()
            while !PreparedRealityAssets.shared.warmupFilesReady, Date().timeIntervalSince(warmStart) < 60 {
                try? await Task.sleep(for: .milliseconds(100))
            }
            subscription.cancel()
            let filesReady = PreparedRealityAssets.shared.warmupFilesReady
            let noDecodeDuringBattle = !PreparedRealityAssets.shared.hasSpeculativeRoom
            let fileDuration = Date().timeIntervalSince(warmStart)
            prefetchEncounterActive = false
            let decodeStart = Date()
            while !PreparedRealityAssets.shared.warmupDecoded, Date().timeIntervalSince(decodeStart) < 60 {
                try? await Task.sleep(for: .milliseconds(100))
            }
            let decoded = PreparedRealityAssets.shared.warmupDecoded
            let duration = Date().timeIntervalSince(decodeStart)
            let transition = Date()
            load(sceneID: target, cameraPreset: .battle)
            while !isReady(sceneID: target, cameraPreset: .battle), Date().timeIntervalSince(transition) < 60 {
                try? await Task.sleep(for: .milliseconds(100))
            }
            let warm = Date().timeIntervalSince(transition)
            let png: Data? = await withCheckedContinuation { continuation in
                arView.snapshot(saveToHDR: false) { continuation.resume(returning: $0?.pngData()) }
            }
            try? png?.write(to: directory.appendingPathComponent("floor-\(floor).png"))
            frames.sort()
            rows.append(["floor": floor, "sourceColdReadySeconds": cold, "targetWarmReadySeconds": warm,
                         "deferredWhileBusy": deferred, "filesReadyDuringBattle": filesReady,
                         "noEntityDecodeDuringBattle": noDecodeDuringBattle,
                         "fileWarmupSeconds": fileDuration, "decoded": decoded, "postBattleDecodeSeconds": duration,
                         "updateP95MS": frames.isEmpty ? 0 : frames[min(frames.count-1, Int(Double(frames.count)*0.95))],
                         "updateMaxMS": frames.max() ?? 0, "ready": isReady(sceneID: target, cameraPreset: .battle)])
            try? JSONSerialization.data(withJSONObject: ["complete": floor == 1, "runs": rows], options: [.prettyPrinted, .sortedKeys])
                .write(to: directory.appendingPathComponent("report.json"))
        }
    }

    func runFinalTourDiagnostics() async {
        guard let arView else { return }
        let rooms = FinalSceneContract.installed.compactMap { FloorSceneID(rawValue: $0.resource) }
        var routes: [(FloorSceneID, GraphicsQuality)] = rooms.map { ($0, .medium) }
        routes += rooms.reversed().map { ($0, .medium) }
        let bosses = FinalSceneContract.installed.filter { $0.role == "administrator" }
            .compactMap { FloorSceneID(rawValue: $0.resource) }
        routes += bosses.map { ($0, .low) } + bosses.map { ($0, .high) }
        routes += [.floor10ClosedOffice, .floor09ArchiveRedesign, .floor08ResidueIsolation,
                   .floor08AdministratorObservatory].map { ($0, .medium) }
        var results: [[String: Any]] = []
        let directory = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("FinalTourDiagnostics")
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        func memoryBytes() -> UInt64 {
            var info = task_vm_info_data_t()
            var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
            let status = withUnsafeMutablePointer(to: &info) {
                $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                    task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
                }
            }
            return status == KERN_SUCCESS ? info.phys_footprint : 0
        }
        for (index, route) in routes.enumerated() {
            guard !Task.isCancelled else { return }
            unload()
            setGraphicsQuality(route.1)
            if index == rooms.count { NotificationCenter.default.post(name: UIApplication.didReceiveMemoryWarningNotification, object: nil) }
            let begin = Date()
            load(sceneID: route.0, cameraPreset: .battle)
            while !isReady(sceneID: route.0, cameraPreset: .battle), Date().timeIntervalSince(begin) < 45 {
                if case .failed = loadState { break }
                do { try await Task.sleep(for: .milliseconds(30)) } catch { return }
            }
            await environmentTask?.value
            var frames: [Double] = []
            let subscription = arView.scene.subscribe(to: SceneEvents.Update.self) { frames.append($0.deltaTime) }
            try? await Task.sleep(for: .milliseconds(600))
            subscription.cancel()
            let png: Data? = await withCheckedContinuation { continuation in
                arView.snapshot(saveToHDR: false) { continuation.resume(returning: $0?.pngData()) }
            }
            // Snapshot completion is recorded separately from CPU readiness, not called first presentation.
            let snapshotSeconds = Date().timeIntervalSince(begin)
            if index >= rooms.count * 2, let png {
                try? png.write(to: directory.appendingPathComponent("\(route.0.rawValue)-\(route.1.rawValue).png"))
            }
            frames.sort()
            let row: [String: Any] = ["index": index, "scene": route.0.rawValue, "quality": route.1.rawValue,
                "ready": isReady(sceneID: route.0, cameraPreset: .battle), "cpu": loadMeasurements,
                "snapshotCompletedSeconds": snapshotSeconds, "footprintBytes": memoryBytes(),
                "updateMedianMS": frames.isEmpty ? 0 : frames[frames.count/2] * 1000,
                "updateP95MS": frames.isEmpty ? 0 : frames[min(frames.count-1, Int(Double(frames.count)*0.95))] * 1000,
                "cacheCounts": PreparedRealityAssets.shared.cacheCounts,
                "missingRoles": missingEntityRoles.map(\.rawValue), "snapshotAvailable": png != nil]
            results.append(row)
            let report: [String: Any] = ["complete": index == routes.count-1,
                "device": "iPad Pro 13 M5 simulator, iOS 26.5; not physical-device GPU timing", "runs": results]
            try? JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys])
                .write(to: directory.appendingPathComponent("report.json"))
            if routes.indices.contains(index+1) {
                let next = routes[index+1]
                prefetchRoom(sceneID: next.0, quality: next.1)
            }
        }
    }

    func runBattleCameraResetDiagnostics() async {
        guard let cameraEntity, let id = requestedSceneID, let arView else { return }
        await environmentTask?.value
        let directory = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("CameraResetDiagnostics/\(id.rawValue)")
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let base = cameraEntity.transformMatrix(relativeTo: nil)
        let fov = cameraEntity.camera.fieldOfViewInDegrees
        func capture(_ name: String) async {
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                arView.snapshot(saveToHDR: false) { image in
                    try? image?.pngData()?.write(to: directory.appendingPathComponent(name + ".png"))
                    continuation.resume()
                }
            }
        }
        await capture("base")
        let intentCues: [RealityEnemyIntentCue] = [.attack, .heavyAttack, .generalShield, .absoluteShield,
            .memoryRecord, .mimicAttack, .openingWait, .scheduledExecution, .spellSeal, .amplify, .damageReservation]
        var intentChecks: [[String: Any]] = []
        if registry.entity(for: .enemyActor) != nil {
            for (index, cue) in intentCues.enumerated() {
                combatVFXRenderer.present([.intent(cue)], registry: registry, reducedMotion: true)
                try? await Task.sleep(for: .milliseconds(600))
                await capture("intent-\(index)")
                let frame = combatVFXRenderer.projectedIntentFrame(in: arView, clipped: false)
                intentChecks.append(["cue": String(describing: cue), "visible": frame != nil,
                    "insideViewport": frame.map { arView.bounds.contains($0) } ?? false,
                    "clearance": combatVFXRenderer.intentClearanceDiagnostics()])
            }
            for (name, state) in [("general", RealityShieldState.general), ("absolute", .absolute)] {
                combatVFXRenderer.present([.shield(state), .intent(.attack)], registry: registry, reducedMotion: true)
                try? await Task.sleep(for: .milliseconds(600))
                await capture("shield-\(name)")
                let frame = combatVFXRenderer.projectedIntentFrame(in: arView, clipped: false)
                intentChecks.append(["cue": "shield-\(name)",
                    "insideViewport": frame.map { arView.bounds.contains($0) } ?? false,
                    "clearance": combatVFXRenderer.intentClearanceDiagnostics()])
            }
            combatVFXRenderer.present([.shield(.none)], registry: registry, reducedMotion: true)
        }
        beginBattleCameraLook()
        updateBattleCameraLook(translation: CGSize(width: 450, height: -180), viewportSize: CGSize(width: 1000, height: 700))
        beginBattleCameraZoom()
        updateBattleCameraZoom(magnification: 1.15)
        let adjusted = cameraEntity.transformMatrix(relativeTo: nil)
        await capture("look")
        resetBattleCamera(animated: true)
        try? await Task.sleep(for: .milliseconds(400))
        let restored = cameraEntity.transformMatrix(relativeTo: nil)
        let error = (0..<4).flatMap { c in (0..<4).map { r in abs(base[c][r] - restored[c][r]) } }.max() ?? 0
        let fovError = abs(fov - cameraEntity.camera.fieldOfViewInDegrees)
        let resetButtonHidden = !isBattleCameraAdjusted
        await capture("reset")
        beginBattleCameraLook()
        updateBattleCameraLook(translation: CGSize(width: 1000, height: 700), viewportSize: CGSize(width: 1000, height: 700))
        await capture("left-ceiling")
        resetBattleCamera(animated: false)
        beginBattleCameraLook()
        updateBattleCameraLook(translation: CGSize(width: -1000, height: 700), viewportSize: CGSize(width: 1000, height: 700))
        await capture("right-ceiling")
        resetBattleCamera(animated: false)
        for (name, x) in [("left-down", CGFloat(1000)), ("right-down", CGFloat(-1000))] {
            beginBattleCameraLook()
            updateBattleCameraLook(translation: CGSize(width: x, height: -700), viewportSize: CGSize(width: 1000, height: 700))
            beginBattleCameraZoom()
            updateBattleCameraZoom(magnification: 2)
            await capture(name)
            let frame = combatVFXRenderer.projectedIntentFrame(in: arView, clipped: false)
            if registry.entity(for: .enemyActor) != nil {
                intentChecks.append(["cue": name, "insideViewport": frame.map { arView.bounds.contains($0) } ?? false,
                    "clearance": combatVFXRenderer.intentClearanceDiagnostics()])
            }
            resetBattleCamera(animated: false)
        }
        let report: [String: Any] = ["scene": id.rawValue, "lookChanged": base != adjusted,
            "resetMatrixError": error, "resetFOVError": fovError,
            "resetButtonHidden": resetButtonHidden, "intents": intentChecks]
        try? JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys])
            .write(to: directory.appendingPathComponent("report.json"))
        print("C5_CAMERA_RESET \(report)")
    }

    /// Uses production loading, attack events and state reconciliation; isolated preview only.
    func runCombatEffectDiagnostics() async {
        guard let id = requestedSceneID, let arView,
              let actor = registry.entity(for: .enemyActor), let anchor = registry.entity(for: .enemySpawn) else { return }
        await environmentTask?.value
        let directory = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("CombatEffectDiagnostics/\(id.rawValue)")
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var checks: [[String: Any]] = []
        func capture(_ name: String) async {
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                arView.snapshot(saveToHDR: false) { image in
                    if let data = image?.jpegData(compressionQuality: 0.85) {
                        try? data.write(to: directory.appendingPathComponent(name + ".jpg"))
                    }
                    continuation.resume()
                }
            }
        }
        actorMotion.prepareEncounter()
        setDescentPresentation(.inactive, reducedMotion: false)
        setRewardPresentation(.inactive, reducedMotion: false)
        try? await Task.sleep(for: .milliseconds(500))
        let floor = combatVFXRenderer.effects.floor
        let bounds = actor.visualBounds(relativeTo: anchor)
        for effect in CombatEffectCatalog.required(floor: floor).sorted(by: { $0.rawValue < $1.rawValue }) {
            guard let model = combatVFXRenderer.effects.make(effect, size: min(1.5, bounds.extents.z * 0.45)) else {
                checks.append(["asset": effect.rawValue, "loaded": false]); continue
            }
            model.position = bounds.center + [max(1.0, bounds.extents.x * 0.65), -0.35, 0]
            anchor.addChild(model)
            try? await Task.sleep(for: .milliseconds(130))
            await capture("asset-" + effect.rawValue)
            checks.append(["asset": effect.rawValue, "loaded": true, "width": model.visualBounds(relativeTo: anchor).extents.x])
            model.removeFromParent()
        }
        var attackChecks: [[String: Any]] = []
        let actions: [(String, EnemyAction)] = [
            ("normal", .attack(name: "검증", damage: 12, isStrong: false)),
            ("heavy", .attack(name: "검증", damage: 32, isStrong: true)),
            ("counter", .expansion(name: "검증", action: .sequence([.directHits([24]), .counterExecute])))
        ]
        for (name, action) in actions {
            presentCombat(events: [.combat(.enemyActionStarted(action))], battleState: nil, reducedMotion: false)
            try? await Task.sleep(for: .milliseconds(300))
            setActorMotionSuspended(true)
            let before = combatVFXRenderer.attackDiagnostics
            await capture("attack-" + name)
            try? await Task.sleep(for: .milliseconds(150))
            let after = combatVFXRenderer.attackDiagnostics
            attackChecks.append(["name": name, "state": before,
                "pauseHeld": before["elapsed"] as? Double == after["elapsed"] as? Double])
            setActorMotionSuspended(false)
            try? await Task.sleep(for: .milliseconds(1250))
        }
        var base = CombatEngine(enemy: EnemyCatalog.recordsAdministrator).state
        base.phase = .playerTurn; base.turnNumber = 1
        for (name, shield) in [("general", RealityShieldState.general), ("absolute", .absolute)] {
            combatVFXRenderer.present([.shield(shield)], registry: registry, reducedMotion: false)
            try? await Task.sleep(for: .milliseconds(380))
            await capture("barrier-" + name)
        }
        combatVFXRenderer.present([.shield(.none)], registry: registry, reducedMotion: true)
        var cases: [(String, BattleState)] = []
        var state = base
        state.expansion.outputReduction = .init(multiplier: 0.75, expiresAfterTurn: 2)
        cases.append(("suppression", state))
        state = base
        state.expansion.flatAmplification = 8
        state.expansion.scheduledDamage = [.init(id: "later", name: "예약", damage: 16, dueEnemyTurn: 3),
            .init(id: "now", name: "집행", damage: 16, dueEnemyTurn: 1)]
        state.expansion.lockedSpells[.basicBarrier] = 3
        cases.append(("reused-status", state))
        if floor == 8 {
            state = base; state.currentEnemyIntent = .telegraph(name: "초점", upcomingActionName: "공격")
            cases.append(("focus", state))
        }
        if floor == 7 {
            state = base; state.enemy.normalBarrier = 20; state.expansion.retainsCorrectionBarrier = true
            cases.append(("axis", state))
        }
        if floor == 5 {
            state = base; state.expansion.enemyPreservation = .init(multiplier: 0.5, expiresAfterTurn: 2)
            cases.append(("preservation", state))
        }
        if floor == 1 || floor == 4 || floor == 5 {
            state = base; state.expansion.copyRecord = .init(spell: .basicBarrier, category: .defense)
            cases.append(("record", state))
        }
        for (name, state) in cases {
            combatStatusRenderer.present(state, registry: registry, reducedMotion: false)
            try? await Task.sleep(for: .milliseconds(370))
            await capture("status-" + name)
        }
        combatStatusRenderer.present(nil, registry: registry, reducedMotion: false)
        checks.append(["cleanup": anchor.findEntity(named: "DA_PERSISTENT_COMBAT_STATUS") == nil])
        // Pause midway through shield appearance, then settle immediately when motion is reduced.
        combatVFXRenderer.present([.shield(.general)], registry: registry, reducedMotion: false)
        try? await Task.sleep(for: .milliseconds(90))
        setActorMotionSuspended(true)
        let shieldBefore = combatVFXRenderer.shieldDiagnostics["scale"] as? [Float]
        try? await Task.sleep(for: .milliseconds(180))
        let shieldPauseHeld = shieldBefore == combatVFXRenderer.shieldDiagnostics["scale"] as? [Float]
        setActorMotionSuspended(false)
        combatVFXRenderer.present([.shield(.general)], registry: registry, reducedMotion: true)
        let shieldReducedSettled = combatVFXRenderer.shieldDiagnostics["settled"] as? Bool ?? false
        presentCombat(events: [.combat(.enemyActionStarted(.attack(name: "검증", damage: 12, isStrong: false)))],
            battleState: nil, reducedMotion: false)
        try? await Task.sleep(for: .milliseconds(200))
        combatVFXRenderer.present([], registry: registry, reducedMotion: true)
        let reducedRemovedStrike = combatVFXRenderer.attackDiagnostics["hasStrike"] as? Bool == false
        var terminal = base; terminal.phase = .victory; terminal.enemy.normalBarrier = 20
        let terminalCues = RealityCombatPresentationMapper.cues(for: [], battleState: terminal)
        combatVFXRenderer.present(terminalCues, registry: registry, reducedMotion: true)
        let terminalRemovedShield = combatVFXRenderer.shieldDiagnostics["visible"] as? Bool == false
        let playbackStart = Date().timeIntervalSince1970
        var flightSamples: [[String: Any]] = []
        for (name, action) in actions {
            presentCombat(events: [.combat(.enemyActionStarted(action))], battleState: nil, reducedMotion: false)
            let start = Date()
            while Date().timeIntervalSince(start) < 1.5 {
                try? await Task.sleep(for: .milliseconds(20))
                flightSamples.append(["action": name, "time": Date().timeIntervalSince(start),
                    "projectile": combatVFXRenderer.attackDiagnostics])
            }
        }
        let report: [String: Any] = ["scene": id.rawValue, "floor": floor, "complete": true,
            "playbackStart": playbackStart, "flightSamples": flightSamples,
            "assets": checks, "attacks": attackChecks,
            "lifecycle": ["shieldPauseHeld": shieldPauseHeld, "shieldReducedSettled": shieldReducedSettled,
                "reducedRemovedStrike": reducedRemovedStrike, "terminalRemovedShield": terminalRemovedShield]]
        try? JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys])
            .write(to: directory.appendingPathComponent("report.json"))
    }

    /// Captures the full attack arc through the same event entry point used by battle.
    /// Kept separate from the quick asset check: one impact frame cannot reveal a bad return pose.
    func runAttackMotionDiagnostics() async {
        guard let id = requestedSceneID, let arView,
              let actor = registry.entity(for: .enemyActor) else { return }
        await environmentTask?.value
        let directory = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("AttackMotionDiagnostics/\(id.rawValue)/\(graphicsQuality.rawValue)")
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        func joints(_ entity: Entity) -> [[Float]] {
            var result: [[Float]] = []
            if let model = entity as? ModelEntity {
                result = model.jointTransforms.map {
                    [$0.rotation.vector.x, $0.rotation.vector.y, $0.rotation.vector.z, $0.rotation.vector.w,
                     $0.translation.x, $0.translation.y, $0.translation.z]
                }
            }
            return result + entity.children.flatMap { joints($0) }
        }
        func startAttack(strong: Bool) {
            presentCombat(events: [.combat(.enemyActionStarted(.attack(
                name: strong ? "강공격 검증" : "공격 검증", damage: 12, isStrong: strong)))],
                battleState: nil, reducedMotion: false)
        }
        func capture(_ name: String) async -> Bool {
            await withCheckedContinuation { continuation in
                arView.snapshot(saveToHDR: false) { image in
                    guard let data = image?.jpegData(compressionQuality: 0.86) else {
                        continuation.resume(returning: false); return
                    }
                    do {
                        try data.write(to: directory.appendingPathComponent(name + ".jpg"), options: .atomic)
                        continuation.resume(returning: true)
                    } catch { continuation.resume(returning: false) }
                }
            }
        }
        actorMotion.prepareEncounter()
        setDescentPresentation(.inactive, reducedMotion: false)
        setRewardPresentation(.inactive, reducedMotion: false)
        try? await Task.sleep(for: .milliseconds(500))
        let initialRoot = actor.transform.matrix
        var runs: [[String: Any]] = []
        for strong in [false, true] {
            guard !Task.isCancelled else { return }
            actorMotion.prepareEncounter()
            try? await Task.sleep(for: .milliseconds(180))
            let baseline = joints(actor)
            let name = strong ? "heavy" : "normal"
            var frames: [[String: Any]] = []
            let ready = await capture(name + "-00-ready")
            frames.append(["phase": "ready", "file": name + "-00-ready.jpg", "snapshot": ready,
                           "motion": actorMotion.attackDiagnostics, "joints": baseline])
            let beginning = Date()
            startAttack(strong: strong)
            let samples: [(String, Double)] = strong
                ? [("anticipation", 0.18), ("windup", 0.38), ("release", 0.54), ("impact", 0.62),
                   ("followthrough", 0.78), ("recovery", 1.04), ("settled", 1.28), ("idle", 1.50)]
                : [("anticipation", 0.12), ("windup", 0.28), ("release", 0.40), ("impact", 0.46),
                   ("followthrough", 0.59), ("recovery", 0.78), ("settled", 0.96), ("idle", 1.20)]
            for (index, sample) in samples.enumerated() {
                let wait = sample.1 - Date().timeIntervalSince(beginning)
                if wait > 0 { try? await Task.sleep(for: .seconds(wait)) }
                guard !Task.isCancelled else { return }
                let sampleTime = Date().timeIntervalSince(beginning)
                let currentJoints = joints(actor)
                let state = actorMotion.attackDiagnostics
                let file = "\(name)-\(String(format: "%02d", index + 1))-\(sample.0)"
                let available = await capture(file)
                frames.append(["phase": sample.0, "targetSeconds": sample.1,
                               "sampleSeconds": sampleTime, "snapshot": available, "file": file + ".jpg",
                               "motion": state, "projectile": combatVFXRenderer.attackDiagnostics,
                               "joints": currentJoints,
                               "jointMotionObserved": currentJoints != baseline,
                               "finiteJoints": currentJoints.flatMap { $0 }.allSatisfy(\.isFinite)])
            }
            runs.append(["attack": name, "frames": frames, "rootUnchanged": actor.transform.matrix == initialRoot])
            try? await Task.sleep(for: .milliseconds(250))
        }
        // Uninterrupted playback is also recorded externally with simctl recordVideo.
        // No snapshot work competes with animation during this second pass.
        let playbackStart = Date().timeIntervalSince1970
        var continuousSamples: [[String: Any]] = []
        for strong in [false, true, false, true] {
            startAttack(strong: strong)
            let start = Date()
            while Date().timeIntervalSince(start) < (strong ? 1.65 : 1.35) {
                try? await Task.sleep(for: .milliseconds(40))
                continuousSamples.append(["strong": strong,
                    "sincePlaybackStart": Date().timeIntervalSince1970 - playbackStart,
                    "motion": actorMotion.attackDiagnostics,
                    "projectile": combatVFXRenderer.attackDiagnostics])
            }
        }
        let wait = EnemyAction.expansion(name: "예약 집행 검증", action: .wait)
        let execution = EnemyActionPresentation(action: wait, resolvedEvents: [
            .combat(.scheduledDamageExecuted(name: "예약 집행 검증", damage: 32))])
        presentCombat(events: [.combat(.enemyActionStarted(wait))], battleState: nil,
                      reducedMotion: false, enemyActionPresentation: execution)
        try? await Task.sleep(for: .milliseconds(350))
        let scheduledMotion = actorMotion.attackDiagnostics["currentMotion"] as? String ?? "missing"
        let scheduledWindup = await capture("scheduled-windup")
        try? await Task.sleep(for: .milliseconds(200))
        let scheduledImpact = await capture("scheduled-impact")
        try? await Task.sleep(for: .seconds(1))
        startAttack(strong: false)
        try? await Task.sleep(for: .milliseconds(220))
        setActorMotionSuspended(true)
        try? await Task.sleep(for: .milliseconds(100))
        let paused = joints(actor)
        try? await Task.sleep(for: .milliseconds(250))
        let pauseHeld = paused == joints(actor)
        setActorMotionSuspended(false)
        try? await Task.sleep(for: .seconds(1.2))
        actorMotion.setReducedMotion(true)
        // The renderer applies the new frozen idle pose on the next frame.
        // Compare two settled poses, not the outgoing animated pose.
        try? await Task.sleep(for: .milliseconds(100))
        let reduced = joints(actor)
        try? await Task.sleep(for: .milliseconds(250))
        let reducedHeld = reduced == joints(actor)
        actorMotion.setReducedMotion(false)
        actorMotion.prepareEncounter()
        let report: [String: Any] = ["scene": id.rawValue, "quality": graphicsQuality.rawValue,
            "camera": activeCameraName ?? "", "jointCount": joints(actor).count,
            "missingRoles": missingEntityRoles.map(\.rawValue), "runs": runs,
            "continuousPlaybackStartEpoch": playbackStart, "continuousPlaybackCount": 4,
            "continuousSamples": continuousSamples,
            "scheduledExecution": ["motion": scheduledMotion,
                "expectedHeavyAttack": scheduledMotion == "heavyAttack",
                "windupSnapshot": scheduledWindup, "impactSnapshot": scheduledImpact],
            "pauseHeld": pauseHeld, "reducedMotionHeld": reducedHeld,
            "restoredVisibility": actor.isEnabled, "complete": true]
        try? JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys])
            .write(to: directory.appendingPathComponent("report.json"), options: .atomic)
        print("C5_ATTACK_MOTION_DIAGNOSTICS \(id.rawValue) \(graphicsQuality.rawValue) complete")
    }

    func runExpansionDiagnostics() async {
        guard let id = requestedSceneID, let arView else { return }
        let preset = requestedCameraPreset
        let directory = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("ExpansionDiagnostics/\(id.rawValue)/\(graphicsQuality.rawValue)-\(preset.rawValue)")
        do { try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true) }
        catch { return }
        await environmentTask?.value
        func joints(_ entity: Entity?) -> [[Float]] {
            guard let entity else { return [] }
            var result: [[Float]] = []
            if let model = entity as? ModelEntity {
                result += model.jointTransforms.map {
                    [$0.rotation.vector.x, $0.rotation.vector.y, $0.rotation.vector.z, $0.rotation.vector.w,
                     $0.translation.x, $0.translation.y, $0.translation.z]
                }
            }
            return result + entity.children.flatMap { joints($0) }
        }
        func capture(_ name: String) async {
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                arView.snapshot(saveToHDR: false) { image in
                    if let data = image?.pngData() { try? data.write(to: directory.appendingPathComponent(name + ".png")) }
                    continuation.resume()
                }
            }
        }
        try? await Task.sleep(for: .milliseconds(350))
        let actor = registry.entity(for: .enemyActor)
        let before = joints(actor)
        // Gate diagnostics represent the post-victory flow; the defeated actor is absent.
        if preset == .descentInput { actor?.isEnabled = false }
        await capture("ready")
        var animated: [[Float]] = []
        var lifecycle: [String: Any] = [:]
        if preset == .battle {
            actorMotion.play("attack")
            try? await Task.sleep(for: .milliseconds(500))
            animated = joints(actor)
            await capture("attack")
            actorMotion.setReducedMotion(true)
            try? await Task.sleep(for: .milliseconds(200))
            await capture("reduced-motion")
            actorMotion.setReducedMotion(false)
            actorMotion.play("death")
            try? await Task.sleep(for: .milliseconds(350))
            await capture("fracture")
            actorMotion.setSuspended(true)
            let pausedOpacity = actor?.children.first?.components[OpacityComponent.self]?.opacity ?? 1
            try? await Task.sleep(for: .milliseconds(200))
            lifecycle["deathPaused"] = pausedOpacity == actor?.children.first?.components[OpacityComponent.self]?.opacity
            actorMotion.setSuspended(false)
            try? await Task.sleep(for: .milliseconds(900))
            lifecycle["deathOpacity"] = actor?.children.first?.components[OpacityComponent.self]?.opacity ?? 1
            lifecycle["deathDisabled"] = actor?.children.first?.isEnabled == false
            await capture("death")
            synchronizeCombatState(nil, reducedMotion: false)
            setEnemyPreviewVisible(true)
            lifecycle["hiddenAfterDialogueReset"] = actor?.isEnabled == false
            actorMotion.setReducedMotion(true)
            lifecycle["hiddenAfterMotionSettingChange"] = actor?.children.first?.isEnabled == false
            await capture("after-defeat-dialogue")
            actorMotion.prepareEncounter()
            lifecycle["restartOpacity"] = actor?.children.first?.components[OpacityComponent.self]?.opacity ?? 0
        } else if preset == .descentInput {
            progressionVFXRenderer.prepareMiddleDoorPreview(sceneID: id)
            let doorFrame = registry.entity(named: "F08B_Door_Frame")
            let frameClosed = doorFrame?.transform.matrix
            let platformRoles: [RealityEntityRole] = [.descentStele, .descentPedestal]
            let platforms = platformRoles.compactMap { registry.entity(for: $0) }
            let platformBase = platforms.map { $0.transform.matrix }
            var stable = true
            for state: RealityDescentPresentationState in [.ready, .drawing, .failed] {
                setDescentPresentation(state, reducedMotion: false)
                try? await Task.sleep(for: .milliseconds(250))
                stable = stable && platformBase == platforms.map { $0.transform.matrix }
            }
            lifecycle["fixedInputPlatforms"] = stable
            setDescentPresentation(.approved, reducedMotion: false)
            try? await Task.sleep(for: .milliseconds(800))
            await capture("door-opening")
            lifecycle["doorOpeningCompleted"] = await waitForDescentDoorOpening()
            lifecycle["fixedPlatformsAfterApproval"] = platformBase == platforms.map { $0.transform.matrix }
            setDescentPresentation(.open, reducedMotion: false)
            try? await Task.sleep(for: .milliseconds(100))
            await capture("door-open")
            try? await Task.sleep(for: .seconds(2))
            await capture("door-open-later")
            if let frameClosed {
                lifecycle["fixedFrameUnchanged"] = frameClosed == doorFrame?.transform.matrix
                setDescentPresentation(.ready, reducedMotion: false)
                try? await Task.sleep(for: .milliseconds(100))
                await capture("door-reset")
                setDescentPresentation(.approved, reducedMotion: true)
                await capture("door-reduced-motion")
            }
        }
        if preset == .rewardSelection {
            let lidNames = ["Left", "Center", "Right"].map { "F08B_RewardSlot_\($0)Lid" }
            let lift = registry.entity(named: "F08B_RewardPedestal_CentralLift")
            if let stand = registry.entity(for: .rewardStand), let root = registry.root {
                lifecycle["pedestalWidth"] = stand.visualBounds(relativeTo: root).extents.x
            }
            setRewardPresentation(.inactive, reducedMotion: true)
            let closedLids = lidNames.compactMap { registry.entity(named: $0)?.transform.matrix }
            let closedLift = lift?.transform.matrix
            await capture("reward-closed")
            setRewardPresentation(.appearing, reducedMotion: false)
            try? await Task.sleep(for: .seconds(1))
            await capture("reward-opening")
            lifecycle["appearanceCompleted"] = await waitForRewardAppearance()
            setRewardPresentation(.choosing, reducedMotion: false)
            let openLids = lidNames.compactMap { registry.entity(named: $0)?.transform.matrix }
            lifecycle["movingLidCount"] = zip(closedLids, openLids).filter { $0 != $1 }.count
            lifecycle["liftMoved"] = closedLift != lift?.transform.matrix
            await capture("reward-open")
            setRewardPresentation(.resolving(selectedIndex: 1), reducedMotion: false)
            try? await Task.sleep(for: .milliseconds(500))
            let selected = registry.entity(for: .rewardScrollCenter)
            let acquired = selected?.transform.matrix
            func poseDelta() -> Float {
                guard let acquired, let actual = selected?.transform.matrix else { return .infinity }
                return (0..<4).flatMap { column in (0..<4).map { row in abs(acquired[column][row] - actual[column][row]) } }.max() ?? 0
            }
            await capture("reward-acquired")
            setRewardPresentation(.resolved(selectedIndex: 1), reducedMotion: false)
            lifecycle["completionPoseMaxDelta"] = poseDelta()
            lifecycle["completionKeepsSelectedPose"] = poseDelta() < 0.0001
            try? await Task.sleep(for: .milliseconds(500))
            lifecycle["completionDoesNotReplay"] = poseDelta() < 0.0001
            setRewardPresentation(.resolved(selectedIndex: 1), reducedMotion: false)
            lifecycle["restorationDoesNotReplay"] = poseDelta() < 0.0001
            lifecycle["discardedRewardsHidden"] = registry.entity(for: .rewardScrollLeft)?.isEnabled == false
                && registry.entity(for: .rewardScrollRight)?.isEnabled == false
            await capture("reward-complete")
            setRewardPresentation(.inactive, reducedMotion: true)
            lifecycle["closedPoseRestored"] = closedLids == lidNames.compactMap { registry.entity(named: $0)?.transform.matrix }
                && closedLift == lift?.transform.matrix
            setRewardPresentation(.appearing, reducedMotion: true)
            lifecycle["reducedMotionCompleted"] = await waitForRewardAppearance()
            setRewardPresentation(.choosing, reducedMotion: true)
        }
        let rewardModelCount = [RealityEntityRole.rewardScrollLeft, .rewardScrollCenter, .rewardScrollRight]
            .filter { role in
                guard let holder = registry.entity(for: role) else { return false }
                return finalRewardModelTransforms[role] != nil && !holder.children.isEmpty
            }.count
        let expectedRewardCount = requestedFinalRewardTiers?.count ?? 0
        let report: [String: Any] = ["scene": id.rawValue, "quality": graphicsQuality.rawValue,
            "rewardModelCount": rewardModelCount, "expectedRewardCount": expectedRewardCount,
            "camera": activeCameraName ?? "", "preset": preset.rawValue,
            "lifecycle": lifecycle,
            "fieldOfView": cameraEntity?.camera.fieldOfViewInDegrees ?? 0,
            "missingRoles": missingEntityRoles.map(\.rawValue),
            "jointCount": before.count, "jointMotionObserved": before != animated && !animated.isEmpty,
            "environmentReady": arView.environment.lighting.resource != nil,
            "actorPresent": actor != nil,
            "rewardReady": preset != .rewardSelection || (isRewardAppearanceComplete && rewardModelCount == expectedRewardCount)]
        do {
            try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys])
                .write(to: directory.appendingPathComponent("report.json"))
            print("C5_EXPANSION_DIAGNOSTICS \(id.rawValue) \(preset.rawValue) complete")
        } catch { print("C5_EXPANSION_DIAGNOSTICS error \(error)") }
    }
}
#endif
