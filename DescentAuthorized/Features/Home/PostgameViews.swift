import SwiftUI

enum PostgameDestination: String, Hashable, Identifiable {
    case records, floors
    var id: Self { self }
}

struct TourFloorSelectionView: View {
    @State private var isExploring = false

    var body: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 132, maximum: 225), spacing: 12)], spacing: 12) {
                ForEach((1...10).reversed(), id: \.self) { floor in
                    let available = floor == 7
                    Button {
                        isExploring = true
                    } label: {
                        VStack(spacing: 8) {
                            Image(systemName: available ? "location.north.circle" : "lock")
                                .accessibilityHidden(true)
                            Text("제\(floor)층").font(.title3.bold())
                            Text(available ? "좌표 교정 구역" : "준비 중").font(.subheadline)
                        }
                        .foregroundStyle(available ? DAColor.gold : DAColor.secondary)
                        .frame(maxWidth: .infinity, minHeight: 108)
                        .background(DAColor.panel, in: .rect(cornerRadius: 8))
                        .overlay {
                            RoundedRectangle(cornerRadius: 8)
                                .strokeBorder(available ? DAColor.gold : DAColor.divider)
                        }
                    }
                    .buttonStyle(.plain)
                    .disabled(!available)
                    .accessibilityIdentifier("tour.floor.\(floor)")
                }
            }
            .padding(24)
            .frame(maxWidth: 860)
            .frame(maxWidth: .infinity)
        }
        .defaultScrollAnchor(.center, for: .alignment)
        .background(DAColor.background)
        .navigationTitle("탐방할 층 선택")
        .navigationBarTitleDisplayMode(.inline)
        .fullScreenCover(isPresented: $isExploring) {
            FloorSevenTourView { isExploring = false }
        }
        .tint(DAColor.gold)
    }
}
