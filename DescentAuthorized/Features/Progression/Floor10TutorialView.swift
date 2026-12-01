import SwiftUI

struct Floor10TutorialView: View {
    @EnvironmentObject private var appSettings: AppSettings
    @EnvironmentObject private var gameSession: GameSessionStore

    let sceneController: RealitySceneController
    @Binding var retryLoadingPresentation: SceneRetryLoadingPresentation?

    var body: some View {
        Group {
            if gameSession.progress.currentScene == .floor10MeetingRoom {
                InvestigationView(
                    sceneController: sceneController,
                    configuration: .floor10
                ) {
                    gameSession.send(.leaveMeetingRoom)
                }
            } else if gameSession.progress.currentScene == .floor10DescentDoor {
                descentDoorScene
            } else if gameSession.progress.currentScene == .floor10Office
                        || gameSession.progress.currentScene == .floor10GlyphArchive {
                sceneContent
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ZStack {
                    LinearGradient(
                        colors: [.clear, DAColor.background.opacity(0.2), DAColor.background.opacity(0.82)],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                    .ignoresSafeArea()
                    .allowsHitTesting(false)

                    sceneContent
                        .frame(width: contentWidth)
                        .frame(maxHeight: .infinity)
                        .padding(22)
                        .background(DAColor.panel.opacity(0.9))
                        .overlay(alignment: .leading) {
                            Rectangle().fill(DAColor.magic.opacity(0.65)).frame(width: 1)
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .trailing)
                }
            }
        }
        .onAppear { resetPresentationOutsideDescent() }
        .onChange(of: gameSession.progress.currentScene) { _, _ in
            resetPresentationOutsideDescent()
        }
    }

    @ViewBuilder
    private var sceneContent: some View {
        switch gameSession.progress.currentScene {
        case .floor10MeetingRoom:
            EmptyView()

        case .floor10Office:
            spellDiscovery(
                spell: SpellCatalog.afterglowErasure,
                code: "폐쇄 사무실",
                body: "찢어진 비상 시전 양식의 문자가 뜻으로 읽힌다. 기억에는 없지만 손은 획의 순서를 알고 있다."
            )

        case .floor10GlyphArchive:
            spellDiscovery(
                spell: SpellCatalog.riftSeverance,
                code: "문양 자료 구역",
                body: "훼손되지 않은 두 번째 공격 문양이 서류함 안쪽에 남아 있다. 아래층에 대비하려면 더 까다로운 서명을 익혀야 한다."
            )

        case .floor10TrainingWall:
            trainingScene

        case .floor10DescentDoor:
            EmptyView()

        default:
            EmptyView()
        }
    }

    private func spellDiscovery(
        spell: SpellDefinition,
        code: String,
        body: String
    ) -> some View {
        ScrollSpellLearningView(
            spell: spell,
            sourceCode: code,
            discoveryText: body,
            presentation: .floor10,
            tutorialSequence: spell.id == .afterglowErasure ? .afterglowDiscovery : nil,
            failureMechanic: tutorialMechanic(for: spell.id)
        ) { grade in
            gameSession.sendChecked(.completeScrollLearning(spell: spell.id, grade: grade))
        }
    }

    private var trainingScene: some View {
        let spell = trainingSpell
        return VStack(alignment: .leading, spacing: 14) {
            sceneCode("시전 시험 벽면")
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text("훈련 표적에 \(spell.name) 시전")
                        .font(.title2.weight(.semibold))
                    Text("가이드의 점을 순서대로 지나 문양을 완성한다.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Image(systemName: "scope")
                    .font(.title)
                    .foregroundStyle(.red)
            }

            trainingGuidance(for: spell)

            GlyphCastingPanel(
                spell: spell,
                inputPreference: appSettings.inputPreference,
                availableMana: 100,
                availableStrokes: 2,
                erasureZones: [],
                onCast: { submission in
                    guard submission.evaluation.succeeded else {
                        gameSession.send(.recordTutorialFailure(tutorialMechanic(for: spell.id)))
                        return
                    }
                    completeSpellTutorialIfActive(spell.id)
                    gameSession.send(.completeTraining(
                        spell: spell.id,
                        grade: submission.evaluation.grade
                    ))
                }
            )
            .frame(maxWidth: 760)
        }
        .onAppear {
            beginSpellTutorialIfNeeded(spell.id, step: tutorialTrainingStep(for: spell.id))
        }
        .onChange(of: gameSession.progress.tutorialProgress.requestedReplay) { _, replay in
            if replay == tutorialSequence(for: spell.id) {
                beginSpellTutorialIfNeeded(spell.id, step: tutorialTrainingStep(for: spell.id))
            }
        }
    }

    @ViewBuilder
    private func trainingGuidance(for spell: SpellDefinition) -> some View {
        let failures = gameSession.progress.tutorialProgress.failureCount(
            for: tutorialMechanic(for: spell.id)
        )
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: failures == 0 ? "hand.draw" : "lightbulb.max.fill")
                .foregroundStyle(failures == 0 ? Color.purple : DAColor.gold)
            VStack(alignment: .leading, spacing: 4) {
                Text(trainingGuidanceTitle(failures: failures))
                    .font(.subheadline.weight(.semibold))
                Text(trainingGuidanceMessage(failures: failures, spell: spell))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            if failures > 0 {
                Text("실패 \(failures)회")
                    .font(.caption2.monospaced().weight(.bold))
                    .foregroundStyle(.red.opacity(0.82))
            }
        }
        .padding(12)
        .background(.black.opacity(0.34), in: RoundedRectangle(cornerRadius: 8))
    }

    private func trainingGuidanceTitle(failures: Int) -> String {
        switch failures {
        case 0: "문양 입력"
        case 1: "시작점부터 다시 확인"
        default: "핵심점을 순서대로 통과"
        }
    }

    private func trainingGuidanceMessage(failures: Int, spell: SpellDefinition) -> String {
        switch failures {
        case 0:
            "밝은 시작점에서 손을 떼지 말고 가이드 선을 따라가십시오."
        case 1:
            "첫 입력 위치가 시작점 안에 있는지 확인한 뒤 천천히 그리십시오."
        default:
            "\(spell.requiredStrokes)개의 획을 구분하고, 각 획의 밝은 핵심점을 표시된 순서대로 지나십시오. 속도보다 정확도가 우선입니다."
        }
    }

    private func tutorialSequence(for spell: SpellID) -> TutorialSequenceID {
        spell == .afterglowErasure ? .afterglowDiscovery : .riftDiscovery
    }

    private func tutorialTrainingStep(for spell: SpellID) -> TutorialStepID {
        spell == .afterglowErasure ? .afterglowTraining : .riftTraining
    }

    private func tutorialMechanic(for spell: SpellID) -> TutorialMechanicID {
        spell == .afterglowErasure ? .afterglowDrawing : .riftDrawing
    }

    private func beginSpellTutorialIfNeeded(_ spell: SpellID, step: TutorialStepID) {
        let sequence = tutorialSequence(for: spell)
        let progress = gameSession.progress.tutorialProgress
        guard progress.shouldPresent(sequence), progress.activeSequence != sequence else { return }
        gameSession.send(.beginTutorial(sequence: sequence, step: step))
    }

    private func completeSpellTutorialIfActive(_ spell: SpellID) {
        let sequence = tutorialSequence(for: spell)
        guard gameSession.progress.tutorialProgress.activeSequence == sequence else { return }
        gameSession.send(.completeTutorialStep(
            step: tutorialTrainingStep(for: spell),
            next: nil
        ))
        gameSession.send(.completeTutorial(sequence))
    }

    private var descentDoorScene: some View {
        DescentDoorSceneView(
            configuration: .floor10,
            sceneController: sceneController,
            retryLoadingPresentation: $retryLoadingPresentation
        )
    }

    private var trainingSpell: SpellDefinition {
        if gameSession.progress.learnedSpells.contains(.riftSeverance),
           !gameSession.progress.completedTrainingSpells.contains(.riftSeverance) {
            return SpellCatalog.riftSeverance
        }
        return SpellCatalog.afterglowErasure
    }

    private func sceneCode(_ text: String) -> some View {
        Text(text)
            .font(.caption.monospaced().weight(.bold))
            .foregroundStyle(.purple)
    }

    private var contentWidth: CGFloat {
        switch gameSession.progress.currentScene {
        case .floor10TrainingWall: 760
        default: 500
        }
    }

    private func resetPresentationOutsideDescent() {
        guard gameSession.progress.currentScene != .floor10DescentDoor else { return }
        sceneController.resetProgressionPresentation(reducedMotion: appSettings.reducedMotion)
    }
}

struct EntranceScrollHint: View {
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

struct FloorEntrancePanel: View {
    @EnvironmentObject private var appSettings: AppSettings
    @EnvironmentObject private var gameFeedback: GameFeedbackManager

    @State private var isEntryButtonVisible = false

    let configuration: FloorEntranceConfiguration
    let action: () -> Void

    var body: some View {
        GeometryReader { proxy in
            let panelWidth = min(max(proxy.size.width * 0.42, 540), 680)

            ZStack(alignment: .trailing) {
                LinearGradient(
                    stops: [
                        .init(color: .clear, location: 0),
                        .init(color: DAColor.background.opacity(0.1), location: 0.42),
                        .init(color: DAColor.background.opacity(0.78), location: 1)
                    ],
                    startPoint: .leading,
                    endPoint: .trailing
                )
                .padding(.trailing, panelWidth)
                .allowsHitTesting(false)

                panel(width: panelWidth, viewportHeight: proxy.size.height)
            }
        }
        .ignoresSafeArea(edges: .bottom)
    }

    private func panel(width: CGFloat, viewportHeight: CGFloat) -> some View {
        ScrollView(showsIndicators: true) {
            VStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: 16) {
                    if let code = configuration.code {
                        Text(code)
                            .font(.caption.monospaced().weight(.bold))
                            .foregroundStyle(configuration.accent)
                    }

                    Text(configuration.title)
                        .font(.system(size: 34, weight: .semibold, design: .serif))
                        .foregroundStyle(FloorEntrancePalette.title)

                    Text(configuration.summary)
                        .font(.subheadline)
                        .foregroundStyle(DAColor.secondary)
                        .lineSpacing(6)
                        .fixedSize(horizontal: false, vertical: true)
                }

                divider.padding(.vertical, 22)

                Text("구역 상태")
                    .font(.system(size: 18, weight: .semibold, design: .serif))
                    .foregroundStyle(FloorEntrancePalette.brass)

                VStack(spacing: 0) {
                    ForEach(Array(configuration.statuses.enumerated()), id: \.offset) { index, status in
                        statusRow(status)
                        if index < configuration.statuses.count - 1 {
                            Rectangle()
                                .fill(DAColor.divider.opacity(0.6))
                                .frame(height: 1)
                                .padding(.leading, 56)
                        }
                    }
                }
                .padding(.horizontal, 12)
                .background(DAColor.card.opacity(0.48), in: RoundedRectangle(cornerRadius: 7))
                .overlay {
                    RoundedRectangle(cornerRadius: 7)
                        .stroke(FloorEntrancePalette.brass.opacity(0.28), lineWidth: 1)
                }
                .padding(.top, 12)

                divider.padding(.vertical, 22)

                confirmedSignal

                Spacer(minLength: 34)

                actionButton
                    .onScrollVisibilityChange(threshold: 0.5) { isEntryButtonVisible = $0 }
            }
            .padding(.horizontal, 32)
            .padding(.top, 34)
            .padding(.bottom, 30)
            .frame(minHeight: min(760, viewportHeight), alignment: .top)
        }
        .overlay(alignment: .topTrailing) {
            if !isEntryButtonVisible { EntranceScrollHint() }
        }
        .frame(width: width)
        .frame(maxHeight: .infinity)
        .background {
            ZStack {
                Image("Floor9PanelTexture")
                    .resizable()
                    .scaledToFill()
                    .opacity(0.22)
                LinearGradient(
                    colors: [FloorEntrancePalette.panelTop.opacity(0.96), DAColor.background.opacity(0.99)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            }
        }
        .overlay(alignment: .leading) {
            Rectangle()
                .fill(
                    LinearGradient(
                        colors: [configuration.accent.opacity(0.35), configuration.accent, FloorEntrancePalette.brass.opacity(0.4)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
                .frame(width: 2)
                .shadow(color: configuration.accent.opacity(0.7), radius: 7)
        }
        .overlay {
            Rectangle()
                .stroke(FloorEntrancePalette.brass.opacity(0.5), lineWidth: 1)
                .padding(8)
                .allowsHitTesting(false)
        }
        .clipped()
    }

    private func statusRow(_ status: FloorEntranceStatus) -> some View {
        HStack(spacing: 14) {
            Image(systemName: status.icon)
                .font(.system(size: 21, weight: .medium))
                .foregroundStyle(status.color)
                .frame(width: 34, height: 34)
                .background(status.color.opacity(0.08), in: Circle())
                .overlay { Circle().stroke(status.color.opacity(0.45), lineWidth: 1) }

            Text(status.title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(status.color)

            Spacer()

            Text(status.value)
                .font(.subheadline.monospaced())
                .foregroundStyle(status.valueColor)
        }
        .padding(.vertical, 12)
    }

    private var confirmedSignal: some View {
        ZStack(alignment: .trailing) {
            Image("Floor9DocumentStamp")
                .resizable()
                .scaledToFit()
                .frame(width: 90, height: 90)
                .opacity(0.15)

            VStack(alignment: .leading, spacing: 9) {
                Text(configuration.signalTitle)
                    .font(.system(size: 17, weight: .semibold, design: .serif))
                    .foregroundStyle(FloorEntrancePalette.brass)
                Text(configuration.signalBody)
                    .font(.subheadline)
                    .foregroundStyle(DAColor.secondary)
                    .lineSpacing(4)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.trailing, 62)
        }
        .padding(16)
        .background(DAColor.card.opacity(0.58), in: RoundedRectangle(cornerRadius: 5))
        .overlay {
            RoundedRectangle(cornerRadius: 5)
                .stroke(FloorEntrancePalette.brass.opacity(0.42), lineWidth: 1)
        }
    }

    private var actionButton: some View {
        Button {
            gameFeedback.playInterface(.confirm, settings: appSettings.settings)
            action()
        } label: {
            ZStack {
                Image(configuration.buttonAsset)
                    .resizable()
                    .scaledToFill()
                    .frame(height: 88)
                    .clipped()

                HStack(spacing: 16) {
                    Image(systemName: configuration.actionIcon)
                        .font(.system(size: 27, weight: .light))
                    Text(configuration.actionTitle)
                        .font(.system(size: 22, weight: .medium, design: .serif))
                }
                .foregroundStyle(FloorEntrancePalette.buttonText)
                .shadow(color: configuration.accent.opacity(0.5), radius: 5)
            }
            .frame(maxWidth: .infinity, minHeight: 88, maxHeight: 88)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(configuration.actionTitle)
    }

    private var divider: some View {
        Image("Floor9SectionDivider")
            .resizable()
            .scaledToFill()
            .frame(height: 16)
            .clipped()
            .opacity(0.72)
            .accessibilityHidden(true)
    }
}

struct FloorEntranceConfiguration {
    let code: String?
    let title: String
    let summary: String
    let accent: Color
    let statuses: [FloorEntranceStatus]
    let signalTitle: String
    let signalBody: String
    let buttonAsset: String
    let actionTitle: String
    let actionIcon: String

    static let floor10 = FloorEntranceConfiguration(
        code: "폐쇄 회의실",
        title: "기억보다 먼저 깨어난 문양",
        summary: "비상등과 손등의 흔적이 서로 다른 박자로 빛난다.\n출입문은 잠겼지만 관리 단말에는 하강 봉인 절차가 남아 있다.",
        accent: Color(red: 0.88, green: 0.34, blue: 0.78),
        statuses: [
            .init(icon: "lock.fill", title: "회의실 출입문", value: "잠김", color: Color(red: 0.72, green: 0.37, blue: 0.92)),
            .init(icon: "scope", title: "하강 봉인 절차", value: "대기", color: DAColor.attack),
            .init(icon: "desktopcomputer", title: "관리 단말", value: "응답 중", color: DAColor.defense)
        ],
        signalTitle: "확인된 단서",
        signalBody: "손등의 문양이 관리 단말보다 먼저 반응했다.",
        buttonAsset: "Floor10ExitButtonPlate",
        actionTitle: "회의실을 조사한다",
        actionIcon: "door.left.hand.open"
    )

    static let floor8 = FloorEntranceConfiguration(
        code: nil,
        title: "제0균열 관측 구역",
        summary: "깨진 모니터마다 기억침식 수치가 다른 값으로 반복된다.\n관측 본실은 금색 봉인문 뒤에 있고, 보호 절차실의 비상등만 켜져 있다.",
        accent: Color(red: 0.22, green: 0.78, blue: 0.96),
        statuses: [
            .init(icon: "lock.fill", title: "본실 봉인", value: "유지", color: FloorEntrancePalette.brass),
            .init(icon: "waveform.path.ecg.rectangle", title: "관측 장비", value: "83% 손실", color: DAColor.attack),
            .init(icon: "shield.fill", title: "보호 절차", value: "사용 가능", color: DAColor.defense)
        ],
        signalTitle: "확인된 신호",
        signalBody: "보호 절차실의 비상동력이 작동 중이다.",
        buttonAsset: "Floor8ProtectionButtonPlate",
        actionTitle: "관측 구역 진입",
        actionIcon: "shield.lefthalf.filled"
    )

    static let floor8Administrator = FloorEntranceConfiguration(
        code: "관측 본실",
        title: "관측 관리자 조우 준비",
        summary: "금빛 봉인이 해제되자 관측 본실의 장비가 다시 움직이기 시작한다.\n관리자와 조우하기 전에 출전 주문을 최종 확인해야 한다.",
        accent: Color(red: 0.48, green: 0.32, blue: 0.92),
        statuses: [
            .init(icon: "lock.open.fill", title: "본실 봉인", value: "해제", color: DAColor.defense),
            .init(icon: "eye.fill", title: "관측 관리자", value: "반응 감지", color: DAColor.magicGlow),
            .init(icon: "scroll.fill", title: "출전 주문", value: "확인 필요", color: FloorEntrancePalette.brass)
        ],
        signalTitle: "관리자 반응 확인",
        signalBody: "본실 중앙의 관측 장치가 침입자의 좌표를 고정하고 있다.",
        buttonAsset: "Floor8ProtectionButtonPlate",
        actionTitle: "관측 본실 입장하기",
        actionIcon: "door.left.hand.open"
    )

    static func expansionSealAccess(floorNumber: Int, playerHP: Int) -> FloorEntranceConfiguration {
        FloorEntranceConfiguration(
            code: ExpansionProgress(floorNumber: floorNumber).areaName,
            title: "잔류체 무력화",
            summary: "잔류체의 반응이 잦아들었다.\n관리자 구역으로 향하려면 남아 있는 봉인을 해제해야 한다.",
            accent: DAColor.gold,
            statuses: [
                .init(icon: "checkmark.seal.fill", title: "잔류체", value: "무력화", color: DAColor.defense),
                .init(icon: "heart.fill", title: "생명력 회복", value: "HP \(playerHP)", color: DAColor.attack),
                .init(icon: "lock.fill", title: "관리자 구역 봉인", value: "유지", color: FloorEntrancePalette.brass)
            ],
            signalTitle: "관리자 구역 접근",
            signalBody: "봉인문 앞에서 익힌 해제 문양을 재현하면 다음 구역으로 진입할 수 있다.",
            buttonAsset: "Floor8ProtectionButtonPlate",
            actionTitle: "관리자 구역 봉인문으로 이동",
            actionIcon: "door.left.hand.closed"
        )
    }

    static func lowerPreparation(current: ExpansionProgress) -> FloorEntranceConfiguration {
        let index = current.stage == .residualInvestigation ? 1 : current.residualIndex
        let enemy = ExpansionEnemyCatalog.enemy(floor: current.floorNumber, isBoss: current.showsBoss, residualIndex: index)
        let records = ExpansionInvestigationCatalog.records(for: current.floorNumber)
        let record = index == 0 ? records.first : records.last
        return FloorEntranceConfiguration(
            code: current.areaName,
            title: enemy?.name ?? current.areaName,
            summary: current.showsBoss ? "관리자 구역의 봉인이 해제되었다.\n출전 주문을 확인하고 심사에 맞선다." : record?.body ?? "조사를 마쳤습니다.",
            accent: current.showsBoss ? DAColor.magicGlow : DAColor.defense,
            statuses: [
                .init(icon: "checkmark.seal.fill", title: current.showsBoss ? "중앙문 봉인" : "조사 기록", value: current.showsBoss ? "해제" : "확인 완료", color: DAColor.defense),
                .init(icon: "heart.fill", title: "적 생명력", value: "\(enemy?.maxHP ?? 0)", color: DAColor.attack),
                .init(icon: "scroll.fill", title: "출전 주문", value: "최대 6개", color: FloorEntrancePalette.brass)
            ],
            signalTitle: "첫 행동 예고",
            signalBody: enemy?.pattern.first?.name ?? "잔류 반응 감지",
            buttonAsset: "Floor8ProtectionButtonPlate",
            actionTitle: "전투 시작 · 출전 가방 확인",
            actionIcon: "door.left.hand.open"
        )
    }

    static func expansionPreparation(
        floorNumber: Int,
        areaName: String,
        isBoss: Bool
    ) -> FloorEntranceConfiguration {
        let accent = isBoss
            ? Color(red: 0.48, green: 0.32, blue: 0.92)
            : Color(red: 0.22, green: 0.78, blue: 0.96)
        return FloorEntranceConfiguration(
            code: areaName,
            title: isBoss ? "제\(floorNumber)층 관리자 조우 준비" : "제\(floorNumber)층 잔류체 조우 준비",
            summary: isBoss
                ? "관리자 구역의 봉인이 해제되었다.\n구역에 입장하기 전에 출전 주문과 보호 대상을 최종 확인한다."
                : "구역 내부에서 관측 잔류 반응이 감지되었다.\n진입하기 전에 이번 전투에 사용할 주문을 준비한다.",
            accent: accent,
            statuses: [
                .init(
                    icon: isBoss ? "lock.open.fill" : "waveform.path.ecg",
                    title: isBoss ? "관리자 구역 봉인" : "잔류 반응",
                    value: isBoss ? "해제" : "감지",
                    color: isBoss ? DAColor.defense : DAColor.attack
                ),
                .init(
                    icon: "scroll.fill",
                    title: "출전 주문",
                    value: "확인 필요",
                    color: FloorEntrancePalette.brass
                ),
                .init(
                    icon: "shield.lefthalf.filled",
                    title: "보호 주문",
                    value: "선택 가능",
                    color: DAColor.defense
                )
            ],
            signalTitle: isBoss ? "관리자 신호 확인" : "잔류체 신호 확인",
            signalBody: isBoss
                ? "구역 안쪽에서 관리자의 관측 신호가 일정한 주기로 반복된다."
                : "전투 구역 안쪽에서 불안정한 잔류 마력 반응이 이어지고 있다.",
            buttonAsset: "Floor8ProtectionButtonPlate",
            actionTitle: isBoss ? "관리자 구역 입장하기" : "잔류체 구역 입장하기",
            actionIcon: "door.left.hand.open"
        )
    }
}

struct FloorEntranceStatus {
    let icon: String
    let title: String
    let value: String
    let color: Color
    var valueColor: Color { color }
}

private enum FloorEntrancePalette {
    static let brass = Color(red: 184 / 255, green: 139 / 255, blue: 77 / 255)
    static let title = Color(red: 224 / 255, green: 199 / 255, blue: 158 / 255)
    static let buttonText = Color(red: 232 / 255, green: 203 / 255, blue: 146 / 255)
    static let panelTop = Color(red: 12 / 255, green: 14 / 255, blue: 17 / 255)
}
