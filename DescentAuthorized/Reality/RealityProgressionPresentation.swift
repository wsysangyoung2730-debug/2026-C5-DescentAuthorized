import Foundation
import RealityKit
import Metal
import UIKit

enum RealityDescentPresentationState: Equatable, Sendable {
    case inactive
    case ready
    case drawing
    case failed
    case approved
    case open
}

enum RealityDescentTransitionTiming {
    static let interfaceFadeDuration: TimeInterval = 0.28
    static let doorOpeningAnimationDuration: TimeInterval = 2.2

    static let openStateHold: Duration = .milliseconds(2_400)
}

enum RealityRewardPresentationState: Equatable, Sendable {
    case inactive
    case appearing
    case choosing
    case resolving(selectedIndex: Int)
    case resolved(selectedIndex: Int)
}

enum RealityRewardTransitionTiming {
    // Both reward scenes are authored Z-up and describe a 30 fps, 66 frame emergence sequence.
    static let authoredFrameRate: Double = 30
    static let appearanceEndFrame: Double = 66
    static let interfaceFadeDuration: TimeInterval = 0.36
    static let scrollBaseDuration: TimeInterval = 1.72
    static let scrollStagger: TimeInterval = 0.18

    static var appearanceDuration: TimeInterval {
        appearanceEndFrame / authoredFrameRate
    }

    static func appearanceDelay(reducedMotion: Bool) -> Duration {
        .milliseconds(reducedMotion ? 20 : Int64(appearanceDuration * 1_000))
    }

    static func scrollDuration(at index: Int, reducedMotion: Bool) -> TimeInterval {
        reducedMotion ? 0.01 : scrollBaseDuration + Double(index) * scrollStagger
    }
}

@MainActor
final class RealityProgressionVFXRenderer {
    private var baseTransforms: [RealityEntityRole: Transform] = [:]
    private var doorControllerBaseTransforms: [String: Transform] = [:]
    private var doorOpeningTask: Task<Void, Never>?
    private var doorOpeningSuspended = false
    private var doorFallbackElapsed: TimeInterval = 0
    private var doorGeneration = 0
    private var doorState: RealityDescentPresentationState = .inactive
    private var doorPanels: [(entity: Entity, closed: Transform, travel: Float)] = []
    private var doorPortal: Entity?
    private var rectangularPortalMeshes = Set<ObjectIdentifier>()
    private var doorPortalClosed: Transform?
    private var doorReducedMotion = false
    private var isMiddleDoor = false
    private var irisLens: Entity?
    private var irisLensClosed = Transform.identity
    private var irisBlades: [(entity: Entity, closed: Transform, angle: Float)] = []
    private var transitionGeneration = 0
    private var rewardAppearanceTask: Task<Void, Never>?
    private var rewardIdleTask: Task<Void, Never>?
    private var rewardPresentationSuspended = false
    private var rewardAnimationControllers: [AnimationPlaybackController] = []
    private var authoredRewardPlayer: AuthoredRewardPlayer?
    private(set) var rewardMotionError: String?
    var onRewardAppearanceCompleted: (() -> Void)?

    func attach(to registry: RealityEntityRegistry, bundle: Bundle = .main) {
        stopRewardAnimations()
        doorGeneration += 1
        doorOpeningTask?.cancel()
        doorOpeningTask = nil
        doorFallbackElapsed = 0
        doorState = .inactive
        doorPanels.removeAll()
        irisLens = nil
        irisBlades.removeAll()
        doorPortal = nil
        rectangularPortalMeshes.removeAll()
        doorPortalClosed = nil
        authoredRewardPlayer?.cancel()
        authoredRewardPlayer = nil
        rewardMotionError = nil
        baseTransforms.removeAll()
        doorControllerBaseTransforms.removeAll()
        for role in controlledRoles {
            if let entity = registry.entity(for: role) {
                baseTransforms[role] = entity.transform
            }
        }
        if registry.descriptor?.rewardMotionAsset != nil {
            do {
                authoredRewardPlayer = try AuthoredRewardPlayer(registry: registry, bundle: bundle)
                authoredRewardPlayer?.setSuspended(rewardPresentationSuspended)
                authoredRewardPlayer?.close()
            }
            catch { rewardMotionError = "두루마리 모션 데이터 또는 장치 연결을 확인해 주세요: \(error.localizedDescription)" }
        }
        if let doorAnimation = registry.descriptor?.descentDoorAnimation {
            for name in doorAnimation.controllerNames {
                if let entity = registry.entity(named: name) {
                    doorControllerBaseTransforms[name] = entity.transform
                }
            }
            doorPortal = registry.entity(named: doorAnimation.portalSurfaceName)
            doorPortalClosed = doorPortal?.transform
            isMiddleDoor = doorAnimation.portalSurfaceName.hasPrefix("MID_")
            if !isMiddleDoor { installVeilMaterial() }
            if let lens = registry.entity(named: "FINAL_F02C_IrisLens") {
                irisLens = lens
                irisLensClosed = lens.transform
                for index in 0..<8 {
                    if let blade = registry.entity(named: "FINAL_F02C_IrisBlade_\(index)") {
                        irisBlades.append((blade, blade.transform, (Float(index) + 0.5) * .pi / 4))
                    }
                }
            }
            let openingWidth = doorPortal?.visualBounds(relativeTo: doorPortal?.parent).extents.x ?? 0
            let travel = max(doorAnimation.panelTravelDistance, openingWidth * 0.52)
            for (name, direction): (String, Float) in [(doorAnimation.leftPanelName, -1), (doorAnimation.rightPanelName, 1)] {
                if let entity = registry.entity(named: name) {
                    doorPanels.append((entity, entity.transform, direction * travel))
                }
            }
        }
    }

    private static let veilShader: CustomMaterial.SurfaceShader? = {
        guard let device = MTLCreateSystemDefaultDevice(), let library = device.makeDefaultLibrary() else { return nil }
        return CustomMaterial.SurfaceShader(named: "descentVeil", in: library)
    }()

    private func installVeilMaterial() {
        guard let portal = doorPortal else { return }
        let material: any Material
        if let shader = Self.veilShader, var veil = try? CustomMaterial(surfaceShader: shader, lightingModel: .unlit) {
            veil.faceCulling = .none
            veil.custom.value = SIMD4<Float>(doorReducedMotion ? 0 : 1, 0, 0, 0)
            material = veil
        } else {
            material = UnlitMaterial(color: UIColor(red: 0.065, green: 0.08, blue: 0.11, alpha: 1))
        }
        func apply(_ entity: Entity) {
            if var model = entity.components[ModelComponent.self] {
                if !rectangularPortalMeshes.contains(ObjectIdentifier(entity)) {
                    let bounds = model.mesh.bounds
                    let axes = [0, 1, 2].sorted { bounds.extents[$0] > bounds.extents[$1] }
                    let u = axes[0], v = axes[1]
                    var vertices = [SIMD3<Float>]()
                    for corner: SIMD2<Float> in [[0, 0], [1, 0], [1, 1], [0, 1]] {
                        var point = bounds.center
                        point[u] = bounds.min[u] + corner.x * bounds.extents[u]
                        point[v] = bounds.min[v] + corner.y * bounds.extents[v]
                        vertices.append(point)
                    }
                    var mesh = MeshDescriptor(name: "RectangularDescentVeil")
                    mesh.positions = MeshBuffers.Positions(vertices)
                    mesh.textureCoordinates = MeshBuffers.TextureCoordinates([[0, 0], [1, 0], [1, 1], [0, 1]])
                    mesh.primitives = .triangles([0, 1, 2, 0, 2, 3])
                    if let rectangle = try? MeshResource.generate(from: [mesh]) {
                        model.mesh = rectangle
                        rectangularPortalMeshes.insert(ObjectIdentifier(entity))
                    }
                }
                model.materials = [material]
                entity.components.set(model)
            }
            entity.children.forEach(apply)
        }
        apply(portal)
    }

    func prepareMiddleDoorPreview(sceneID: FloorSceneID) {
        guard isMiddleDoor, let portal = doorPortal,
              let image = UIImage(named: "GatePreview_" + sceneID.rawValue)?.cgImage,
              let texture = try? TextureResource.generate(from: image, options: .init(semantic: .color)) else { return }
        var material = UnlitMaterial()
        material.color = .init(tint: .white, texture: .init(texture))
        material.faceCulling = .none
        func apply(_ entity: Entity) {
            if var model = entity.components[ModelComponent.self] {
                model.materials = [material]
                entity.components.set(model)
            }
            entity.children.forEach(apply)
        }
        apply(portal)
    }

    func presentDescent(
        _ state: RealityDescentPresentationState,
        registry: RealityEntityRegistry,
        reducedMotion: Bool
    ) {
        guard registry.root != nil else { return }
        doorReducedMotion = reducedMotion
        if !isMiddleDoor { installVeilMaterial() }
        transitionGeneration += 1
        let generation = transitionGeneration

        registry.setEnabled(state != .inactive || registry.descriptor?.sceneID.isExpansion == true, for: .descentStele)
        registry.setEnabled(state != .inactive || registry.descriptor?.sceneID.isExpansion == true, for: .descentPedestal)
        registry.setDoorOpen(state == .open)

        if state != .approved, state != .open {
            doorGeneration += 1
            doorOpeningTask?.cancel()
            doorOpeningTask = nil
            doorFallbackElapsed = 0
            restoreDoorControllers(in: registry)
        }

        if state == .open || (state == .approved && reducedMotion) {
            doorOpeningTask?.cancel()
            doorOpeningTask = nil
            applyDoorOpening(progress: 1, in: registry)
        } else if state == .approved && doorState != .approved && doorState != .open {
            doorFallbackElapsed = 0
            animateDoorOpening(in: registry)
        }
        doorState = state

        restore(.descentStele, in: registry)
        restore(.descentPedestal, in: registry)

        // Input feedback belongs to the glyph UI; architecture stays at its authored pose.
    }

    func presentReward(
        _ state: RealityRewardPresentationState,
        registry: RealityEntityRegistry,
        reducedMotion: Bool
    ) {
        guard registry.root != nil else { return }
        stopRewardAnimations()
        rewardAppearanceTask?.cancel()
        rewardAppearanceTask = nil
        rewardIdleTask?.cancel()
        rewardIdleTask = nil
        transitionGeneration += 1
        let generation = transitionGeneration
        let roles = rewardRoles

        // Completion and view restoration apply the final pose without replaying acquisition.
        if case let .resolved(selectedIndex) = state {
            for (index, role) in roles.enumerated() {
                guard let entity = registry.entity(for: role), var target = baseTransforms[role] else { continue }
                entity.stopAllAnimations(recursive: false)
                entity.isEnabled = index == selectedIndex
                if index == selectedIndex {
                    target.translation.z += reducedMotion ? 0 : 0.14
                    target.scale *= reducedMotion ? 1 : 1.08
                    entity.transform = target
                }
            }
            return
        }

        if registry.descriptor?.rewardMotionAsset != nil {
            presentAuthoredReward(state, registry: registry, reducedMotion: reducedMotion, generation: generation)
            return
        }

        restore(.rewardStand, in: registry)
        registry.setEnabled(state != .inactive || registry.descriptor?.sceneID.isExpansion == true, for: .rewardStand)
        for role in roles {
            restore(role, in: registry)
            registry.setEnabled(state != .inactive, for: role)
        }

        switch state {
        case .inactive:
            return
        case .appearing:
            if registry.descriptor?.sceneID.isExpansion != true {
                animateRewardStandAppearance(in: registry, reducedMotion: reducedMotion)
            }
            rewardAppearanceTask = Task { @MainActor [weak self] in
                guard let self,
                      await self.waitForRewardDelay(
                        RealityRewardTransitionTiming.scrollDuration(at: 2, reducedMotion: reducedMotion),
                        generation: generation
                      ) else { return }
                self.onRewardAppearanceCompleted?()
            }
            for (index, role) in roles.enumerated() {
                guard let entity = registry.entity(for: role), let base = baseTransforms[role] else { continue }
                var hidden = base
                hidden.translation.z -= reducedMotion ? 0 : 0.44
                hidden.scale *= reducedMotion ? 1 : 0.68
                entity.transform = hidden
                moveReward(entity,
                    to: base,
                    duration: RealityRewardTransitionTiming.scrollDuration(
                        at: index,
                        reducedMotion: reducedMotion
                    ),
                    timingFunction: .easeOut
                )
            }
        case .choosing:
            startRewardIdleMotion(in: registry, generation: generation, reducedMotion: reducedMotion)
        case let .resolving(selectedIndex), let .resolved(selectedIndex):
            for (index, role) in roles.enumerated() {
                guard let entity = registry.entity(for: role), let base = baseTransforms[role] else { continue }
                var destination = base
                if index == selectedIndex {
                    destination.translation.z += reducedMotion ? 0 : 0.14
                    destination.scale *= reducedMotion ? 1 : 1.08
                } else {
                    destination.translation.z -= reducedMotion ? 0 : 0.22
                    destination.scale = SIMD3(repeating: reducedMotion ? 0.01 : 0.04)
                }
                moveReward(entity,
                    to: destination,
                    duration: reducedMotion ? 0.01 : 0.42,
                    timingFunction: .easeInOut
                )
            }

            if case .resolved = state {
                disableDiscardedRewards(
                    selectedIndex: selectedIndex,
                    registry: registry,
                    generation: generation,
                    delay: reducedMotion ? 0 : 0.42
                )
            }
        }
    }

    func reset() {
        stopRewardAnimations()
        doorGeneration += 1
        doorOpeningTask?.cancel()
        doorOpeningTask = nil
        doorFallbackElapsed = 0
        doorState = .inactive
        doorPanels.removeAll()
        irisLens = nil
        irisBlades.removeAll()
        doorPortal = nil
        rectangularPortalMeshes.removeAll()
        doorPortalClosed = nil
        authoredRewardPlayer?.cancel()
        authoredRewardPlayer = nil
        rewardMotionError = nil
        rewardAppearanceTask?.cancel()
        rewardAppearanceTask = nil
        rewardIdleTask?.cancel()
        rewardIdleTask = nil
        transitionGeneration += 1
        baseTransforms.removeAll()
        doorControllerBaseTransforms.removeAll()
    }

    private func presentAuthoredReward(
        _ state: RealityRewardPresentationState,
        registry: RealityEntityRegistry,
        reducedMotion: Bool,
        generation: Int
    ) {
        guard let player = authoredRewardPlayer else { return }
        player.cancel()
        for role in rewardRoles {
            registry.entity(for: role)?.stopAllAnimations(recursive: false)
            registry.setEnabled(state != .inactive, for: role)
        }
        // The physical pedestal stays fixed and visible even before rewards appear.
        registry.setEnabled(true, for: .rewardStand)
        switch state {
        case .inactive:
            player.close()
        case .appearing:
            player.play(reducedMotion: reducedMotion) { [weak self] in
                guard let self, self.transitionGeneration == generation else { return }
                self.onRewardAppearanceCompleted?()
            }
        case .choosing:
            player.finish()
            captureScrollRestPose(in: registry)
            startRewardIdleMotion(in: registry, generation: generation, reducedMotion: reducedMotion)
        case let .resolving(index), let .resolved(index):
            player.finish()
            captureScrollRestPose(in: registry)
            for (slot, role) in rewardRoles.enumerated() {
                guard let entity = registry.entity(for: role), var target = baseTransforms[role] else { continue }
                // These roles point to scroll-local pivots, never the scene-offset HoleAnchor.
                if slot == index {
                    target.translation.z += reducedMotion ? 0 : 0.14
                    target.scale *= reducedMotion ? 1 : 1.08
                } else {
                    target.translation.z -= reducedMotion ? 0 : 0.22
                    target.scale *= 0.04
                }
                moveReward(entity, to: target,
                            duration: reducedMotion ? 0.01 : 0.42, timingFunction: .easeInOut)
            }
            if case .resolved = state {
                disableDiscardedRewards(selectedIndex: index, registry: registry,
                                        generation: generation, delay: reducedMotion ? 0.01 : 0.42)
            }
        }
    }

    private func captureScrollRestPose(in registry: RealityEntityRegistry) {
        for role in rewardRoles {
            if let entity = registry.entity(for: role) { baseTransforms[role] = entity.transform }
        }
    }

    private var controlledRoles: [RealityEntityRole] {
        [.descentStele, .descentPedestal, .rewardStand] + rewardRoles
    }

    private var rewardRoles: [RealityEntityRole] {
        [.rewardScrollLeft, .rewardScrollCenter, .rewardScrollRight]
    }

    private func restore(_ role: RealityEntityRole, in registry: RealityEntityRegistry) {
        guard let entity = registry.entity(for: role), let transform = baseTransforms[role] else { return }
        entity.stopAllAnimations(recursive: false)
        entity.transform = transform
    }

    private func restoreDoorControllers(in registry: RealityEntityRegistry) {
        irisLens?.transform = irisLensClosed
        for blade in irisBlades { blade.entity.transform = blade.closed }
        for (name, transform) in doorControllerBaseTransforms {
            guard let entity = registry.entity(named: name) else { continue }
            entity.stopAllAnimations(recursive: false)
            entity.transform = transform
        }
        if let name = registry.descriptor?.descentDoorAnimation?.portalSurfaceName {
            registry.entity(named: name)?.components.set(OpacityComponent(opacity: 0))
        }
    }

    func setDoorOpeningSuspended(_ suspended: Bool) {
        doorOpeningSuspended = suspended
    }

    func setRewardPresentationSuspended(_ suspended: Bool) {
        rewardPresentationSuspended = suspended
        authoredRewardPlayer?.setSuspended(suspended)
        rewardAnimationControllers.removeAll { $0.isComplete || !$0.isValid }
        for controller in rewardAnimationControllers {
            if suspended { controller.pause() } else { controller.resume() }
        }
    }

    private func stopRewardAnimations() {
        for controller in rewardAnimationControllers { controller.stop() }
        rewardAnimationControllers.removeAll()
    }

    private func moveReward(
        _ entity: Entity,
        to target: Transform,
        duration: TimeInterval,
        timingFunction: AnimationTimingFunction
    ) {
        rewardAnimationControllers.removeAll { $0.isComplete || !$0.isValid }
        let controller = entity.move(to: target, relativeTo: entity.parent,
                                     duration: duration, timingFunction: timingFunction)
        rewardAnimationControllers.append(controller)
        if rewardPresentationSuspended { controller.pause() }
    }

    private func waitForRewardDelay(_ duration: TimeInterval, generation: Int) async -> Bool {
        await waitForDescentPresentation(
            milliseconds: Int((duration * 1_000).rounded()),
            isSuspended: { self.rewardPresentationSuspended || UIApplication.shared.applicationState != .active },
            isCurrent: { self.transitionGeneration == generation }
        )
    }

    func waitForDoorOpening() async -> Bool {
        let generation = doorGeneration
        if let doorOpeningTask {
            // Includes iris doors, whose articulated pieces are not doorPanels.
            await doorOpeningTask.value
        } else if doorPanels.isEmpty {
            // Keep the remaining delay when a temporary cover cancels its waiter.
            // A missing articulated asset must not advance a hidden game either.
            let duration: TimeInterval = doorReducedMotion ? 0.28 : 1.867
            var previous = ProcessInfo.processInfo.systemUptime
            while !Task.isCancelled, generation == doorGeneration, doorFallbackElapsed < duration {
                do { try await Task.sleep(for: .milliseconds(16)) } catch { return false }
                guard !Task.isCancelled, generation == doorGeneration else { return false }
                let now = ProcessInfo.processInfo.systemUptime
                let delta = max(0, min(0.1, now - previous))
                previous = now
                if !doorOpeningSuspended && UIApplication.shared.applicationState == .active {
                    doorFallbackElapsed += delta
                }
            }
        }
        return !Task.isCancelled && generation == doorGeneration
            && (doorState == .approved || doorState == .open)
    }

    private func animateDoorOpening(in registry: RealityEntityRegistry) {
        guard registry.descriptor?.descentDoorAnimation != nil else { return }
        restoreDoorControllers(in: registry)
        doorOpeningTask = Task { @MainActor [weak self, weak registry] in
            var elapsed: TimeInterval = 0
            var previous = ProcessInfo.processInfo.systemUptime
            while !Task.isCancelled {
                guard let self, let registry else { return }
                let now = ProcessInfo.processInfo.systemUptime
                let delta = max(0, min(0.1, now - previous))
                previous = now
                if !self.doorOpeningSuspended && UIApplication.shared.applicationState == .active {
                    elapsed += delta
                    let progress = min(1, elapsed / RealityDescentTransitionTiming.doorOpeningAnimationDuration)
                    self.applyDoorOpening(progress: Float(progress), in: registry)
                    if progress >= 1 { return }
                }
                do { try await Task.sleep(for: .milliseconds(16)) } catch { return }
            }
        }
    }

    private func applyDoorOpening(progress: Float, in registry: RealityEntityRegistry) {
        guard registry.descriptor?.descentDoorAnimation != nil else { return }
        // A short release beat, then smooth acceleration and deceleration. No model swap.
        let t = max(0, min(1, (progress - 0.12) / 0.88))
        let eased = t * t * (3 - 2 * t)
        // Entities and bounds are resolved once at attachment, not every frame.
        if let lens = irisLens {
            let extensionPhase = min(1, progress / 0.32)
            var lensTransform = irisLensClosed
            lensTransform.translation.y -= 0.075 * extensionPhase * extensionPhase * (3 - 2 * extensionPhase)
            lens.transform = lensTransform
            let aperture = max(0, min(1, (progress - 0.26) / 0.74))
            let opening = aperture * aperture * (3 - 2 * aperture)
            for blade in irisBlades {
                var target = blade.closed
                target.rotation *= simd_quatf(angle: -opening * 1.1, axis: [0, 1, 0])
                // Retract into the barrel instead of ejecting oversized leaf fragments beyond the rim.
                target.scale *= 1 - 0.995 * opening
                target.translation.x += cos(blade.angle) * 0.015 * opening
                target.translation.z += sin(blade.angle) * 0.015 * opening
                blade.entity.transform = target
            }
        } else {
            for panel in doorPanels {
                var target = panel.closed
                target.translation.x += panel.travel * eased
                panel.entity.transform = target
            }
        }
        if let portal = doorPortal, var target = doorPortalClosed {
            // Authored closed state compresses the portal vertically; reveal it in place.
            target.scale.z = 1
            portal.transform = target
            portal.components.set(OpacityComponent(opacity: eased))
        }
    }

    private func animateRewardStandAppearance(
        in registry: RealityEntityRegistry,
        reducedMotion: Bool
    ) {
        guard let entity = registry.entity(for: .rewardStand),
              let base = baseTransforms[.rewardStand] else { return }
        var hidden = base
        hidden.translation.z -= reducedMotion ? 0 : 0.1
        hidden.scale *= reducedMotion ? 1 : 0.97
        entity.transform = hidden
        moveReward(entity,
            to: base,
            duration: reducedMotion ? 0.01 : 0.62,
            timingFunction: .easeOut
        )
    }

    private func startRewardIdleMotion(
        in registry: RealityEntityRegistry,
        generation: Int,
        reducedMotion: Bool
    ) {
        guard !reducedMotion else { return }
        let roles = rewardRoles
        rewardIdleTask = Task { @MainActor [weak self] in
            guard let self else { return }
            var isRaised = true
            while !Task.isCancelled, self.transitionGeneration == generation {
                for (index, role) in roles.enumerated() {
                    guard let entity = registry.entity(for: role),
                          var target = self.baseTransforms[role] else { continue }
                    target.translation.z += isRaised
                        ? 0.018 + Float(index) * 0.004
                        : -0.006
                    self.moveReward(entity,
                        to: target,
                        duration: 1.25,
                        timingFunction: .easeInOut
                    )
                }
                guard await self.waitForRewardDelay(1.25, generation: generation) else { return }
                isRaised.toggle()
            }
        }
    }

    private func pulse(
        _ role: RealityEntityRole,
        scale: Float,
        duration: TimeInterval,
        registry: RealityEntityRegistry
    ) {
        guard let entity = registry.entity(for: role), var target = baseTransforms[role] else { return }
        target.scale *= scale
        entity.move(to: target, relativeTo: entity.parent, duration: duration, timingFunction: .easeInOut)
    }

    private func shake(
        _ role: RealityEntityRole,
        registry: RealityEntityRegistry,
        generation: Int
    ) {
        guard let entity = registry.entity(for: role), let base = baseTransforms[role] else { return }
        var offset = base
        offset.translation.x += 0.035
        entity.move(to: offset, relativeTo: entity.parent, duration: 0.08, timingFunction: .easeInOut)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.09) { [weak self, weak entity] in
            guard let self, self.transitionGeneration == generation, let entity else { return }
            var opposite = base
            opposite.translation.x -= 0.035
            entity.move(to: opposite, relativeTo: entity.parent, duration: 0.1, timingFunction: .easeInOut)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.11) { [weak self, weak entity] in
                guard let self, self.transitionGeneration == generation, let entity else { return }
                entity.move(to: base, relativeTo: entity.parent, duration: 0.1, timingFunction: .easeOut)
            }
        }
    }

    private func disableDiscardedRewards(
        selectedIndex: Int,
        registry: RealityEntityRegistry,
        generation: Int,
        delay: TimeInterval
    ) {
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self, weak registry] in
            guard let self, self.transitionGeneration == generation, let registry else { return }
            for (index, role) in self.rewardRoles.enumerated() where index != selectedIndex {
                registry.setEnabled(false, for: role)
            }
        }
    }
}

// Reward rooms use sampled controller transforms. The scene is exported at
// frame 1 without USD time samples, so there is only one animation owner.
private struct AuthoredRewardMotion: Decodable {
    struct Track: Decodable {
        let entity: String
        let matrices: [[Float]] // Column-major, parent-local, matching the USD xform.
    }
    let fps: Double
    let frames: Int
    let tracks: [Track]
}

@MainActor
private final class AuthoredRewardPlayer {
    private struct Track {
        let entity: Entity
        let samples: [Transform]
    }
    private let tracks: [Track]
    private let fps: Double
    private let frames: Int
    private var task: Task<Void, Never>?
    private var generation = 0
    private var isSuspended = false
    private var playbackClock = CombatPresentationClock()

    init(registry: RealityEntityRegistry, bundle: Bundle) throws {
        guard let asset = registry.descriptor?.rewardMotionAsset,
              let url = bundle.url(forResource: asset.name, withExtension: "json", subdirectory: asset.directory) else {
            throw CocoaError(.fileNoSuchFile)
        }
        let data = try JSONDecoder().decode(AuthoredRewardMotion.self, from: Data(contentsOf: url))
        guard data.fps == 30, data.frames == 66, data.tracks.count == 13,
              Set(data.tracks.map(\.entity)).count == data.tracks.count else {
            throw CocoaError(.fileReadCorruptFile)
        }
        fps = data.fps
        frames = data.frames
        // All floors animate the complete authored hierarchy, including the lift
        // and three lids. Device placement is applied only to their common root.
        tracks = try data.tracks.map { track in
            guard let entity = registry.entity(named: track.entity),
                  track.matrices.count == data.frames else { throw CocoaError(.fileReadCorruptFile) }
            let samples = try track.matrices.map { values -> Transform in
                guard values.count == 16, values.allSatisfy(\.isFinite) else {
                    throw CocoaError(.fileReadCorruptFile)
                }
                return Transform(matrix: simd_float4x4(columns: (
                    SIMD4(values[0], values[1], values[2], values[3]),
                    SIMD4(values[4], values[5], values[6], values[7]),
                    SIMD4(values[8], values[9], values[10], values[11]),
                    SIMD4(values[12], values[13], values[14], values[15])
                )))
            }
            return Track(entity: entity, samples: samples)
        }
    }

    private static func matrix(_ values: [Float]) throws -> simd_float4x4 {
        guard values.count == 16, values.allSatisfy(\.isFinite) else { throw CocoaError(.fileReadCorruptFile) }
        return simd_float4x4(columns: (
            SIMD4(values[0], values[1], values[2], values[3]),
            SIMD4(values[4], values[5], values[6], values[7]),
            SIMD4(values[8], values[9], values[10], values[11]),
            SIMD4(values[12], values[13], values[14], values[15])))
    }

    func cancel() {
        generation += 1
        task?.cancel()
        task = nil
    }

    func setSuspended(_ suspended: Bool) {
        isSuspended = suspended
        playbackClock.setSuspended(suspended, at: ProcessInfo.processInfo.systemUptime)
    }

    func close() {
        cancel()
        apply(sample: 0)
    }

    func finish() {
        cancel()
        apply(sample: Double(frames - 1))
    }

    func play(reducedMotion: Bool, completion: @escaping @MainActor () -> Void) {
        close()
        if reducedMotion {
            finish()
            completion()
            return
        }
        let generation = generation
        task = Task { @MainActor [weak self] in
            guard let self else { return }
            let start = self.playbackClock.time(at: ProcessInfo.processInfo.systemUptime)
            while !Task.isCancelled, self.generation == generation {
                if !self.isSuspended, UIApplication.shared.applicationState == .active {
                    let elapsed = max(0, self.playbackClock.time(at: ProcessInfo.processInfo.systemUptime) - start)
                    let sample = min(elapsed * self.fps, Double(self.frames - 1))
                    self.apply(sample: sample)
                    if sample >= Double(self.frames - 1) {
                        completion()
                        return
                    }
                }
                do { try await Task.sleep(for: .milliseconds(16)) }
                catch { return }
            }
        }
    }

    private func apply(sample: Double) {
        let lower = min(Int(sample), frames - 1)
        let upper = min(lower + 1, frames - 1)
        let fraction = Float(sample - Double(lower))
        for track in tracks {
            let a = track.samples[lower]
            let b = track.samples[upper]
            track.entity.transform = Transform(
                scale: a.scale + (b.scale - a.scale) * fraction,
                rotation: simd_slerp(a.rotation, b.rotation, fraction),
                translation: a.translation + (b.translation - a.translation) * fraction
            )
        }
    }
}
