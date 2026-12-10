import BorcuhaCore
import Charts
import SwiftUI

struct ProgressScreen: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var entries = RemoteList<ProgressEntry>()
    @State private var selected: BorcuhaCore.ProgressKind = .weight
    @State private var add = false

    private var visible: [ProgressEntry] {
        entries.items.filter { $0.kind == selected }.sorted {
            if $0.occurredOn != $1.occurredOn { return $0.occurredOn > $1.occurredOn }
            return $0.createdAt > $1.createdAt
        }
    }

    var body: some View {
        SportPage {
            if let health = model.activityHealth {
                ActivityHealthEntryView(health: health)
                    .id(ObjectIdentifier(health))
            }
            HStack(spacing: 8) {
                kindSelector.frame(maxWidth: .infinity, alignment: .leading)
                if !visible.isEmpty || !entries.loaded {
                    Button { add = true } label: {
                        Image(systemName: "plus")
                            .font(.headline.weight(.semibold))
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel(selected.newTitle)
                }
            }
            if let error = entries.error {
                ProblemRow(message: error) { Task { await load() } }
            }
            if entries.loading && !entries.loaded { ProgressView("Загрузка прогресса…") }
            if entries.loaded && visible.isEmpty && entries.error == nil {
                VStack(alignment: .leading, spacing: 15) {
                    EmptyRow(title: "Записей пока нет", description: selected.emptyDescription)
                    Button(selected.newTitle, systemImage: "plus") { add = true }
                        .buttonStyle(SportPrimaryButtonStyle())
                }
            }
            if !visible.isEmpty {
                if selected == .weight {
                    WeightHistoryChart(entries: visible)
                }
                LazyVStack(alignment: .leading, spacing: 0) {
                    SportSectionHeader(selected == .weight ? "История измерений" : "История")
                        .padding(.bottom, 8)
                    ForEach(visible) { entry in
                        NavigationLink {
                            ProgressDetailScreen(entry: entry, onDelete: load)
                        } label: {
                            historyItem(entry)
                        }
                        .buttonStyle(.plain)
                        if entry.id != visible.last?.id { Divider() }
                    }
                }
            }
        }
        .navigationTitle("Прогресс")
        .toolbar(.hidden, for: .navigationBar)
        .sheet(isPresented: $add) { ProgressEditSheet(kind: selected, onSave: load) }
        .task { await load() }
        .refreshable { await load() }
    }

    private var kindSelector: some View {
        let picker = Picker("Вид записей", selection: $selected) {
            ForEach(BorcuhaCore.ProgressKind.allCases, id: \.self) { kind in
                Text(kind == .rank && !typeSize.isAccessibilitySize ? "Ранги" : kind.title)
                    .accessibilityLabel(kind.title)
                    .tag(kind)
            }
        }
        return Group {
            if typeSize.isAccessibilitySize { picker.pickerStyle(.menu) }
            else { picker.pickerStyle(.segmented) }
        }
        .frame(minHeight: 44, alignment: .leading)
        .sensoryFeedback(.selection, trigger: selected)
    }

    private func historyItem(_ entry: ProgressEntry) -> some View {
        HStack(spacing: 12) {
            if entry.kind == .weight {
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        Text(trainingDate(entry.occurredOn))
                            .font(.subheadline)
                            .foregroundStyle(TrainingStyle.secondaryText)
                        Spacer(minLength: 4)
                        Text("\(entry.value.replacingOccurrences(of: ".", with: ",")) кг")
                            .font(.headline.monospacedDigit())
                    }
                    ProgressLabel(entry: entry)
                }
            } else {
                Circle()
                    .fill(entry.id == visible.first?.id ? TrainingStyle.action : TrainingStyle.divider)
                    .frame(width: 8, height: 8)
                    .accessibilityHidden(true)
                ProgressLabel(entry: entry)
                Spacer(minLength: 4)
            }
            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold))
                .foregroundStyle(TrainingStyle.secondaryText)
                .accessibilityHidden(true)
        }
        .padding(.vertical, 7)
        .frame(minHeight: 48)
        .contentShape(Rectangle())
    }

    private func load() async { await entries.load { try await model.requireClient().progress() } }
}

private struct WeightHistoryChart: View {
    private struct Measurement: Identifiable {
        let id: String
        let date: Date
        let value: Double
        let displayValue: String
    }

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var inspectedDate: Date?
    @ScaledMetric(relativeTo: .body) private var chartHeight = 166.0
    let entries: [ProgressEntry]

    private var measurements: [Measurement] {
        entries.reversed().compactMap { entry in
            let normalized = entry.value.replacingOccurrences(of: ",", with: ".")
            guard let date = APIDate.parse(entry.occurredOn),
                  let value = Double(normalized), value.isFinite, value > 0 else { return nil }
            return Measurement(id: entry.id, date: date, value: value, displayValue: normalized.replacingOccurrences(of: ".", with: ","))
        }
    }

    var body: some View {
        let points = measurements
        if let latest = points.last {
            let inspected = inspectedDate.flatMap { date in
                points.reversed().min { abs($0.date.timeIntervalSince(date)) < abs($1.date.timeIntervalSince(date)) }
            }
            VStack(alignment: .leading, spacing: 13) {
                HStack(alignment: .top, spacing: 8) {
                    currentMeasurement(inspected ?? latest)
                    Spacer(minLength: 2)
                    if let inspected, inspected.id != latest.id {
                        Button("К последнему") { inspectedDate = nil }
                            .buttonStyle(TrainingTextButtonStyle())
                    }
                }
                weightChart(points: points, highlight: inspected)
                if points.count > 1 {
                    Text("Коснитесь графика, чтобы выбрать измерение.")
                        .font(.caption)
                        .foregroundStyle(TrainingStyle.secondaryText)
                }
            }
            .sensoryFeedback(.selection, trigger: inspected?.id)
        }
    }

    private func currentMeasurement(_ measurement: Measurement) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Text(measurement.displayValue)
                    .font(TrainingStyle.display(size: 40, relativeTo: .largeTitle).monospacedDigit())
                    .contentTransition(reduceMotion ? .identity : .numericText())
                    .animation(reduceMotion ? nil : .snappy(duration: 0.18), value: measurement.value)
                Text("кг").font(.title3.weight(.semibold))
            }
            Text(measurement.date.formatted(.dateTime.day().month(.wide).year().locale(Locale(identifier: "ru_RU"))))
                .font(.subheadline)
                .foregroundStyle(TrainingStyle.secondaryText)
        }
        .accessibilityElement(children: .combine)
    }

    private func weightChart(points: [Measurement], highlight: Measurement?) -> some View {
        Chart {
            ForEach(points) { point in
                if points.count > 1 {
                    LineMark(x: .value("Дата", point.date), y: .value("Вес, кг", point.value))
                        .lineStyle(StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
                        .foregroundStyle(TrainingStyle.action)
                }
                PointMark(x: .value("Дата", point.date), y: .value("Вес, кг", point.value))
                    .symbolSize(point.id == highlight?.id ? 68 : 25)
                    .foregroundStyle(TrainingStyle.action)
                    .accessibilityLabel(point.date.formatted(.dateTime.day().month(.wide).year().locale(Locale(identifier: "ru_RU"))))
                    .accessibilityValue("\(point.displayValue) кг")
            }
            if let highlight {
                RuleMark(x: .value("Дата", highlight.date))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))
                    .foregroundStyle(TrainingStyle.secondaryText)
                    .accessibilityHidden(true)
            }
        }
        .chartXScale(domain: dateDomain(points))
        .chartYScale(domain: weightDomain(points))
        .chartXAxis {
            AxisMarks(values: .automatic(desiredCount: 3)) {
                AxisValueLabel(format: .dateTime.day().month(.abbreviated).locale(Locale(identifier: "ru_RU")))
                    .foregroundStyle(TrainingStyle.secondaryText)
            }
        }
        .chartYAxis {
            AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) {
                AxisGridLine(stroke: StrokeStyle(lineWidth: 1)).foregroundStyle(TrainingStyle.divider)
                AxisValueLabel().foregroundStyle(TrainingStyle.secondaryText)
            }
        }
        .chartXSelection(value: $inspectedDate)
        .chartGesture { proxy in
            SpatialTapGesture()
                .onEnded { proxy.selectXValue(at: $0.location.x) }
                .simultaneously(with: DragGesture(minimumDistance: 8).onChanged { gesture in
                    guard abs(gesture.translation.width) >= abs(gesture.translation.height) else { return }
                    proxy.selectXValue(at: gesture.location.x)
                })
        }
        .frame(height: chartHeight)
        .accessibilityLabel("График веса в килограммах")
    }

    private func dateDomain(_ points: [Measurement]) -> ClosedRange<Date> {
        let first = points.first?.date ?? .now
        let last = points.last?.date ?? first
        let padding = first == last ? 2 : 1
        let start = Calendar.current.date(byAdding: .day, value: -padding, to: first) ?? first.addingTimeInterval(-86_400)
        let end = Calendar.current.date(byAdding: .day, value: padding, to: last) ?? last.addingTimeInterval(86_400)
        return start...end
    }

    private func weightDomain(_ points: [Measurement]) -> ClosedRange<Double> {
        let values = points.map(\.value)
        let minimum = values.min() ?? 0
        let maximum = values.max() ?? minimum
        let padding = max((maximum - minimum) * 0.18, 0.5)
        return max(0, minimum - padding)...(maximum + padding)
    }
}

private struct ProgressLabel: View {
    let entry: ProgressEntry

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            if entry.kind == .weight {
                Text("\(entry.value.replacingOccurrences(of: ".", with: ",")) кг")
                    .font(.headline)
                    .monospacedDigit()
            } else {
                Text(entry.value).font(.headline)
            }
            if let sport = entry.sport { Text(sport).foregroundStyle(.secondary) }
            Text(trainingDate(entry.occurredOn)).font(.subheadline).foregroundStyle(.secondary)
        }
        .padding(.vertical, 6)
        .frame(minHeight: 44, alignment: .leading)
    }
}

private struct ProgressDetailScreen: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(AppModel.self) private var model
    @State private var delete = false
    @State private var action = ActionState()
    let entry: ProgressEntry
    let onDelete: () async -> Void

    private var detailValue: String {
        if entry.kind == .weight {
            return "\(entry.value.replacingOccurrences(of: ".", with: ",")) кг"
        }
        return entry.value
    }

    var body: some View {
        SportPage {
            SportCard {
                VStack(alignment: .leading, spacing: 10) {
                    Label(trainingDate(entry.occurredOn), systemImage: entry.kind.symbol)
                        .font(.subheadline)
                        .foregroundStyle(TrainingStyle.secondaryText)
                    Text(detailValue)
                        .font(TrainingStyle.display(.largeTitle).monospacedDigit())
                        .accessibilityAddTraits(.isHeader)
                    if let sport = entry.sport { Text(sport).font(.subheadline) }
                    if let note = entry.note.optionalValue {
                        Divider()
                        Text(note).textSelection(.enabled)
                    }
                }
            }
            if let error = action.error { ProblemRow(message: error) }
            Button("Удалить запись", systemImage: "trash", role: .destructive) { delete = true }
                .frame(minHeight: 44)
        }
        .disabled(action.busy)
        .navigationTitle(entry.kind.title)
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog("Удалить запись?", isPresented: $delete, titleVisibility: .visible) {
            Button("Удалить", role: .destructive) {
                Task {
                    await action.run {
                        try await model.requireClient().deleteProgress(id: entry.id)
                        await onDelete()
                        dismiss()
                    }
                }
            }
        }
    }
}

private struct ProgressEditSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(AppModel.self) private var model
    @State private var value = ""
    @State private var sport = ""
    @State private var date = Date.now
    @State private var note = ""
    @State private var action = ActionState()
    let kind: BorcuhaCore.ProgressKind
    let onSave: () async -> Void

    private var valid: Bool {
        guard !value.trimmed.isEmpty else { return false }
        switch kind {
        case .weight:
            let normalized = value.trimmed.replacingOccurrences(of: ",", with: ".")
            guard normalized.range(of: #"^[0-9]{1,3}(\.[0-9]{1,2})?$"#, options: .regularExpression) != nil,
                  let number = Double(normalized) else { return false }
            return number > 0 && number <= 700
        case .rank: return !sport.trimmed.isEmpty
        case .achievement: return true
        }
    }

    var body: some View {
        EditSheet(title: kind.newTitle, action: action) {
            Section {
                TextField(kind.valueLabel, text: $value)
                    .keyboardType(kind == .weight ? .decimalPad : .default)
                    .frame(minHeight: 44)
                if kind != .weight {
                    TextField("Вид спорта", text: $sport).frame(minHeight: 44)
                }
                DatePicker("Дата", selection: $date, in: ...Date.now, displayedComponents: .date)
                    .environment(\.locale, Locale(identifier: "ru_RU"))
                TextField("Комментарий", text: $note, axis: .vertical).frame(minHeight: 44)
                if kind == .weight && !value.isEmpty && !valid {
                    Text("Укажите вес от 0,01 до 700 кг с точностью до двух знаков.")
                        .foregroundStyle(.secondary)
                }
            }
            if let error = action.error { ProblemRow(message: error) }
            MutationButton(title: "Сохранить запись", state: action, disabled: !valid) {
                _ = try await model.requireClient().createProgress(
                    ProgressCreate(kind: kind, value: value.trimmed, sport: sport.optionalValue,
                                   occurredOn: APIDate.dateOnly(date), note: note.trimmed)
                )
                await onSave()
                dismiss()
            }
        }
    }
}

private extension BorcuhaCore.ProgressKind {
    var symbol: String {
        switch self {
        case .weight: "scalemass"
        case .rank: "medal"
        case .achievement: "trophy"
        }
    }

    var title: String {
        switch self {
        case .weight: "Вес"
        case .rank: "Пояса и ранги"
        case .achievement: "Достижения"
        }
    }

    var newTitle: String {
        switch self {
        case .weight: "Записать вес"
        case .rank: "Добавить пояс или ранг"
        case .achievement: "Добавить достижение"
        }
    }

    var valueLabel: String {
        switch self {
        case .weight: "Вес, кг"
        case .rank: "Пояс или ранг"
        case .achievement: "Название достижения"
        }
    }

    var emptyDescription: String {
        switch self {
        case .weight: "Добавьте первое измерение веса."
        case .rank: "Запишите пояс или ранг по виду спорта."
        case .achievement: "Отметьте результат соревнования или личную цель."
        }
    }
}
