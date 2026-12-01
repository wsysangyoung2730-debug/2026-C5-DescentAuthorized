import SwiftUI

struct PostgameButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(.headline, design: .serif, weight: .semibold))
            .foregroundStyle(LedgerInk.gold)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 22)
            .padding(.vertical, 8)
            .frame(minHeight: 46)
            .background {
                Image("PostgameBrassPlate")
                    .resizable(capInsets: EdgeInsets(top: 12, leading: 32, bottom: 12, trailing: 32))
                    .accessibilityHidden(true)
            }
            .shadow(color: .black.opacity(0.55), radius: 2, y: 2)
            .contentShape(Rectangle())
            .brightness(configuration.isPressed ? 0.12 : 0)
            .opacity(isEnabled ? 1 : 0.65)
    }
}

struct ActOneRecordsView: View {
    @EnvironmentObject private var gameSession: GameSessionStore
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        RecordLedger {
            if let best = gameSession.actOneRecords.bestCentiseconds {
                RecordWingHeading(title: "개인 최고 기록")
                ActOneTimeLabel(centiseconds: best)
                    .accessibilityIdentifier("actOne.best")

                if let last = gameSession.actOneRecords.lastClear {
                    RecordTimeComparison(title: "최근 기록", centiseconds: last.centiseconds)
                        .accessibilityIdentifier("actOne.latest")
                    if last.playerID == nil {
                        Text("최근 기록은 이 기기에 저장됐습니다. Game Center에 로그인한 상태에서 새 회차를 시작하면 순위표에도 기록할 수 있습니다.")
                            .font(.footnote)
                            .foregroundStyle(LedgerInk.secondary)
                            .frame(maxWidth: 440)
                    }
                }
            } else {
                RecordWingHeading(title: "아직 측정된 완주 기록이 없습니다")
                Text("처음부터 시작해 1층 최종 승인을 마치면 시간이 기록됩니다.")
                    .foregroundStyle(LedgerInk.secondary)
            }

            LedgerRule()
            ActOneLeaderboardButton()
        }
        .navigationTitle("제1막 클리어 기록")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if !typeSize.isAccessibilitySize {
                ToolbarItem(placement: .principal) {
                    Text("제1막 클리어 기록")
                        .font(.system(.headline, design: .serif, weight: .semibold))
                        .foregroundStyle(LedgerInk.gold)
                        .accessibilityAddTraits(.isHeader)
                }
            }
        }
        .toolbarColorScheme(.dark, for: .navigationBar)
        .toolbarBackground(DAColor.background, for: .navigationBar)
        .toolbarBackground(.visible, for: .navigationBar)
        .tint(LedgerInk.gold)
    }
}

struct ActOneClearResultView: View {
    let clear: ActOneClear?
    let bestCentiseconds: Int?
    let onClose: () -> Void

    var body: some View {
        RecordLedger {
            if let clear {
                if clear.isPersonalBest {
                    Text("NEW RECORD")
                        .font(.system(.caption, design: .serif, weight: .bold))
                        .tracking(2)
                        .padding(.horizontal, 18)
                        .padding(.vertical, 5)
                        .foregroundStyle(LedgerInk.gold)
                        .background(Color(red: 0.17, green: 0.12, blue: 0.08))
                        .border(DAColor.gold.opacity(0.7))
                        .accessibilityLabel("신기록")
                        .accessibilityIdentifier("actOne.newRecord")
                }
                RecordWingHeading(title: clear.previousBestCentiseconds == nil ? "제1막 첫 완주 기록" : "제1막 클리어")
                ActOneTimeLabel(centiseconds: clear.centiseconds)
                if clear.isPersonalBest, let previous = clear.previousBestCentiseconds {
                    RecordTimeComparison(title: "이전 최고 기록", centiseconds: previous)
                } else if let bestCentiseconds {
                    RecordTimeComparison(title: "개인 최고 기록", centiseconds: bestCentiseconds)
                }
            } else {
                RecordWingHeading(title: "제1막 클리어")
                Text("처음부터 이어진 회차에서 완주 시간을 기록합니다.")
                    .foregroundStyle(LedgerInk.secondary)
            }
            LedgerRule()
            Button("메인으로", action: onClose)
                .buttonStyle(PostgameButtonStyle())
                .accessibilityIdentifier("actOne.returnHome")
        }
        .accessibilityIdentifier("actOne.clearResult")
    }
}

private enum LedgerInk {
    static let gold = Color(red: 0.96, green: 0.85, blue: 0.63)
    static let secondary = Color(red: 0.79, green: 0.76, blue: 0.72)
}

private struct RecordLedger<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        GeometryReader { proxy in
            let compact = proxy.size.height < 550 || proxy.size.width < 500
            let outerInset: CGFloat = compact ? 16 : 36
            ScrollView {
                VStack(spacing: compact ? 14 : 20) {
                    content
                }
                .multilineTextAlignment(.center)
                .foregroundStyle(LedgerInk.gold)
                .padding(.horizontal, compact ? 22 : 54)
                .padding(.vertical, compact ? 28 : 48)
                .frame(maxWidth: 740, minHeight: compact ? 260 : 420)
                .background {
                    Image("PostgameLedgerBackdrop")
                        .resizable(capInsets: EdgeInsets(top: 88, leading: 114, bottom: 88, trailing: 114))
                        .background(DAColor.panel)
                        .accessibilityHidden(true)
                }
                .shadow(color: .black.opacity(0.65), radius: 18, y: 6)
                .padding(outerInset)
                .frame(maxWidth: .infinity)
            }
            .defaultScrollAnchor(.center, for: .alignment)
        }
        .background {
            RadialGradient(colors: [Color(red: 0.11, green: 0.09, blue: 0.12), DAColor.background],
                           center: .center, startRadius: 32, endRadius: 520)
                .ignoresSafeArea()
        }
    }
}

private struct RecordWingHeading: View {
    let title: String

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) {
                ornament
                titleLabel.fixedSize()
                ornament.scaleEffect(x: -1, y: 1)
            }
            titleLabel
        }
    }

    private var titleLabel: some View {
        Text(title)
            .font(.system(.title3, design: .serif, weight: .semibold))
            .accessibilityAddTraits(.isHeader)
    }

    private var ornament: some View {
        Image("SharedFloorTitleOrnament")
            .resizable()
            .scaledToFit()
            .frame(width: 54, height: 25)
            .accessibilityHidden(true)
    }
}

private struct LedgerRule: View {
    var body: some View {
        HStack(spacing: 8) {
            Rectangle().frame(height: 1)
            Rectangle().frame(width: 5, height: 5).rotationEffect(.degrees(45))
            Rectangle().frame(height: 1)
        }
        .foregroundStyle(DAColor.gold.opacity(0.52))
        .frame(maxWidth: 300)
        .accessibilityHidden(true)
    }
}

private struct RecordTimeComparison: View {
    let title: String
    let centiseconds: Int

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 16) {
                label
                time
            }
            .fixedSize(horizontal: true, vertical: false)
            VStack(spacing: 4) {
                label
                time
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var label: some View {
        Text(title)
            .font(.subheadline)
            .foregroundStyle(LedgerInk.secondary)
    }

    private var time: some View {
        Text(ActOneTimeLabel.formatted(centiseconds))
            .font(.system(.title3, design: .serif, weight: .medium))
            .monospacedDigit()
            .foregroundStyle(LedgerInk.gold)
    }
}

private struct ActOneTimeLabel: View {
    let centiseconds: Int
    @ScaledMetric(relativeTo: .largeTitle) private var digitSize: CGFloat = 56

    static func formatted(_ time: Int) -> String {
        String(format: "%02ld:%02ld:%02ld.%02ld",
               time / 360_000, time / 6_000 % 60, time / 100 % 60, time % 100)
    }

    var body: some View {
        Text(Self.formatted(centiseconds))
            .font(.system(size: digitSize, weight: .medium, design: .serif))
            .monospacedDigit()
            .lineLimit(1)
            .minimumScaleFactor(0.32)
            .foregroundStyle(LedgerInk.gold)
            .shadow(color: .black.opacity(0.8), radius: 3, y: 1)
            .accessibilityLabel("완주 시간")
            .accessibilityValue(Text(Self.formatted(centiseconds)))
    }
}
