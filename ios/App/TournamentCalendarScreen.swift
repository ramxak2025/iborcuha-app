import BorcuhaCore
import SwiftUI

struct TournamentCalendarScreen: View {
    @Namespace private var eventTransition
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @Environment(AppModel.self) private var model
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.scenePhase) private var scenePhase
    @State private var feed: TournamentCalendar?
    @State private var month = CompetitionDates.monthStart(.now)
    @State private var selectedDay: String?
    @State private var selectedSport: String?
    @State private var error: String?
    @State private var generation = UUID()
    @State private var refreshOnActivation = true
    @State private var showSources = false

    private var sports: [String] {
        Array(Set((feed?.items ?? []).flatMap(\.sports))).sorted { CompetitionDates.sport($0).localizedStandardCompare(CompetitionDates.sport($1)) == .orderedAscending }
    }
    private var events: [TournamentEvent] {
        (feed?.items ?? []).filter { selectedSport == nil || $0.sports.contains(selectedSport ?? "") }.sorted { ($0.startsOn, $0.title, $0.id) < ($1.startsOn, $1.title, $1.id) }
    }
    private var monthEvents: [TournamentEvent] {
        let first = CompetitionDates.day(month)
        let next = CompetitionDates.day(CompetitionDates.step(month, by: 1))
        return events.filter { $0.startsOn < next && ($0.endsOn ?? $0.startsOn) >= first }
    }
    private var visibleEvents: [TournamentEvent] {
        let now = Date.now
        let currentMonth = CompetitionDates.calendar.isDate(month, equalTo: now, toGranularity: .month)
        let focusDay = selectedDay ?? CompetitionDates.day(currentMonth ? now : month)
        func runsOnFocusDay(_ item: TournamentEvent) -> Bool {
            item.startsOn <= focusDay && (item.endsOn ?? item.startsOn) >= focusDay
        }
        func order(_ item: TournamentEvent) -> (String, Int, String, String, String) {
            let day = runsOnFocusDay(item) ? focusDay : item.startsOn
            let artworkOrder = TournamentPosterAsset(item) == nil ? 1 : 0
            return (day, artworkOrder, item.startsOn, item.title, item.id)
        }
        let relevant = selectedDay == nil ? monthEvents : monthEvents.filter(runsOnFocusDay)
        return relevant.sorted { order($0) < order($1) }
    }

    var body: some View {
        SportPage {
            monthCalendar
            if let error { ProblemRow(message: error) { Task { await load() } } }
            if feed != nil { eventList }
            else if error == nil { ProgressView("Загрузка календаря…") }
        }
        .navigationTitle("Турниры").toolbar(.hidden, for: .navigationBar)
        .accessibilityIdentifier("tournaments.calendar")
        .sheet(isPresented: $showSources) { sourceSheet }
        .onChange(of: selectedSport) {
            selectedDay = nil
            if monthEvents.isEmpty { selectUpcomingMonth() }
        }
        .task(id: scenePhase) {
            guard scenePhase == .active else { refreshOnActivation = true; return }
            guard refreshOnActivation else { return }
            await load()
            if !Task.isCancelled { refreshOnActivation = false }
        }
        .refreshable { await load() }
    }

    private var monthCalendar: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 4) {
                Menu {
                    Button("Текущий месяц") { changeMonth(CompetitionDates.monthStart(.now)) }
                    let months = Set(events.map { String($0.startsOn.prefix(7)) }).sorted()
                    ForEach(months, id: \.self) { value in
                        if let date = CompetitionDates.parse(value + "-01") {
                            Button(CompetitionDates.monthName(date)) { changeMonth(date) }
                        }
                    }
                } label: {
                    HStack(spacing: 6) {
                        Text(CompetitionDates.monthName(month)).font(TrainingStyle.display(.title3))
                        Image(systemName: "chevron.down").font(.caption.weight(.semibold)).accessibilityHidden(true)
                    }
                    .foregroundStyle(.primary).multilineTextAlignment(.leading).frame(minHeight: 44)
                }
                .accessibilityAddTraits(.isHeader).accessibilityLabel(CompetitionDates.monthName(month)).accessibilityHint("Выбрать месяц календаря")
                Spacer(minLength: 4)
                monthButton(-1, title: "Предыдущий месяц", symbol: "chevron.left")
                monthButton(1, title: "Следующий месяц", symbol: "chevron.right")
            }
            if feed == nil || !sports.isEmpty || feed?.sources.isEmpty == false { calendarControls }
            if !typeSize.isAccessibilitySize {
                ViewThatFits(in: .horizontal) {
                    dayGrid.frame(minWidth: 308)
                    accessibleDates
                }
            } else { accessibleDates }
        }
        .padding(.horizontal, 8).padding(.bottom, 8).padding(.top, 3)
        .background(TrainingStyle.surface, in: RoundedRectangle(cornerRadius: 14))
    }

    private var calendarControls: some View {
        let awaitingFeed = feed == nil
        let sources = feed?.sources ?? []
        let update = awaitingFeed ? "" : updateLabel(sources)
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2)) : AnyLayout(HStackLayout(spacing: 8))
        return layout {
            if awaitingFeed || !sports.isEmpty {
                Menu {
                    Picker("Вид спорта", selection: $selectedSport) {
                        Text("Все виды спорта").tag(String?.none)
                        ForEach(sports, id: \.self) { Text(CompetitionDates.sport($0)).tag(Optional($0)) }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Text(selectedSport.map(CompetitionDates.sport) ?? "Все виды спорта")
                            .multilineTextAlignment(.leading)
                            .lineLimit(typeSize.isAccessibilitySize ? 2 : 1, reservesSpace: true)
                        Image(systemName: "chevron.down").font(.caption.weight(.semibold)).accessibilityHidden(true)
                    }
                }
                .buttonStyle(TrainingTextButtonStyle()).accessibilityLabel("Вид спорта")
                .accessibilityValue(selectedSport.map(CompetitionDates.sport) ?? "Все виды спорта")
                .accessibilityIdentifier("tournaments.sport")
            }
            if !typeSize.isAccessibilitySize { Spacer(minLength: 0) }
            if awaitingFeed || !sources.isEmpty {
                Button { showSources = true } label: {
                    HStack(spacing: 5) {
                        Text(verbatim: update.isEmpty ? " " : update)
                            .multilineTextAlignment(typeSize.isAccessibilitySize ? .leading : .trailing)
                            .lineLimit(2, reservesSpace: typeSize >= .xxLarge)
                        Image(systemName: "info.circle").accessibilityHidden(true)
                    }
                    .font(.caption).foregroundStyle(TrainingStyle.secondaryText).frame(minHeight: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain).accessibilityLabel("Источники календаря").accessibilityValue(update)
                .accessibilityIdentifier("tournaments.sources")
            }
        }
        .padding(.horizontal, 4)
        .opacity(awaitingFeed ? 0 : 1)
        .disabled(awaitingFeed).allowsHitTesting(!awaitingFeed).accessibilityHidden(awaitingFeed)
    }

    private func monthButton(_ change: Int, title: String, symbol: String) -> some View {
        Button { changeMonth(CompetitionDates.step(month, by: change)) } label: {
            Image(systemName: symbol).font(.body.weight(.semibold)).frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain).accessibilityLabel(title)
    }

    private var accessibleDates: some View {
        let dates = CompetitionDates.grid(for: month).compactMap { $0 }
        return Picker("День", selection: $selectedDay) {
            Text("Все даты месяца").tag(String?.none)
            ForEach(dates, id: \.self) { date in
                Text(CompetitionDates.writtenDay(date)).tag(Optional(CompetitionDates.day(date)))
            }
        }
        .pickerStyle(.menu).frame(minHeight: 44)
    }

    private var dayGrid: some View {
        let days = CompetitionDates.grid(for: month)
        let current = CompetitionDates.day(.now)
        let entries = monthEvents
        return LazyVGrid(columns: Array(repeating: GridItem(.flexible(minimum: 0), spacing: 0), count: 7), spacing: 0) {
            ForEach(["Пн", "Вт", "Ср", "Чт", "Пт", "Сб", "Вс"], id: \.self) {
                Text($0).font(.caption.weight(.medium)).foregroundStyle(TrainingStyle.secondaryText).accessibilityHidden(true)
            }
            ForEach(days.indices, id: \.self) { index in
                if let date = days[index] {
                    let day = CompetitionDates.day(date)
                    let count = entries.filter { $0.startsOn <= day && ($0.endsOn ?? $0.startsOn) >= day }.count
                    let selected = day == selectedDay
                    Button { selectedDay = selected ? nil : day } label: {
                        VStack(spacing: 3) {
                            Text(String(CompetitionDates.calendar.component(.day, from: date)))
                                .font(.subheadline.monospacedDigit().weight(day == current || count > 0 ? .bold : .regular))
                            Circle().fill(selected ? TrainingStyle.onPrimary : TrainingStyle.action)
                                .frame(width: 5, height: 5).opacity(count == 0 ? 0 : 1)
                        }
                        .frame(maxWidth: .infinity, minHeight: 44).contentShape(Rectangle())
                        .foregroundStyle(selected ? TrainingStyle.onPrimary : day == current ? TrainingStyle.action : .primary)
                        .background(selected ? TrainingStyle.action : .clear, in: RoundedRectangle(cornerRadius: 10))
                    }
                    .buttonStyle(.plain).accessibilityLabel(CompetitionDates.writtenDay(date))
                    .accessibilityValue("Турниров: \(count)").accessibilityAddTraits(selected ? .isSelected : [])
                } else { Color.clear.frame(height: 44).accessibilityHidden(true) }
            }
        }
    }

    private var eventList: some View {
        let entries = visibleEvents
        return VStack(alignment: .leading, spacing: 6) {
            if let selectedDay, let date = CompetitionDates.parse(selectedDay) {
                ViewThatFits(in: .horizontal) {
                    HStack { SportSectionHeader(CompetitionDates.writtenDay(date)); Spacer(minLength: 4); allMonthButton }
                    VStack(alignment: .leading) { SportSectionHeader(CompetitionDates.writtenDay(date)); allMonthButton }
                }
            }
            if entries.isEmpty {
                let title = selectedDay == nil ? "На этот месяц пока нет турниров" : "На этот день пока нет турниров"
                EmptyRow(title: title, description: "Выберите другой месяц или вид спорта.")
            } else {
                LazyVStack(alignment: .leading, spacing: 12) {
                    ForEach(entries) { item in eventCard(item) }
                }
            }
        }
    }

    private var allMonthButton: some View {
        Button("Весь месяц") { selectedDay = nil }.buttonStyle(TrainingTextButtonStyle())
    }

    private func eventCard(_ item: TournamentEvent) -> some View {
        let dates = CompetitionDates.fullRange(from: item.startsOn, to: item.endsOn)
        let sports = item.sports.map(CompetitionDates.sport).joined(separator: ", ")
        let placeOrSource = item.location?.optionalValue ?? item.sourceName
        return NavigationLink {
            TournamentDetailScreen(event: item)
                .trainingZoom(id: item.id, in: eventTransition, enabled: !reduceMotion && !voiceOver)
        } label: {
            TournamentEventCard(event: item)
                .matchedTransitionSource(id: item.id, in: eventTransition)
        }
        .buttonStyle(TournamentCardButtonStyle()).accessibilityLabel(item.title)
        .accessibilityValue([dates, sports, placeOrSource].filter { !$0.isEmpty }.joined(separator: ", "))
        .accessibilityHint(TournamentPosterAsset(item) == nil ? "Открывает подробности турнира в Matori" : "Открывает подробности турнира и официальную афишу")
        .accessibilityIdentifier("tournaments.event.\(item.id)")
    }

    private var sourceSheet: some View {
        NavigationStack {
            List {
                ForEach(feed?.sources ?? [], id: \.id) { source in
                    VStack(alignment: .leading, spacing: 5) {
                        Text(source.name).font(.headline)
                        let date = source.lastUpdatedAt.flatMap { APIDate.parse($0) }
                        Text(date.map { "Обновлено \(CompetitionDates.syncDate($0))" } ?? "Данные ещё не получены")
                            .font(.subheadline).foregroundStyle(TrainingStyle.secondaryText)
                        if source.isStale { Label("Обновление задерживается", systemImage: "clock").font(.caption).foregroundStyle(TrainingStyle.secondaryText) }
                    }
                    .padding(.vertical, 4)
                }
                if let error { ProblemRow(message: error) { Task { await load() } } }
            }
            .navigationTitle("Источники календаря").navigationBarTitleDisplayMode(.inline)
            .refreshable { await load() }
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Закрыть") { showSources = false } } }
        }
        .presentationDragIndicator(.visible)
    }

    private func updateLabel(_ sources: [TournamentSourceStatus]) -> String {
        let delayed = sources.filter(\.isStale).count
        if delayed > 0 { return "Задерживается обновление источников · \(delayed)" }
        if let last = sources.compactMap({ $0.lastUpdatedAt.flatMap { APIDate.parse($0) } }).min() {
            return "Обновлено \(CompetitionDates.syncDate(last))"
        }
        return "Даты обновления пока нет"
    }

    private func changeMonth(_ date: Date) { month = CompetitionDates.monthStart(date); selectedDay = nil }

    private func selectUpcomingMonth() {
        let today = CompetitionDates.day(.now)
        let first = events.first { ($0.endsOn ?? $0.startsOn) >= today }
        if let first, let date = CompetitionDates.parse(max(today, first.startsOn)) { changeMonth(date) }
    }

    private func load() async {
        guard !Task.isCancelled, let owner = model.account?.id else { return }
        let role = model.role
        let token = UUID()
        let firstLoad = feed == nil
        generation = token
        do {
            let response = try await model.requireClient().tournaments()
            guard !Task.isCancelled, generation == token, owner == model.account?.id, role == model.role else { return }
            error = nil
            guard response != feed else { return }
            feed = response
            if let selectedSport, !sports.contains(selectedSport) { self.selectedSport = nil }
            if firstLoad { selectUpcomingMonth() }
        } catch {
            guard !Task.isCancelled, generation == token, owner == model.account?.id, role == model.role else { return }
            self.error = readableError(error)
        }
    }
}

enum CompetitionDates {
    static let calendar: Calendar = {
        var result = Calendar(identifier: .gregorian)
        result.firstWeekday = 2
        result.locale = Locale(identifier: "ru_RU")
        result.timeZone = PracticeCalendar.timeZone
        return result
    }()
    static func parse(_ day: String) -> Date? { APIDate.parse(day, timeZone: calendar.timeZone) }
    static func day(_ date: Date) -> String { APIDate.dateOnly(date, timeZone: calendar.timeZone) }
    static func monthStart(_ date: Date) -> Date { calendar.dateInterval(of: .month, for: date)?.start ?? date }
    static func step(_ month: Date, by count: Int) -> Date { calendar.date(byAdding: .month, value: count, to: month) ?? month }
    static func grid(for month: Date) -> [Date?] {
        let weekOffset = (calendar.component(.weekday, from: month) - calendar.firstWeekday + 7) % 7
        let count = calendar.range(of: .day, in: .month, for: month)?.count ?? 0
        return Array(repeating: nil, count: weekOffset) + (0..<count).map { calendar.date(byAdding: .day, value: $0, to: month) }
    }
    static func monthName(_ value: Date) -> String {
        let name = formatted(value, with: .dateTime.month(.wide).year())
        return name.prefix(1).uppercased() + name.dropFirst()
    }
    static func shortMonth(_ value: Date) -> String { formatted(value, with: .dateTime.month(.abbreviated)) }
    static func shortDay(_ value: Date) -> String { formatted(value, with: .dateTime.day().month(.abbreviated)) }
    static func writtenDay(_ value: Date) -> String { formatted(value, with: .dateTime.day().month(.wide)) }
    static func syncDate(_ value: Date) -> String { formatted(value, with: .dateTime.day().month(.abbreviated).hour().minute()) }
    static func range(from start: String, to end: String?) -> String {
        guard let first = parse(start) else { return start }
        guard let end, end != start, let last = parse(end) else { return writtenDay(first) }
        if calendar.isDate(first, equalTo: last, toGranularity: .month) {
            return "\(calendar.component(.day, from: first))–\(writtenDay(last))"
        }
        return "\(writtenDay(first)) – \(writtenDay(last))"
    }
    static func fullRange(from start: String, to end: String?) -> String {
        guard let first = parse(start) else { return start }
        let style = Date.FormatStyle.dateTime.day().month(.wide).year()
        guard let end, end != start, let last = parse(end) else { return formatted(first, with: style) }
        let final = formatted(last, with: style)
        if calendar.isDate(first, equalTo: last, toGranularity: .month) {
            return "\(calendar.component(.day, from: first))–\(final)"
        }
        let initial = calendar.isDate(first, equalTo: last, toGranularity: .year) ? writtenDay(first) : formatted(first, with: style)
        return "\(initial) – \(final)"
    }

    static func sport(_ id: String) -> String {
        switch id {
        case "bjj": "BJJ"
        case "grappling": "Грэпплинг"
        case "sambo": "Самбо"
        case "judo": "Дзюдо"
        case "jujitsu": "Джиу-джитсу"
        case "wrestling": "Борьба"
        default: id
        }
    }
    private static func formatted(_ value: Date, with style: Date.FormatStyle) -> String {
        var style = style.locale(calendar.locale ?? Locale(identifier: "ru_RU"))
        style.timeZone = calendar.timeZone
        return value.formatted(style)
    }
}
