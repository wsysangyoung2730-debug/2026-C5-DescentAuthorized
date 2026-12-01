import SwiftUI

enum PostgameDestination: String, Hashable, Identifiable {
    case records, floors
    var id: Self { self }
}

struct PostgameButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline)
            .padding(.horizontal, 14)
            .frame(minHeight: 44)
            .foregroundStyle(DAColor.gold)
            .background(DAColor.panel.opacity(0.96), in: .rect(cornerRadius: 6))
            .overlay {
                RoundedRectangle(cornerRadius: 6)
                    .strokeBorder(DAColor.gold.opacity(0.65), lineWidth: 1)
                    .allowsHitTesting(false)
            }
            .brightness(configuration.isPressed ? 0.12 : 0)
    }
}

struct ActOneRecordsView: View {
    @EnvironmentObject private var gameSession: GameSessionStore
    var body: some View {
        ScrollView {
            VStack(spacing: 24) {
                Image(systemName: "trophy")
                    .font(.largeTitle)
                    .accessibilityHidden(true)
                if let best = gameSession.actOneRecords.bestCentiseconds {
                    Text("개인 최고 기록").font(.headline)
                    ActOneTimeLabel(centiseconds: best)
                        .accessibilityIdentifier("actOne.best")
                    if let last = gameSession.actOneRecords.lastClear {
                        LabeledContent("최근 기록", value: ActOneTimeLabel.formatted(last.centiseconds))
                            .monospacedDigit()
                            .foregroundStyle(DAColor.body)
                            .accessibilityIdentifier("actOne.latest")
                    if last.playerID == nil {
                        Text("최근 기록은 이 기기에 저장됐습니다. Game Center에 로그인한 상태에서 새 회차를 시작하면 순위표에도 기록할 수 있습니다.")
                            .font(.footnote)
                            .foregroundStyle(DAColor.secondary)
                    }
                    }
                } else {
                    Text("아직 측정된 완주 기록이 없습니다")
                        .font(.title3.bold())
                    Text("처음부터 시작해 1층 최종 승인을 마치면 시간이 기록됩니다.")
                        .foregroundStyle(DAColor.body)
                }
                Divider().overlay(DAColor.gold.opacity(0.5))
                ActOneLeaderboardButton()
            }
            .multilineTextAlignment(.center)
            .frame(maxWidth: 540)
            .padding(28)
            .background(DAColor.panel, in: .rect(cornerRadius: 10))
            .padding(24)
            .frame(maxWidth: .infinity)
        }
        .defaultScrollAnchor(.center, for: .alignment)
        .background(DAColor.background)
        .foregroundStyle(DAColor.gold)
        .navigationTitle("제1막 클리어 기록")
        .navigationBarTitleDisplayMode(.inline)
        .tint(DAColor.gold)
    }
}

struct ActOneClearResultView: View {
    let clear: ActOneClear?
    let bestCentiseconds: Int?
    let onClose: () -> Void

    var body: some View {
        ScrollView {
            VStack(spacing: 18) {
                if let clear {
                    if clear.isPersonalBest {
                        Text("NEW RECORD")
                            .font(.headline.weight(.heavy))
                            .tracking(2)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 6)
                            .background(DAColor.gold, in: Capsule())
                            .foregroundStyle(.black)
                            .accessibilityLabel("신기록")
                            .accessibilityIdentifier("actOne.newRecord")
                    }
                    Text(clear.previousBestCentiseconds == nil ? "제1막 첫 완주 기록" : "제1막 클리어")
                        .font(.title.bold()).accessibilityAddTraits(.isHeader)
                    ActOneTimeLabel(centiseconds: clear.centiseconds)
                    if clear.isPersonalBest, let previous = clear.previousBestCentiseconds {
                        Text("이전 최고 기록  \(ActOneTimeLabel.formatted(previous))")
                    } else if let bestCentiseconds {
                        Text("개인 최고 기록  \(ActOneTimeLabel.formatted(bestCentiseconds))")
                    }
                } else {
                    Text("제1막 클리어")
                        .font(.largeTitle.bold()).accessibilityAddTraits(.isHeader)
                    Text("처음부터 이어진 회차에서 완주 시간을 기록합니다.")
                }
                Button("메인으로", action: onClose)
                    .buttonStyle(PostgameButtonStyle())
                    .padding(.top, 12)
                    .accessibilityIdentifier("actOne.returnHome")
            }
            .monospacedDigit()
            .multilineTextAlignment(.center)
            .padding(32)
            .frame(maxWidth: .infinity)
        }
        .defaultScrollAnchor(.center, for: .alignment)
        .foregroundStyle(DAColor.gold)
        .background(DAColor.background)
        .accessibilityIdentifier("actOne.clearResult")
    }
}

private struct ActOneTimeLabel: View {
    let centiseconds: Int

    static func formatted(_ time: Int) -> String {
        String(format: "%02ld:%02ld:%02ld.%02ld",
               time / 360_000, time / 6_000 % 60, time / 100 % 60, time % 100)
    }

    var body: some View {
        Text(Self.formatted(centiseconds))
            .font(.system(size: 52, weight: .medium, design: .serif))
            .monospacedDigit()
            .lineLimit(1)
            .minimumScaleFactor(0.5)
            .accessibilityLabel("완주 시간")
            .accessibilityValue(Text(Self.formatted(centiseconds)))
    }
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
