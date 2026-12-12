import BorcuhaCore
import SwiftUI

struct RoundTimerSessionView: View {
    @Environment(RoundTimerController.self) private var timer
    @State private var endRequest: EndRequest?
    let plan: RoundPlan

    private enum EndRequest: Identifiable {
        case stop, skip(round: Int)

        var id: String { title }

        var title: String {
            switch self {
            case .stop: "Завершить тренировку?"
            case .skip: "Пропустить последний раунд?"
            }
        }

        var message: String {
            switch self {
            case .stop: "Таймер остановится. В результате останутся пройденные раунды и время тренировки."
            case .skip: "Таймер завершится, а этот раунд будет отмечен как пропущенный."
            }
        }
    }

    var body: some View {
        if let snapshot = timer.snapshot {
            TimerPage {
                if snapshot.status == .running {
                    TimelineView(.periodic(from: timer.displayTickAnchor, by: 1)) { _ in
                        if let current = timer.snapshot, current.status != .finished {
                            stage(current)
                        }
                    }
                } else {
                    stage(snapshot)
                }
            } controls: {
                buttons(snapshot)
            }
            .alert(item: $endRequest) { request in
                let action: Alert.Button
                switch request {
                case .stop: action = .destructive(Text("Завершить")) { timer.finish() }
                case .skip(let n): action = .destructive(Text("Пропустить и завершить")) { timer.skip(expecting: .work(round: n)) }
                }
                return Alert(title: Text(request.title), message: Text(request.message),
                             primaryButton: .cancel(Text("Отмена")), secondaryButton: action)
            }
        }
    }

    private func stage(_ snapshot: RoundTimerSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            TimerPhaseFace(snapshot: snapshot, plan: plan)
            VStack(alignment: .leading, spacing: 0) {
                if let next = snapshot.nextPhase {
                    let name = switch next {
                    case .work(let n): "Раунд \(n)"
                    default: next.name
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Дальше").font(.subheadline)
                            .foregroundStyle(TrainingStyle.secondaryText)
                        HStack(alignment: .firstTextBaseline, spacing: 12) {
                            Text(name).font(TrainingStyle.display(.title2))
                            Spacer(minLength: 4)
                            if next != .finished {
                                Text(verbatim: TimerText.clock(next.duration(in: plan)))
                                    .font(.title3.weight(.semibold).monospacedDigit())
                            }
                        }
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("Дальше")
                    .accessibilityValue(next == .finished ? name : "\(name), \(TimerText.duration(next.duration(in: plan), spoken: true))")
                    .padding(.bottom, 15)
                    Divider()
                }
                TimerDetailRow(label: "До конца тренировки", value: TimerText.clock(snapshot.totalRemainingSeconds),
                               spokenValue: TimerText.duration(snapshot.totalRemainingSeconds, spoken: true))
                    .font(.subheadline)
            }
            .padding(.horizontal, 20)
            .padding(.top, 22)
        }
    }

    private func buttons(_ snapshot: RoundTimerSnapshot) -> some View {
        let paused = snapshot.status == .paused
        let skipTitle = switch snapshot.phase {
        case .work: "Пропустить раунд"
        case .rest: "Пропустить отдых"
        case .preparation: "Пропустить подготовку"
        case .finished: "Пропустить"
        }
        return VStack(spacing: 4) {
            Button {
                if paused { timer.resume() } else { timer.pause() }
            } label: {
                Label(paused ? "Продолжить" : "Пауза", systemImage: paused ? "play.fill" : "pause.fill")
                    .frame(minHeight: 34)
            }
            .buttonStyle(SportPrimaryButtonStyle())
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) {
                    finishButton.fixedSize()
                    Spacer(minLength: 4)
                    skipButton(skipTitle, snapshot: snapshot).fixedSize()
                }
                VStack(alignment: .leading, spacing: 0) {
                    skipButton(skipTitle, snapshot: snapshot)
                    finishButton
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private var finishButton: some View {
        Button { endRequest = .stop } label: { Label("Завершить", systemImage: "stop.fill") }
            .buttonStyle(TrainingTextButtonStyle())
    }

    private func skipButton(_ title: String, snapshot: RoundTimerSnapshot) -> some View {
        Button {
            if case .work(let round) = snapshot.phase, snapshot.nextPhase == .finished {
                endRequest = .skip(round: round)
            } else {
                timer.skip(expecting: snapshot.phase)
            }
        } label: { Label(title, systemImage: "forward.end.fill") }
        .buttonStyle(TrainingTextButtonStyle())
        .multilineTextAlignment(.leading)
    }
}

private struct TimerPhaseFace: View {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dynamicTypeSize) private var typeSize
    let snapshot: RoundTimerSnapshot
    let plan: RoundPlan

    var body: some View {
        let duration = snapshot.phase.duration(in: plan)
        let paused = snapshot.status == .paused
        let workFace = snapshot.hasDarkWorkFace
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 8) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(context)
                        .font(.headline)
                        .foregroundStyle(TrainingStyle.secondaryText)
                    Text(paused ? "Пауза" : snapshot.phase.name)
                        .font(TrainingStyle.display(size: 38, relativeTo: .largeTitle))
                        .accessibilityAddTraits(.isHeader)
                }
                .padding(.leading, 20)
                Spacer(minLength: 0)
                if !typeSize.isAccessibilitySize {
                    TimerRibbon(inset: ribbonInset)
                }
            }
            .padding(.top, 22)
            .accessibilityElement(children: .combine)
            TimerReadout(seconds: snapshot.remainingSeconds, size: 120, hours: duration >= 3_600)
                .foregroundStyle(isResting ? TrainingStyle.action : TrainingStyle.posterInk)
                .padding(.horizontal, 20)
                .padding(.top, 24)
                .padding(.bottom, 17)
                .accessibilityLabel("Осталось")
                .accessibilityValue(TimerText.duration(snapshot.remainingSeconds, spoken: true))
            ProgressView(value: Double(max(0, duration - snapshot.remainingSeconds)), total: Double(max(1, duration)))
                .tint(TrainingStyle.action)
                .padding(.horizontal, 20)
                .padding(.bottom, 28)
                .accessibilityHidden(true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .foregroundStyle(TrainingStyle.posterInk)
        .background(TrainingStyle.posterSurface)
        .environment(\.colorScheme, workFace ? .dark : scheme)
    }

    private var context: String {
        let paused = snapshot.status == .paused
        switch snapshot.phase {
        case .preparation: return paused ? "Подготовка" : "До первого раунда"
        case .work(let n): return paused ? "Работа · раунд \(n) из \(plan.rounds)" : "Раунд \(n) из \(plan.rounds)"
        case .rest(let n): return paused ? "Отдых · после раунда \(n)" : "После раунда \(n) из \(plan.rounds)"
        case .finished: return "Финиш"
        }
    }

    private var ribbonInset: CGFloat {
        if snapshot.status == .paused { return 53 }
        switch snapshot.phase {
        case .preparation: return 34
        case .work(let n): return n.isMultiple(of: 2) ? 10 : 0
        case .rest: return 40
        case .finished: return 0
        }
    }

    private var isResting: Bool {
        if case .rest = snapshot.phase { return snapshot.status == .running }
        return false
    }
}

struct RoundTimerFinishView: View {
    @Environment(RoundTimerController.self) private var timer
    @Environment(\.dynamicTypeSize) private var typeSize
    let snapshot: RoundTimerSnapshot
    let plan: RoundPlan

    var body: some View {
        let elapsed = Int(snapshot.elapsedSeconds)
        TimerPage {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .top, spacing: 8) {
                    Text(snapshot.finishReason == .manual ? "Таймер остановлен" : "Финиш")
                        .font(TrainingStyle.display(.title))
                        .accessibilityAddTraits(.isHeader)
                        .padding(.leading, 20)
                    Spacer(minLength: 0)
                    if !typeSize.isAccessibilitySize { TimerRibbon(inset: 0) }
                }
                .padding(.top, 22)
                VStack(alignment: .leading, spacing: 0) {
                    TimerReadout(seconds: elapsed, size: 86)
                    Text("Время тренировки").font(.subheadline.weight(.medium))
                }
                .padding(.horizontal, 20)
                .padding(.top, 8)
                .padding(.bottom, 26)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Время тренировки")
                .accessibilityValue(TimerText.duration(elapsed, spoken: true))
            }
            .foregroundStyle(TrainingStyle.posterInk)
            .background(TrainingStyle.posterSurface)
            VStack(alignment: .leading, spacing: 0) {
                TimerDetailRow(label: "Пройдено раундов", value: "\(snapshot.completedRounds) из \(plan.rounds)")
                if snapshot.skippedRounds > 0 {
                    Divider()
                    TimerDetailRow(label: "Пропущено раундов", value: "\(snapshot.skippedRounds)")
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 14)
        } controls: {
            VStack(spacing: 4) {
                Button { timer.repeatRun() } label: {
                    Label("Повторить", systemImage: "arrow.counterclockwise").frame(minHeight: 28)
                }
                .buttonStyle(SportPrimaryButtonStyle())
                Button("Изменить программу") { timer.reset() }.buttonStyle(TrainingTextButtonStyle())
            }
        }
    }
}
