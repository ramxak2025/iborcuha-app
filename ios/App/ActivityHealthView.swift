import BorcuhaCore
import SwiftUI

struct ActivityHealthEntryView: View {
    @State private var scope: ActivityHealthScope
    private var health: ActivityHealthController { scope.health }

    init(health: ActivityHealthController) {
        _scope = State(initialValue: ActivityHealthScope(health: health))
    }

    var body: some View {
        NavigationLink {
            ActivityHealthView(scope: scope)
        } label: {
            HStack(spacing: 13) {
                Image(systemName: "figure.walk")
                    .font(.title2.weight(.medium))
                    .foregroundStyle(TrainingStyle.action)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(health.status == .connected ? "Активность сегодня" : "Шаги и дистанция")
                        .font(.headline)
                    Text(summary)
                        .font(.subheadline)
                        .foregroundStyle(TrainingStyle.secondaryText)
                }
                Spacer(minLength: 4)
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold))
                    .foregroundStyle(TrainingStyle.secondaryText)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 15)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, minHeight: 58, alignment: .leading)
            .background(TrainingStyle.surface, in: RoundedRectangle(cornerRadius: 12))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .modifier(ActivityHealthRefresh(scope: scope))
    }

    private var summary: String {
        switch health.status {
        case .unavailable: return "«Здоровье» недоступно на этом устройстве"
        case .disconnected: return "Из приложения «Здоровье»"
        case .loading: return "Обновление данных…"
        case .failure where !health.hasReadings: return "Не удалось обновить данные"
        case .connected, .failure:
            guard let today = health.days.last(where: { Calendar.current.isDateInToday($0.date) }) else {
                return "Пока нет данных за сегодня"
            }
            let values = ActivityMetric.allCases.compactMap { metric in
                metric.value(for: today).map { metric.formatted($0, withUnit: true) }
            }
            if values.isEmpty {
                return health.status == .failure ? "Не удалось обновить данные за сегодня" : "Пока нет данных за сегодня"
            }
            return values.joined(separator: " · ")
        }
    }
}

/// The summary and the pushed detail share one opt-in and one set of readings.
/// Switching between them keeps an in-flight read alive. Leaving both clears it.
@MainActor
private final class ActivityHealthScope {
    let health: ActivityHealthController
    private var viewers = Set<UUID>()

    init(health: ActivityHealthController) { self.health = health }

    func enter(_ id: UUID, active: Bool) {
        let isFirst = viewers.isEmpty
        viewers.insert(id)
        if isFirst && active { refresh() }
    }

    func leave(_ id: UUID) {
        viewers.remove(id)
        if viewers.isEmpty { health.suspend() }
    }

    func refresh() {
        Task {
            guard !viewers.isEmpty else { return }
            await health.refresh()
        }
    }
}

private struct ActivityHealthRefresh: ViewModifier {
    @Environment(\.scenePhase) private var scenePhase
    @State private var viewerID = UUID()
    let scope: ActivityHealthScope

    func body(content: Content) -> some View {
        content
            .onAppear { scope.enter(viewerID, active: scenePhase == .active) }
            .onDisappear { scope.leave(viewerID) }
            .onChange(of: scenePhase) { _, phase in
                switch phase {
                case .active: scope.refresh()
                case .background: scope.health.suspend()
                default: break
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in
                if scenePhase == .active { scope.refresh() }
            }
            .onReceive(NotificationCenter.default.publisher(for: .NSSystemTimeZoneDidChange)) { _ in
                if scenePhase == .active { scope.refresh() }
            }
    }
}

private struct ActivityHealthView: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var selectedMetric: ActivityMetric?
    @State private var selectedDate: Date?
    let scope: ActivityHealthScope
    private var health: ActivityHealthController { scope.health }

    var body: some View {
        SportPage {
            switch health.status {
            case .disconnected:
                introduction
                Button {
                    Task { await health.connect() }
                } label: { Text("Подключить «Здоровье»") }
                .buttonStyle(SportPrimaryButtonStyle())
            case .unavailable:
                EmptyRow(title: "«Здоровье» недоступно", description: "На этом устройстве нельзя прочитать шаги и дистанцию ходьбы и бега.")
            case .loading:
                ProgressView("Загрузка активности…").frame(maxWidth: .infinity, minHeight: 140)
            case .failure:
                if health.hasReadings {
                    today
                    week
                }
                ProblemRow(message: "Не удалось обновить «Здоровье». Повторите попытку.") {
                    Task { await health.retry() }
                }
            case .connected:
                today
                if health.hasReadings {
                    week
                } else {
                    EmptyRow(title: "Пока нет данных за семь дней",
                             description: "Проверьте записи в «Здоровье» и доступ Matori к шагам и дистанции ходьбы и бега.")
                    Button("Обновить", systemImage: "arrow.clockwise") { Task { await health.refresh() } }
                        .buttonStyle(TrainingTextButtonStyle())
                }
            }
        }
        .navigationTitle("Активность")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .toolbar {
            if health.canDisconnect || health.status == .failure {
                ToolbarItem(placement: .primaryAction) {
                    Menu {
                        if health.status == .connected || health.status == .failure {
                            Button("Обновить", systemImage: "arrow.clockwise") { Task { await health.retry() } }
                        }
                        if health.canDisconnect {
                            Button("Отключить для этого профиля", systemImage: "link") {
                                health.disconnect()
                                selectedMetric = nil
                                selectedDate = nil
                            }
                        }
                    } label: { Image(systemName: "ellipsis.circle") }
                    .accessibilityLabel("Управление подключением «Здоровья»")
                }
            }
        }
        .modifier(ActivityHealthRefresh(scope: scope))
        .refreshable { await health.refresh() }
    }

    private var week: some View {
        let selection = Binding<ActivityMetric>(
            get: { selectedMetric ?? (health.days.contains(where: { $0.steps != nil }) ? .steps : .distance) },
            set: { selectedMetric = $0 }
        )
        return ActivityWeekView(metric: selection, selectedDate: $selectedDate, days: health.days)
    }

    private var introduction: some View {
        VStack(alignment: .leading, spacing: 12) {
            Image(systemName: "figure.walk")
                .font(.largeTitle.weight(.medium))
                .foregroundStyle(TrainingStyle.action)
                .accessibilityHidden(true)
            Text("Шаги и дистанция")
                .font(TrainingStyle.display(.title))
                .accessibilityAddTraits(.isHeader)
            Text("Смотрите, сколько вы прошли сегодня, и сравнивайте дни за последнюю неделю.")
            Text("Matori читает шаги и дистанцию ходьбы и бега из «Здоровья» только для этого профиля на этом iPhone.")
                .font(.subheadline)
                .foregroundStyle(TrainingStyle.secondaryText)
        }
        .padding(.vertical, 6)
    }

    private var today: some View {
        let day = health.days.last { Calendar.current.isDateInToday($0.date) }
        return VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("Сегодня").font(TrainingStyle.display(.title2)).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                Text(Date.now.formatted(.dateTime.day().month(.wide).locale(.russianActivity)))
                    .font(.subheadline)
                    .foregroundStyle(TrainingStyle.secondaryText)
            }
            let layout = typeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 16))
                : AnyLayout(HStackLayout(alignment: .top, spacing: 14))
            layout {
                ForEach(ActivityMetric.allCases) { metric in
                    let value = day.flatMap { metric.value(for: $0) }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(metric.title).font(.subheadline.weight(.medium))
                        if let value {
                            Text(metric.formatted(value, withUnit: metric == .distance))
                                .font(TrainingStyle.display(size: 32, relativeTo: .title).monospacedDigit())
                                .lineLimit(1).minimumScaleFactor(0.65)
                        } else {
                            Text(health.status == .failure ? "Недоступно" : "Нет данных")
                                .font(.headline).foregroundStyle(TrainingStyle.secondaryText)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityElement(children: .combine)
                }
            }
        }
        .padding(16)
        .foregroundStyle(TrainingStyle.posterInk)
        .background(TrainingStyle.posterSurface, in: RoundedRectangle(cornerRadius: 14))
    }
}

private struct ActivityWeekView: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Binding var metric: ActivityMetric
    @Binding var selectedDate: Date?
    let days: [ActivityDay]

    var body: some View {
        let values = days.compactMap { metric.value(for: $0) }
        let selected = days.first { $0.date == selectedDate } ?? days.last
        VStack(alignment: .leading, spacing: 14) {
            SportSectionHeader("Последние 7 дней")
            let picker = Picker("Показатель", selection: $metric) {
                ForEach(ActivityMetric.allCases) { Text($0.title).tag($0) }
            }
            if typeSize.isAccessibilitySize { picker.pickerStyle(.menu) } else { picker.pickerStyle(.segmented) }
            if values.isEmpty {
                Text("За эти дни нет данных о \(metric == .steps ? "шагах" : "дистанции").")
                    .foregroundStyle(TrainingStyle.secondaryText)
            } else {
                VStack(alignment: .leading, spacing: 2) {
                    Text(metric.formatted(values.reduce(0, +), withUnit: true))
                        .font(TrainingStyle.display(.title2).monospacedDigit())
                    Text(values.count == days.count ? "Всего за семь дней" : "Сумма за дни с данными · \(values.count) из \(days.count)")
                        .font(.subheadline)
                        .foregroundStyle(TrainingStyle.secondaryText)
                }
                .accessibilityElement(children: .combine)
                if typeSize.isAccessibilitySize {
                    ForEach(days) { day in
                        dayReadout(day)
                        if day.id != days.last?.id { Divider() }
                    }
                } else {
                    dayBars(maximum: values.max() ?? 0, selected: selected)
                    if let selected { dayReadout(selected) }
                }
            }
        }
        .sensoryFeedback(.selection, trigger: selectedDate)
    }

    private func dayBars(maximum: Double, selected: ActivityDay?) -> some View {
        HStack(alignment: .bottom, spacing: 2) {
            ForEach(days) { day in
                let isSelected = selected?.id == day.id
                let value = metric.value(for: day)
                Button { selectedDate = day.date } label: {
                    VStack(spacing: 7) {
                        ZStack(alignment: .bottom) {
                            Color.clear
                            if let value {
                                RoundedRectangle(cornerRadius: 3)
                                    .fill(isSelected ? TrainingStyle.action : TrainingStyle.secondaryText)
                                    .frame(width: 17, height: maximum > 0 ? max(2, 70 * value / maximum) : 2)
                            } else {
                                Image(systemName: "minus").font(.caption2)
                                    .foregroundStyle(TrainingStyle.secondaryText)
                            }
                        }
                        .frame(height: 76)
                        Text(day.date.formatted(.dateTime.weekday(.abbreviated).locale(.russianActivity)))
                            .font(.caption.weight(isSelected ? .bold : .regular))
                            .underline(isSelected)
                            .foregroundStyle(isSelected ? TrainingStyle.action : TrainingStyle.secondaryText)
                    }
                    .frame(maxWidth: .infinity)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(day.date.formatted(.dateTime.weekday(.wide).day().month(.wide).locale(.russianActivity)))
                .accessibilityValue(value.map { metric.formatted($0, withUnit: true) } ?? "Нет данных")
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
    }

    private func dayReadout(_ day: ActivityDay) -> some View {
        let date = day.date.formatted(.dateTime.day().month(.wide).locale(.russianActivity))
        let value = metric.value(for: day).map { metric.formatted($0, withUnit: true) } ?? "Нет данных"
        let reading = Text(value).fontWeight(.semibold).monospacedDigit()
            .contentTransition(reduceMotion ? .identity : .numericText())
            .animation(reduceMotion ? nil : .snappy(duration: 0.18), value: day.date)
        return ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(date).fixedSize()
                Spacer(minLength: 0)
                reading.fixedSize()
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(date)
                reading
            }
        }
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

private enum ActivityMetric: CaseIterable, Identifiable {
    case steps, distance
    var id: Self { self }
    var title: String { self == .steps ? "Шаги" : "Дистанция" }

    func value(for day: ActivityDay) -> Double? {
        switch self {
        case .steps: day.steps.map(Double.init)
        case .distance: day.distanceMeters.map { $0 / 1_000 }
        }
    }

    func formatted(_ value: Double, withUnit: Bool) -> String {
        if self == .distance {
            let number = value > 0 && value < 0.01 ? "< 0,01" :
                value.formatted(.number.precision(.fractionLength(0...2)).locale(.russianActivity))
            return withUnit ? "\(number) км" : number
        }
        let number = value.formatted(.number.precision(.fractionLength(0)).locale(.russianActivity))
        guard withUnit else { return number }
        let ending = Int(value.truncatingRemainder(dividingBy: 100))
        if (11...14).contains(ending) { return "\(number) шагов" }
        switch ending % 10 {
        case 1: return "\(number) шаг"
        case 2...4: return "\(number) шага"
        default: return "\(number) шагов"
        }
    }
}

private extension Locale {
    static var russianActivity: Locale { Locale(identifier: "ru_RU") }
}

private extension ActivityHealthController {
    var hasReadings: Bool { days.contains { $0.steps != nil || $0.distanceMeters != nil } }
}
