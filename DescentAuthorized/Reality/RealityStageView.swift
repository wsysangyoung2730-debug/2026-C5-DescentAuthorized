import RealityKit
import SwiftUI

enum LoadingScreenContext: Equatable {
    case expansion(Int)
    case startup
    case floor10
    case floor9
    case floor8

    init(sceneID: FloorSceneID) {
        switch sceneID {
        case .floor10ClosedOffice:
            self = .floor10
        case .floor09ArchiveRedesign:
            self = .floor9
        case .floor08ResidueIsolation, .floor08AdministratorObservatory:
            self = .floor8
        case .floor07CoordinateResidue, .floor07CoordinateAdministrator: self = .expansion(7)
        case .floor06CausalityResidue, .floor06CausalityAdministrator: self = .expansion(6)
        case .floor05MemoryOmissionResidue, .floor05OriginalMemoryAdministrator: self = .expansion(5)
        case .floor04SignatureMimicResidual, .floor04RejectionExecutionResidual, .floor04ResponsibilityAuditAdministrator: self = .expansion(4)
        case .floor03ConsentCustodianResidual, .floor03QuarantineEnforcerResidual, .floor03VoluntaryQuarantineAdministrator: self = .expansion(3)
        case .floor02OverloadResidual, .floor02BackflowBlockerResidual, .floor02SealMaintenanceAdministrator: self = .expansion(2)
        case .floor01IdentityComparisonResidual, .floor01ExitReviewResidual, .floor01FinalAuthorizationAdministrator: self = .expansion(1)
        }
    }

    var backgroundImageName: String {
        switch self {
        case .expansion(7): "LoadingFloor07"
        case .expansion(6): "LoadingFloor06"
        case .expansion(5): "LoadingFloor05"
        case .expansion(4): "LoadingFloor04"
        case .expansion(3): "LoadingFloor03"
        case .expansion(2): "LoadingFloor02"
        case .expansion(1): "LoadingFloor01"
        case .startup, .expansion: "LoadingMain"
        case .floor10: "LoadingFloor10"
        case .floor9: "LoadingFloor09"
        case .floor8: "LoadingFloor08"
        }
    }
}

struct SceneRetryLoadingPresentation: Equatable {
    let context: LoadingScreenContext
    var progress: Double
    let tip: String
}

enum LoadingTipCatalog {
    private static let general = [
        "문양은 정확하게 그릴수록 주문 효과가 강해집니다.",
        "정해진 획 수를 지켜야 주문이 정상적으로 완성됩니다.",
        "남은 마나와 행동 횟수를 확인한 뒤 주문을 선택하십시오.",
        "적의 다음 행동은 화면 상단의 의도 표시에서 확인할 수 있습니다."
    ]

    private static let floor9 = [
        "일반 방벽은 체력보다 먼저 피해를 흡수합니다.",
        "방벽 관통 주문은 적의 일반 방벽을 무너뜨리는 데 효과적입니다.",
        "강력한 주문은 여러 획과 행동 횟수를 요구할 수 있습니다.",
        "적의 강한 공격이 예고되면 방어 주문을 준비하십시오.",
        "말소 구역을 통과한 획은 추가 마나를 요구합니다.",
        "전투가 길어질수록 마나 관리가 중요해집니다.",
        "선택하지 않은 주문 기록은 복원 절차가 끝나면 말소됩니다.",
        "두루마리의 등급과 주문 유형을 확인한 뒤 선택하십시오.",
        "복원한 주문은 이후 전투와 하강 절차에 영향을 줄 수 있습니다.",
        "하강문은 승인 문양이 정확히 완성되어야 열립니다.",
        "하강 승인 문양은 층이 내려갈수록 복잡해집니다.",
        "문이 열리는 동안에는 하강 절차가 완료될 때까지 기다리십시오."
    ]

    private static let floor8 = [
        "절대 방벽이 유지되는 동안에는 공격 피해가 차단됩니다.",
        "봉인 해제는 절대 방벽의 충전을 제거할 수 있습니다."
    ]

    static func randomTip(
        for context: LoadingScreenContext,
        excluding currentTip: String? = nil
    ) -> String {
        let candidates: [String]
        switch context {
        case .startup, .floor10:
            candidates = general
        case .floor9:
            candidates = general + floor9
        case .floor8, .expansion:
            candidates = general + floor9 + floor8
        }
        let alternatives = candidates.filter { $0 != currentTip }
        return alternatives.randomElement() ?? candidates.first ?? general[0]
    }
}

struct LoadingScreenView: View {
    let context: LoadingScreenContext
    let progress: Double
    let tip: String
    @State private var displayedTip: String

    init(context: LoadingScreenContext, progress: Double, tip: String) {
        self.context = context
        self.progress = progress
        self.tip = tip
        _displayedTip = State(initialValue: tip)
    }

    private var normalizedProgress: Double {
        min(max(progress, 0), 1)
    }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.45)) { timeline in
            GeometryReader { proxy in
                ZStack {
                    Image(context.backgroundImageName)
                        .resizable()
                        .scaledToFill()
                        .frame(width: proxy.size.width, height: proxy.size.height)
                        .clipped()

                    LinearGradient(
                        colors: [.clear, .black.opacity(0.76)],
                        startPoint: .center,
                        endPoint: .bottom
                    )

                    VStack(spacing: 14) {
                        Spacer()

                        HStack(alignment: .lastTextBaseline, spacing: 24) {
                            Text("Tip : \(displayedTip)")
                                .font(.system(size: 18, weight: .medium))
                                .lineLimit(2)
                                .contentTransition(.opacity)
                                .animation(.easeInOut(duration: 0.55), value: displayedTip)

                            Spacer(minLength: 24)

                            Text(loadingText(at: timeline.date))
                                .font(.system(size: 34, weight: .regular))
                                .monospacedDigit()
                        }

                        GeometryReader { progressProxy in
                            ZStack(alignment: .leading) {
                                Rectangle()
                                    .fill(.white.opacity(0.28))
                                Rectangle()
                                    .fill(.white)
                                    .frame(
                                        width: progressProxy.size.width * normalizedProgress
                                    )
                            }
                        }
                        .frame(height: 10)
                        .animation(.linear(duration: 0.22), value: normalizedProgress)
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 34)
                    .padding(.bottom, 30)
                }
            }
        }
        .background(Color.black)
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .task(id: context) {
            displayedTip = tip
            while !Task.isCancelled {
                do {
                    try await Task.sleep(for: .seconds(5))
                } catch {
                    return
                }
                guard !Task.isCancelled else { return }
                let nextTip = LoadingTipCatalog.randomTip(
                    for: context,
                    excluding: displayedTip
                )
                withAnimation(.easeInOut(duration: 0.55)) {
                    displayedTip = nextTip
                }
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("로딩 중. \(displayedTip)")
        .accessibilityValue("\(Int(normalizedProgress * 100))퍼센트")
    }

    private func loadingText(at date: Date) -> String {
        let dotCount = Int(date.timeIntervalSinceReferenceDate / 0.45) % 3 + 1
        return "Loading" + String(repeating: ".", count: dotCount)
    }
}

struct RealityStageView: View {
    let sceneID: FloorSceneID
    var cameraPreset: RealityCameraPreset = .main
    var erasureZones: [ErasureZone] = []
    var reducedMotion = false
    @ObservedObject var controller: RealitySceneController
    let onReturnToTitle: (() -> Void)?
    @State private var loadingTip: String

    init(
        sceneID: FloorSceneID,
        cameraPreset: RealityCameraPreset = .main,
        erasureZones: [ErasureZone] = [],
        reducedMotion: Bool = false,
        controller: RealitySceneController,
        onReturnToTitle: (() -> Void)? = nil
    ) {
        self.sceneID = sceneID
        self.cameraPreset = cameraPreset
        self.erasureZones = erasureZones
        self.reducedMotion = reducedMotion
        self.controller = controller
        self.onReturnToTitle = onReturnToTitle
        let context = LoadingScreenContext(sceneID: sceneID)
        _loadingTip = State(initialValue: LoadingTipCatalog.randomTip(for: context))
    }

    var body: some View {
        ZStack {
            RealityARView(
                sceneID: sceneID,
                cameraPreset: cameraPreset,
                erasureZones: erasureZones,
                reducedMotion: reducedMotion,
                controller: controller
            )
                .ignoresSafeArea()

            switch controller.loadState {
            case let .ready(readySceneID) where readySceneID == sceneID:
                EmptyView()
            case let .failed(failedSceneID, message) where failedSceneID == sceneID:
                statusOverlay(
                    icon: "exclamationmark.triangle",
                    title: "장면을 불러오지 못했습니다",
                    detail: message
                )
            default:
                LoadingScreenView(
                    context: loadingContext,
                    progress: displayedLoadingProgress,
                    tip: loadingTip
                )
            }
        }
        .background(Color.black)
        .onChange(of: sceneID) { _, newSceneID in
            let context = LoadingScreenContext(sceneID: newSceneID)
            loadingTip = LoadingTipCatalog.randomTip(for: context)
        }
    }

    private var loadingContext: LoadingScreenContext {
        LoadingScreenContext(sceneID: sceneID)
    }

    private var displayedLoadingProgress: Double {
        guard controller.loadState == .loading(sceneID) else { return 0 }
        return controller.loadingProgress
    }

    private func statusOverlay(icon: String?, title: String, detail: String?) -> some View {
        ZStack {
            Color(red: 0.03, green: 0.04, blue: 0.06).opacity(0.92)
            VStack(spacing: 11) {
                if let icon {
                    Image(systemName: icon)
                        .font(.system(size: 24, weight: .medium))
                        .foregroundStyle(Color(red: 0.77, green: 0.27, blue: 0.25))
                } else {
                    ProgressView().tint(Color(red: 0.48, green: 0.36, blue: 0.83))
                }
                Text(title)
                    .font(.system(size: 14, weight: .semibold, design: .monospaced))
                    .foregroundStyle(Color(red: 0.85, green: 0.89, blue: 0.91))
                if let detail {
                    Text(detail)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(Color(red: 0.49, green: 0.55, blue: 0.61))
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 420)
                }

                HStack(spacing: 12) {
                    Button("다시 시도") {
                        controller.load(sceneID: sceneID, cameraPreset: cameraPreset)
                    }
                    .buttonStyle(.borderedProminent)

                    if let onReturnToTitle {
                        Button("타이틀로", action: onReturnToTitle)
                            .buttonStyle(.bordered)
                    }
                }
                .tint(DAColor.magic)
                .padding(.top, 12)
            }
            .padding(24)
        }
    }
}

private struct RealityARView: UIViewRepresentable {
    @EnvironmentObject private var appSettings: AppSettings
    let sceneID: FloorSceneID
    let cameraPreset: RealityCameraPreset
    let erasureZones: [ErasureZone]
    let reducedMotion: Bool
    let controller: RealitySceneController

    func makeUIView(context: Context) -> ARView {
        let view = ARView(frame: .zero, cameraMode: .nonAR, automaticallyConfigureSession: false)
        view.environment.background = .color(.black)
        view.renderOptions.insert(.disableMotionBlur)
        controller.attach(to: view)
        synchronizePresentation()
        return view
    }

    func updateUIView(_ uiView: ARView, context: Context) {
        controller.attach(to: uiView)
        synchronizePresentation()
    }

    private func synchronizePresentation() {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("--final-tour") {
            switch controller.loadState { case .idle: break; default: return }
        }
        #endif
        var quality = appSettings.graphicsQuality
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("--floor9-preview") {
            if ProcessInfo.processInfo.arguments.contains("--graphics-medium") { quality = .medium }
            if ProcessInfo.processInfo.arguments.contains("--entrance") { controller.setEnemyPreviewVisible(false) }
            if ProcessInfo.processInfo.arguments.contains("--graphics-low") { quality = .low }
            if ProcessInfo.processInfo.arguments.contains("--graphics-high") { quality = .high }
        }
        #endif
        controller.setGraphicsQuality(quality)
        switch controller.loadState {
        case let .failed(failedSceneID, _) where failedSceneID == sceneID:
            // Keep the error visible until the player explicitly retries.
            break
        default:
            controller.load(sceneID: sceneID, cameraPreset: cameraPreset)
        }
        controller.setEnemyIdleMotion(reducedMotion: reducedMotion)
        controller.setErasureZones(erasureZones)
    }
}


#if DEBUG
/// Isolated asset review, entered only with --floor9-preview. Does not advance a save.
struct Floor9MotionPreview: View {
    private var sceneID: FloorSceneID {
        let args = ProcessInfo.processInfo.arguments
        if let index = args.firstIndex(of: "--final-room"), args.indices.contains(index + 1),
           let id = FloorSceneID(rawValue: args[index + 1]), FinalSceneContract.contract(for: id) != nil { return id }
        for (flag, scene): (String, FloorSceneID) in [
            ("--floor7-residue", .floor07CoordinateResidue), ("--floor7-boss", .floor07CoordinateAdministrator),
            ("--floor6-residue", .floor06CausalityResidue), ("--floor6-boss", .floor06CausalityAdministrator),
            ("--floor5-residue", .floor05MemoryOmissionResidue), ("--floor5-boss", .floor05OriginalMemoryAdministrator)
        ] where args.contains(flag) { return scene }
        if args.contains("--floor10") { return .floor10ClosedOffice }
        if args.contains("--floor8-residue") { return .floor08ResidueIsolation }
        if args.contains("--floor8-boss") { return .floor08AdministratorObservatory }
        return .floor09ArchiveRedesign
    }
    @StateObject private var controller = RealitySceneController()
    @State private var camera: RealityCameraPreset = ProcessInfo.processInfo.arguments.contains("--main") ? .main : ProcessInfo.processInfo.arguments.contains("--descent")
        ? .descentInput : (ProcessInfo.processInfo.arguments.contains("--boss") ? .battle : .rewardSelection)
    @State private var replay = 0
    @State private var reducedMotion = false

    var body: some View {
        RealityStageView(sceneID: sceneID, cameraPreset: camera,
                         reducedMotion: reducedMotion, controller: controller, onReturnToTitle: {})
            .overlay(alignment: .top) {
                HStack(spacing: 16) {
                    Button("보스") { camera = .battle }
                    Button("두루마리") { camera = .rewardSelection }
                    Button("하강문") { camera = .descentInput }
                    Button("다시 보기") { replay += 1 }
                    Toggle("동작 줄이기", isOn: $reducedMotion).fixedSize()
                }
                .buttonStyle(.borderedProminent)
                .padding(12).background(.ultraThinMaterial)
            }
            .task(id: "\(camera.rawValue)-\(replay)-\(reducedMotion)") {
                while !controller.isReady(sceneID: sceneID, cameraPreset: camera) {
                    if Task.isCancelled { return }
                    if case .failed = controller.loadState { return }
                    do { try await Task.sleep(for: .milliseconds(30)) } catch { return }
                }
                if ProcessInfo.processInfo.arguments.contains("--room-warmup-diagnostics") {
                    await controller.runRoomWarmupDiagnostics()
                    return
                }
                if ProcessInfo.processInfo.arguments.contains("--final-tour") {
                    await controller.runFinalTourDiagnostics()
                    return
                }
                if ProcessInfo.processInfo.arguments.contains("--combat-effect-diagnostics") {
                    await controller.runCombatEffectDiagnostics()
                    return
                }
                if ProcessInfo.processInfo.arguments.contains("--attack-motion-diagnostics") {
                    await controller.runAttackMotionDiagnostics()
                    return
                }
                if ProcessInfo.processInfo.arguments.contains("--ambient-diagnostics") {
                    await controller.runObservatoryAmbientDiagnostics()
                    return
                }
                if ProcessInfo.processInfo.arguments.contains("--render-diagnostics") {
                    await controller.runDeviceRenderDiagnostics()
                    return
                }
                if ProcessInfo.processInfo.arguments.contains("--camera-reset-diagnostics") {
                    controller.setBattleCameraInteractionEnabled(true)
                    await controller.runBattleCameraResetDiagnostics()
                    return
                }
                controller.setRewardPresentation(.inactive, reducedMotion: reducedMotion)
                controller.setDescentPresentation(camera == .descentInput ? .ready : .inactive,
                                                  reducedMotion: reducedMotion)
                if camera == .rewardSelection {
                    if let contract = FinalSceneContract.contract(for: sceneID) {
                        let progress = ExpansionProgress(floorNumber: contract.floor, stage: .reward)
                        let candidates = progress.rewardSite.map { RewardCatalog.candidates(for: $0, learned: []) }
                            ?? RewardCatalog.candidates(forFloorNumber: contract.floor)
                        controller.configureFinalRewardCandidates(candidates)
                    }
                    controller.setRewardPresentation(.appearing, reducedMotion: reducedMotion)
                    if await controller.waitForRewardAppearance(), !Task.isCancelled {
                        controller.setRewardPresentation(.choosing, reducedMotion: reducedMotion)
                    }
                }
                if ProcessInfo.processInfo.arguments.contains("--expansion-diagnostics") {
                    await controller.runExpansionDiagnostics()
                }
            }
    }
}
#endif
