import BorcuhaCore
import SwiftUI

struct RoundTimerSetupView: View {
    @Environment(RoundTimerController.self) private var timer
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var editor: Editor?
    @State private var namingPreset = false
    @State private var saveFailed = false
    @State private var name = ""

    private enum Editor: String, Identifiable {
        case programs, work, rest, preparation
        var id: Self { self }
    }

    private var selectedPreset: RoundTimerPreset? {
        timer.presets.first { $0.id == timer.selectedPresetID && $0.plan == timer.plan }
            ?? timer.presets.first { $0.isBuiltIn && $0.plan == timer.plan }
    }

    var body: some View {
        let plan = timer.plan
        TimerPage {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .top, spacing: 4) {
                    Button { editor = .programs } label: {
                        HStack(spacing: 7) {
                            Text(selectedPreset?.name ?? "Своя программа")
                                .font(.headline)
                                .multilineTextAlignment(.leading)
                            Image(systemName: "chevron.up.chevron.down").font(.footnote.weight(.bold))
                                .accessibilityHidden(true)
                        }
                        .frame(minHeight: 44, alignment: .leading)
                        .foregroundStyle(TrainingStyle.action)
                        .contentShape(Rectangle())
                    }
                    .accessibilityLabel("Программа")
                    .accessibilityValue(selectedPreset?.name ?? "Своя программа")
                    Spacer(minLength: 4)
                    if !typeSize.isAccessibilitySize { TimerRibbon(inset: 20) }
                }
                .padding(.leading, 20)
                .padding(.top, 14)
                VStack(alignment: .leading, spacing: 0) {
                    TimerReadout(seconds: plan.totalSeconds, size: 78)
                        .accessibilityHidden(true)
                    Text("Общее время").font(.subheadline.weight(.medium))
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 22)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Общее время")
                .accessibilityValue(TimerText.duration(plan.totalSeconds, spoken: true))
            }
            .foregroundStyle(TrainingStyle.posterInk)
            .background(TrainingStyle.posterSurface)
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .center) {
                    SportSectionHeader("Интервалы")
                    Spacer(minLength: 4)
                    if timer.canSavePresets {
                        Button {
                            if timer.presets.filter({ !$0.isBuiltIn }).count >= RoundTimerPreset.maximumCustomPresets {
                                saveFailed = true
                            } else {
                                name = ""
                                namingPreset = true
                            }
                        } label: { Image(systemName: "bookmark").frame(width: 44, height: 44) }
                        .accessibilityLabel("Сохранить программу")
                    }
                }
                .padding(.bottom, 3)
                Stepper(value: Binding(get: { timer.plan.rounds }, set: { update(rounds: $0) }),
                        in: RoundPlan.roundsRange) {
                    HStack {
                        Text("Раунды")
                        Spacer(minLength: 4)
                        Text("\(plan.rounds)").fontWeight(.semibold).monospacedDigit()
                    }
                }
                .frame(minHeight: 50)
                .accessibilityLabel("Количество раундов")
                .accessibilityValue(String(plan.rounds))
                Divider()
                durationRow("Работа", seconds: plan.workSeconds, editor: .work)
                Divider()
                if plan.rounds > 1 {
                    durationRow("Отдых", seconds: plan.restSeconds, editor: .rest)
                } else {
                    TimerDetailRow(label: "Отдых", value: "Не нужен")
                        .foregroundStyle(TrainingStyle.secondaryText)
                }
                Divider()
                durationRow("Подготовка", seconds: plan.preparationSeconds, editor: .preparation)
            }
            .padding(.horizontal, 20)
            .padding(.top, 16)
        } controls: {
            Button { timer.start() } label: {
                Label("Начать", systemImage: "play.fill").frame(minHeight: 28)
            }
            .buttonStyle(SportPrimaryButtonStyle())
            .accessibilityLabel("Начать таймер")
        }
        .sheet(item: $editor) { choice in
            switch choice {
            case .programs: TimerProgramsView(selectedID: selectedPreset?.id)
            case .work: TimerDurationView(title: "Работа", value: plan.workSeconds, range: RoundPlan.workSecondsRange) { update(work: $0) }
            case .rest: TimerDurationView(title: "Отдых", value: plan.restSeconds, range: RoundPlan.restSecondsRange) { update(rest: $0) }
            case .preparation: TimerDurationView(title: "Подготовка", value: plan.preparationSeconds,
                                                 range: RoundPlan.preparationSecondsRange) { update(preparation: $0) }
            }
        }
        .alert("Сохранить программу", isPresented: $namingPreset) {
            TextField("Название программы", text: $name)
            Button("Сохранить") {
                if !timer.savePreset(name: name) { saveFailed = true }
            }
            .disabled(RoundTimerPreset.cleanedName(name).isEmpty)
            Button("Отмена", role: .cancel) {}
        } message: {
            Text(timer.isGuestPresetStorage
                 ? "Программа будет доступна на этом iPhone в режиме без входа."
                 : "Программа сохранится для вашего аккаунта на этом iPhone.")
        }
        .onChange(of: name) {
            if name.count > RoundTimerPreset.maximumNameLength {
                name = String(name.prefix(RoundTimerPreset.maximumNameLength))
            }
        }
        .alert("Не удалось сохранить программу", isPresented: $saveFailed) {
            Button("Понятно", role: .cancel) {}
        } message: {
            Text("Можно сохранить до \(RoundTimerPreset.maximumCustomPresets) программ. Удалите одну из списка и попробуйте снова.")
        }
    }

    private func durationRow(_ title: String, seconds: Int, editor choice: Editor) -> some View {
        Button { editor = choice } label: {
            HStack(spacing: 10) {
                Text(title)
                Spacer(minLength: 4)
                Text(seconds == 0 ? "Нет" : TimerText.clock(seconds))
                    .fontWeight(.semibold).monospacedDigit()
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold))
                    .foregroundStyle(TrainingStyle.secondaryText)
                    .accessibilityHidden(true)
            }
            .multilineTextAlignment(.leading)
            .padding(.vertical, 11)
            .frame(minHeight: 50)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityValue(seconds == 0 ? "Нет" : TimerText.duration(seconds, spoken: true))
    }

    private func update(rounds: Int? = nil, work: Int? = nil, rest: Int? = nil, preparation: Int? = nil) {
        let previous = timer.plan
        if let plan = try? RoundPlan(rounds: rounds ?? previous.rounds, workSeconds: work ?? previous.workSeconds,
                                     restSeconds: rest ?? previous.restSeconds,
                                     preparationSeconds: preparation ?? previous.preparationSeconds) {
            timer.setPlan(plan)
        }
    }
}

private struct TimerDurationView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var minutes: Int
    @State private var seconds: Int
    let title: String
    let range: ClosedRange<Int>
    let apply: (Int) -> Void

    init(title: String, value: Int, range: ClosedRange<Int>, apply: @escaping (Int) -> Void) {
        self.title = title
        self.range = range
        self.apply = apply
        _minutes = State(initialValue: value / 60)
        _seconds = State(initialValue: value % 60)
    }

    private var value: Int { minutes * 60 + seconds }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 12) {
                    HStack(spacing: 0) {
                        wheel("Минуты", selection: Binding(get: { minutes }, set: {
                            minutes = $0
                            if $0 == range.upperBound / 60 { seconds = 0 }
                        }), values: 0...(range.upperBound / 60))
                        wheel("Секунды", selection: $seconds, values: 0...59)
                            .disabled(minutes == range.upperBound / 60)
                    }
                    if !range.contains(value) {
                        Text("Минимум — \(TimerText.duration(range.lowerBound, spoken: true)).")
                            .font(.subheadline).foregroundStyle(TrainingStyle.secondaryText)
                    } else if range.lowerBound == 0 {
                        Button(title == "Отдых" ? "Без отдыха" : "Без подготовки") { apply(0); dismiss() }
                            .frame(minHeight: 44)
                    }
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 12)
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Отмена") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Готово") { apply(value); dismiss() }.disabled(!range.contains(value))
                }
            }
        }
        .presentationDetents(typeSize.isAccessibilitySize ? [.large] : [.height(340), .large])
        .presentationBackground(TrainingStyle.surface)
        .presentationDragIndicator(.visible)
    }

    private func wheel(_ label: String, selection: Binding<Int>, values: ClosedRange<Int>) -> some View {
        VStack(spacing: 0) {
            Text(label).font(.subheadline.weight(.medium)).accessibilityHidden(true)
            Picker(label, selection: selection) {
                ForEach(values, id: \.self) { Text(String($0)).tag($0) }
            }
            .pickerStyle(.wheel)
            .frame(maxWidth: .infinity)
            .clipped()
        }
    }
}

private struct TimerProgramsView: View {
    @Environment(RoundTimerController.self) private var timer
    @Environment(\.dismiss) private var dismiss
    let selectedID: UUID?

    var body: some View {
        let custom = timer.presets.filter { !$0.isBuiltIn }
        NavigationStack {
            List {
                Section("Готовые программы") {
                    ForEach(timer.presets.filter(\.isBuiltIn)) { programRow($0) }
                }
                if !custom.isEmpty {
                    Section("Мои программы") {
                        ForEach(custom) { programRow($0) }
                            .onDelete { offsets in
                                for index in offsets { timer.deletePreset(custom[index].id) }
                            }
                    }
                }
            }
            .navigationTitle("Программы")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Закрыть") { dismiss() }
                }
                if !custom.isEmpty { ToolbarItem(placement: .topBarTrailing) { EditButton() } }
            }
        }
        .presentationDragIndicator(.visible)
    }

    private func programRow(_ preset: RoundTimerPreset) -> some View {
        let plan = preset.plan
        return Button {
            timer.applyPreset(preset)
            dismiss()
        } label: {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(preset.name).font(.headline)
                    Text("\(TimerText.rounds(plan.rounds)) по \(TimerText.duration(plan.workSeconds)) · всего \(TimerText.clock(plan.totalSeconds))")
                        .font(.subheadline)
                        .foregroundStyle(TrainingStyle.secondaryText)
                }
                Spacer(minLength: 4)
                if preset.id == selectedID {
                    Image(systemName: "checkmark").fontWeight(.semibold)
                        .foregroundStyle(TrainingStyle.action).accessibilityHidden(true)
                }
            }
            .padding(.vertical, 5)
            .frame(minHeight: 46)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(preset.id == selectedID ? [.isSelected] : [])
    }
}
