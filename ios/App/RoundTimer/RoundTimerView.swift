import BorcuhaCore
import SwiftUI

struct RoundTimerView: View {
    @Environment(RoundTimerController.self) private var timer
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme
    @State private var showsPreferences = false

    private struct SpokenState: Equatable {
        let phase: RoundPhase
        let status: RoundTimerStatus
    }

    var body: some View {
        let snapshot = timer.snapshot
        let darkFace = snapshot?.hasDarkWorkFace == true
        NavigationStack {
            Group {
                if let snapshot, let plan = timer.session?.plan {
                    if snapshot.status == .finished {
                        RoundTimerFinishView(snapshot: snapshot, plan: plan)
                    } else {
                        RoundTimerSessionView(plan: plan)
                    }
                } else {
                    RoundTimerSetupView()
                }
            }
            .background(TrainingStyle.surface.ignoresSafeArea())
            .navigationTitle("Таймер раундов")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(darkFace ? TrainingStyle.graphite : TrainingStyle.posterSurface, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbarColorScheme(darkFace ? .dark : scheme, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { dismiss() } label: { Image(systemName: "chevron.down") }
                        .accessibilityLabel(timer.isActive ? "Свернуть таймер" : "Закрыть таймер")
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button { showsPreferences = true } label: { Image(systemName: "slider.horizontal.3") }
                        .accessibilityLabel("Настройки таймера")
                }
            }
            .sheet(isPresented: $showsPreferences) { RoundTimerPreferencesView() }
        }
        .onAppear { timer.setTimerVisible(true) }
        .onDisappear { timer.setTimerVisible(false) }
        .onChange(of: showsPreferences) { _, shown in timer.setTimerVisible(!shown) }
        .onChange(of: snapshot.map { SpokenState(phase: $0.phase, status: $0.status) }) { previous, current in
            guard !showsPreferences, let current, let snapshot = timer.snapshot, let session = timer.session,
                  UIAccessibility.isVoiceOverRunning else { return }
            let announcement: String
            if current.status == .finished {
                announcement = "Таймер завершён. Пройдено раундов: \(snapshot.completedRounds) из \(session.plan.rounds)."
            } else {
                let context = current.phase.context(plan: session.plan)
                let time = TimerText.duration(snapshot.remainingSeconds, spoken: true)
                if current.status == .paused {
                    announcement = "На паузе. \(context). Осталось \(time)."
                } else if previous?.status == .paused {
                    announcement = "Таймер продолжен. \(context). Осталось \(time)."
                } else {
                    announcement = "\(context), \(time)."
                }
            }
            AccessibilityNotification.Announcement(announcement).post()
        }
    }
}

struct RoundTimerHomeEntry: View {
    @Environment(RoundTimerController.self) private var timer

    var body: some View {
        let snapshot = timer.snapshot
        let plan = timer.session?.plan ?? timer.plan
        let active = timer.isActive
        Button { timer.requestOpen() } label: {
            HStack(spacing: 14) {
                Image(systemName: active ? "timer.circle.fill" : "timer")
                    .font(.title2.weight(.medium))
                    .foregroundStyle(TrainingStyle.action)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(active ? "Вернуться к таймеру" : "Таймер раундов")
                        .font(.headline)
                    Text(detail(snapshot, plan: plan))
                        .font(.subheadline)
                        .foregroundStyle(TrainingStyle.secondaryText)
                }
                Spacer(minLength: 4)
                Image(systemName: active ? "arrow.up.right" : "chevron.right")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(TrainingStyle.action)
                    .accessibilityHidden(true)
            }
            .multilineTextAlignment(.leading)
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, minHeight: 58, alignment: .leading)
            .background(TrainingStyle.surface, in: RoundedRectangle(cornerRadius: 12))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
    }

    private func detail(_ snapshot: RoundTimerSnapshot?, plan: RoundPlan) -> String {
        guard let snapshot else {
            return "\(TimerText.rounds(plan.rounds)) по \(TimerText.duration(plan.workSeconds))"
        }
        switch snapshot.status {
        case .running: return snapshot.phase.context(plan: plan)
        case .paused: return "Пауза · \(snapshot.phase.context(plan: plan).lowercased())"
        case .finished: return "Раундов пройдено: \(snapshot.completedRounds) из \(plan.rounds)"
        case .idle: return TimerText.rounds(plan.rounds)
        }
    }
}

enum TimerText {
    static func clock(_ seconds: Int, padded: Bool = false, hours: Bool = false) -> String {
        let value = max(0, seconds)
        if hours || value >= 3_600 {
            return String(format: "%d:%02d:%02d", value / 3_600, value / 60 % 60, value % 60)
        }
        return String(format: padded ? "%02d:%02d" : "%d:%02d", value / 60, value % 60)
    }

    static func duration(_ seconds: Int, spoken: Bool = false) -> String {
        Duration.seconds(seconds).formatted(
            .units(allowed: [.hours, .minutes, .seconds], width: spoken ? .wide : .abbreviated)
                .locale(Locale(identifier: "ru_RU"))
        )
    }

    static func rounds(_ number: Int) -> String {
        if (11...14).contains(number % 100) { return "\(number) раундов" }
        switch number % 10 {
        case 1: return "\(number) раунд"
        case 2...4: return "\(number) раунда"
        default: return "\(number) раундов"
        }
    }
}

extension RoundPhase {
    var name: String {
        switch self {
        case .preparation: "Подготовка"
        case .work: "Работа"
        case .rest: "Отдых"
        case .finished: "Финиш"
        }
    }

    func context(plan: RoundPlan) -> String {
        switch self {
        case .preparation: "Подготовка"
        case .work(let n): "Раунд \(n) из \(plan.rounds)"
        case .rest(let n): "Отдых после раунда \(n)"
        case .finished: "Финиш"
        }
    }

    func duration(in plan: RoundPlan) -> Int {
        switch self {
        case .preparation: plan.preparationSeconds
        case .work: plan.workSeconds
        case .rest: plan.restSeconds
        case .finished: 0
        }
    }
}

extension RoundTimerSnapshot {
    var hasDarkWorkFace: Bool {
        if case .work = phase { return status == .running }
        return false
    }
}

/// A single, proportionally scaled fragment of the upper ribbon. Only its crop
/// moves when the session changes phase. It stays still between boundaries.
struct TimerRibbon: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let inset: CGFloat

    var body: some View {
        Image("BrandRibbon")
            .resizable()
            .renderingMode(.original)
            .aspectRatio(448.0 / 240.0, contentMode: .fit)
            .frame(width: 128)
            .offset(x: inset)
            .animation(reduceMotion ? nil : .timingCurve(0.77, 0, 0.175, 1, duration: 0.25), value: inset)
            .frame(width: 112, height: 54, alignment: .topLeading)
            .clipped()
            .accessibilityHidden(true)
    }
}

struct TimerReadout: View {
    let seconds: Int
    var size: CGFloat
    var hours = false

    var body: some View {
        Text(verbatim: TimerText.clock(seconds, padded: true, hours: hours))
            .font(TrainingStyle.display(size: size, relativeTo: .largeTitle).monospacedDigit())
            .tracking(-size * 0.035)
            .lineLimit(1)
            .minimumScaleFactor(0.32)
            .allowsTightening(false)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Keeps the controls in thumb reach on a regular phone and lets the entire
/// instrument scroll when larger type needs the space.
struct TimerPage<Content: View, Controls: View>: View {
    @ViewBuilder let content: Content
    @ViewBuilder let controls: Controls

    var body: some View {
        GeometryReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    content
                    Spacer(minLength: 24)
                    controls
                        .padding(.horizontal, 20)
                        .padding(.bottom, 12)
                }
                .frame(minHeight: proxy.size.height, alignment: .topLeading)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
    }
}

struct TimerDetailRow: View {
    let label: String
    let value: String
    var spokenValue: String?

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text(label).fixedSize()
                Spacer(minLength: 4)
                valueText.fixedSize()
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(label)
                valueText
            }
        }
        .padding(.vertical, 11)
        .frame(maxWidth: .infinity, minHeight: 49, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(label))
        .accessibilityValue(Text(spokenValue ?? value))
    }

    private var valueText: some View {
        Text(value).fontWeight(.semibold).monospacedDigit()
    }
}
