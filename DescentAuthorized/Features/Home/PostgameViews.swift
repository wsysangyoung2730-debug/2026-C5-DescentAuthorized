import SwiftUI

enum PostgameDestination: String, Hashable, Identifiable {
    case records, floors
    var id: Self { self }
}

struct TourFloorSelectionView: View {
    @State private var selectedFloor: Int?
    @State private var exploringRoom: TourRoom?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize

    private let gold = Color(red: 0.93, green: 0.80, blue: 0.58)

    var body: some View {
        GeometryReader { viewport in
            let columns = typeSize.isAccessibilitySize ? 2 : (viewport.size.width >= 700 ? 5 : 3)
            ScrollViewReader { scroll in
                ScrollView {
                    VStack(spacing: 14) {
                        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: columns),
                                  spacing: 10) {
                            ForEach(TourFloor.all) { floor in
                                floorButton(floor)
                            }
                        }

                        if let floor = TourFloor.all.first(where: { $0.id == selectedFloor }) {
                            let roomColumns = typeSize.isAccessibilitySize || viewport.size.width < 440
                                ? 1 : (floor.rooms.count == 3 && viewport.size.width >= 840 ? 3 : 2)
                            VStack(alignment: .leading, spacing: 9) {
                                Text("제\(floor.id)층 · 탐방할 방 선택")
                                    .font(.system(.headline, design: .serif))
                                    .foregroundStyle(gold)
                                    .accessibilityAddTraits(.isHeader)
                                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: roomColumns),
                                          spacing: 10) {
                                    ForEach(floor.rooms) { room in
                                        roomButton(room)
                                    }
                                }
                            }
                            .id("tourRooms")
                            .transition(.opacity)
                        }
                    }
                    .frame(maxWidth: 880)
                    .padding(.horizontal, viewport.size.width >= 700 ? 40 : 20)
                    .padding(.vertical, 28)
                    .frame(maxWidth: .infinity)
                }
                .defaultScrollAnchor(.center, for: .alignment)
                .onChange(of: selectedFloor) { _, selected in
                    if selected != nil {
                        scroll.scrollTo("tourRooms", anchor: .bottom)
                    }
                }
            }
        }
        .background {
            Image("PostgameLedgerBackdrop").resizable().accessibilityHidden(true)
        }
        .navigationTitle("탐방할 층 선택")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarColorScheme(.dark, for: .navigationBar)
        .toolbarBackground(DAColor.background, for: .navigationBar)
        .toolbarBackground(.visible, for: .navigationBar)
        .fullScreenCover(item: $exploringRoom) { room in
            TourRoomView(sceneID: room.id) { exploringRoom = nil }
        }
        .tint(gold)
    }

    private func floorButton(_ floor: TourFloor) -> some View {
        let selected = selectedFloor == floor.id
        return Button {
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.18)) {
                selectedFloor = selected ? nil : floor.id
            }
        } label: {
            VStack(spacing: 5) {
                Image(systemName: selected ? "checkmark.circle.fill" : "location.north.circle")
                    .font(.callout)
                    .accessibilityHidden(true)
                Text("제\(floor.id)층")
                    .font(.system(.title3, design: .serif, weight: .semibold))
                Text(floor.area)
                    .font(.footnote)
                    .multilineTextAlignment(.center)
            }
            .foregroundStyle(gold)
            .padding(.horizontal, 5)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, minHeight: 78)
            .background {
                Image("PostgameBrassPlate")
                    .resizable(capInsets: EdgeInsets(top: 12, leading: 32, bottom: 12, trailing: 32))
                    .brightness(selected ? 0.07 : 0)
                    .accessibilityHidden(true)
            }
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("tour.floor.\(floor.id)")
    }

    private func roomButton(_ room: TourRoom) -> some View {
        Button {
            exploringRoom = room
        } label: {
            HStack(spacing: 10) {
                Image(decorative: room.preview)
                    .resizable()
                    .scaledToFill()
                    .frame(width: 92, height: 64)
                    .clipped()
                    .accessibilityHidden(true)
                Text(room.label)
                    .font(.system(.headline, design: .serif, weight: .semibold))
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(.footnote)
                    .accessibilityHidden(true)
            }
            .padding(.trailing, 14)
            .frame(maxWidth: .infinity, minHeight: 64, alignment: .leading)
            .foregroundStyle(gold)
            .background(Color(red: 0.065, green: 0.065, blue: 0.07))
            .overlay { Rectangle().strokeBorder(gold.opacity(0.65)) }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(room.label)
        .accessibilityHint("제\(room.floor)층 \(room.label) 탐방 시작")
        .accessibilityIdentifier(room.accessibilityID)
    }
}

private struct TourFloor: Identifiable {
    let id: Int
    let area: String
    let rooms: [TourRoom]

    static let all: [Self] = [
        .init(id: 10, area: "승인 관리 구역", rooms: [
            TourRoom(.floor10ClosedOffice, floor: 10, label: "폐쇄 사무실", preview: "LoadingFloor10")
        ]),
        .init(id: 9, area: "기록 관리 구역", rooms: [
            TourRoom(.floor09ArchiveRedesign, floor: 9, label: "보스방 · 중앙 기록실", name: "중앙 기록실",
                     preview: "Floor9AdministratorEncounter")
        ]),
        .init(id: 8, area: "관측 관리 구역", rooms: [
            TourRoom(.floor08ResidueIsolation, floor: 8, label: "잔류체방", name: "관측 잔류체 격리실", preview: "Floor8ResidualEncounter"),
            TourRoom(.floor08AdministratorObservatory, floor: 8, label: "보스방", name: "관측 관리자실", preview: "Floor8AdministratorEncounter")
        ])
    ] + (1...7).reversed().map { floor in
        var progress = ExpansionProgress(floorNumber: floor, stage: .residualEncounter)
        var rooms: [TourRoom] = []
        for index in 0..<progress.requiredResidualCount {
            progress.residualIndex = index
            if let room = TourRoom(encounter: progress) { rooms.append(room) }
        }
        progress.stage = .bossEncounter
        if let room = TourRoom(encounter: progress) { rooms.append(room) }
        return Self(id: floor, area: progress.areaName, rooms: rooms)
    }
}

private struct TourRoom: Identifiable {
    let id: FloorSceneID
    let floor: Int
    let label: String
    let name: String
    let preview: String

    init(_ id: FloorSceneID, floor: Int, label: String, name: String? = nil, preview: String) {
        self.id = id
        self.floor = floor
        self.label = label
        self.name = name ?? label
        self.preview = preview
    }

    init?(encounter: ExpansionProgress) {
        guard let narrative = ExpansionNarrative(progress: encounter),
              let scene = DemoScenePresentation.presentation(for: .demoComplete, expansion: encounter).floorSceneID,
              let enemy = ExpansionEnemyCatalog.enemy(floor: encounter.floorNumber, isBoss: narrative.isBoss,
                                                       residualIndex: encounter.residualIndex) else { return nil }
        let name = enemy.name + (narrative.isBoss ? "실" : "방")
        let label = narrative.isBoss ? "보스방" : (encounter.requiredResidualCount == 1 ? "잔류체방" : name)
        switch scene {
        case .floor07CoordinateResidue:
            self.init(scene, floor: 7, label: label, name: "좌표 교정 잔류체방", preview: "TourResiduePreview")
        case .floor07CoordinateAdministrator:
            self.init(scene, floor: 7, label: label, name: name, preview: "TourBossPreview")
        default:
            self.init(scene, floor: encounter.floorNumber, label: label, name: name, preview: narrative.backgroundAsset)
        }
    }

    var accessibilityID: String {
        switch id {
        case .floor07CoordinateResidue: "tour.room.residual"
        case .floor07CoordinateAdministrator: "tour.room.boss"
        default: "tour.room.\(id.rawValue)"
        }
    }
}

extension FloorSceneID {
    private static let tourTitles = Dictionary(uniqueKeysWithValues: TourFloor.all.flatMap { floor in
        floor.rooms.map { ($0.id, "제\(floor.id)층 · \($0.name)") }
    })

    var tourTitle: String { Self.tourTitles[self] ?? "층 탐방" }
}
