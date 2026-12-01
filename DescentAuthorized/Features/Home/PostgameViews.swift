import SwiftUI

enum PostgameDestination: String, Hashable, Identifiable {
    case records, floors
    var id: Self { self }
}

struct TourFloorSelectionView: View {
    @State private var selectedFloor: Int?
    @State private var exploringRoom: FloorSevenTourRoom?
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
                            ForEach((1...10).reversed(), id: \.self) { floor in
                                floorButton(floor)
                            }
                        }

                        if let selectedFloor {
                            VStack(alignment: .leading, spacing: 9) {
                                Text("제\(selectedFloor)층 · 탐방할 방 선택")
                                    .font(.system(.headline, design: .serif))
                                    .foregroundStyle(gold)
                                    .accessibilityAddTraits(.isHeader)
                                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12),
                                                         count: typeSize.isAccessibilitySize || viewport.size.width < 440 ? 1 : 2),
                                          spacing: 10) {
                                    ForEach(rooms(on: selectedFloor)) { room in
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
                    if selected != nil && (typeSize.isAccessibilitySize || viewport.size.height < 400) {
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
            FloorSevenTourView(room: room) { exploringRoom = nil }
        }
        .tint(gold)
    }

    private func rooms(on floor: Int) -> [FloorSevenTourRoom] {
        floor == 7 ? FloorSevenTourRoom.allCases : []
    }

    private func floorButton(_ floor: Int) -> some View {
        let options = rooms(on: floor)
        let available = !options.isEmpty
        let selected = selectedFloor == floor
        return Button {
            if options.count == 1 {
                exploringRoom = options.first
            } else {
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.18)) {
                    selectedFloor = selected ? nil : floor
                }
            }
        } label: {
            VStack(spacing: 5) {
                Image(systemName: available ? "location.north.circle.fill" : "lock")
                    .font(.callout)
                    .accessibilityHidden(true)
                Text("제\(floor)층")
                    .font(.system(.title3, design: .serif, weight: .semibold))
                Text(available ? "좌표 교정 구역" : "준비 중")
                    .font(.footnote)
                    .multilineTextAlignment(.center)
            }
            .foregroundStyle(available ? gold : Color(white: 0.68))
            .padding(.horizontal, 5)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, minHeight: 78)
            .background {
                if available {
                    Image("PostgameBrassPlate")
                        .resizable(capInsets: EdgeInsets(top: 12, leading: 32, bottom: 12, trailing: 32))
                        .brightness(selected ? 0.07 : 0)
                        .accessibilityHidden(true)
                } else {
                    RoundedRectangle(cornerRadius: 5)
                        .fill(Color.black.opacity(0.55))
                        .strokeBorder(gold.opacity(0.22), lineWidth: 1)
                }
            }
        }
        .buttonStyle(.plain)
        .disabled(!available)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("tour.floor.\(floor)")
    }

    private func roomButton(_ room: FloorSevenTourRoom) -> some View {
        let isBoss = room == .boss
        let title = isBoss ? "보스방" : "잔류체방"
        return Button {
            exploringRoom = room
        } label: {
            HStack(spacing: 10) {
                Image(isBoss ? "TourBossPreview" : "TourResiduePreview")
                    .resizable()
                    .scaledToFill()
                    .frame(width: 92, height: 64)
                    .clipped()
                    .accessibilityHidden(true)
                Text(title)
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
        .accessibilityLabel(title)
        .accessibilityHint("제7층 \(title) 탐방 시작")
        .accessibilityIdentifier("tour.room.\(room.rawValue)")
    }
}
