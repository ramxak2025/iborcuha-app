import BorcuhaCore
import SwiftUI

struct ScheduleScreen: View {
    @Namespace private var daySelection
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .title3) private var dayHeight = 73.0
    @State private var sessions = RemoteList<TrainingSession>()
    @State private var selectedDate = Date.now
    @State private var weekAnchor = Date.now
    @State private var loadedWeek: Date?
    @State private var jumpDate = Date.now
    @State private var calendarOpen = false
    @State private var add = false
    let role: Role

    private var calendar: Calendar {
        var calendar = Calendar.current
        calendar.firstWeekday = 2
        return calendar
    }

    private var locale: Locale { Locale(identifier: "ru_RU") }
    private var week: Date { startOfWeek(selectedDate) }

    private var weeks: [Date] {
        let start = startOfWeek(weekAnchor)
        return (-52...52).compactMap { calendar.date(byAdding: .weekOfYear, value: $0, to: start) }
    }

    private var daySessions: [TrainingSession] {
        sessions.items.filter { session in
            APIDate.parse(session.startsAt).map { calendar.isDate($0, inSameDayAs: selectedDate) } ?? false
        }
        .sorted { $0.startsAt < $1.startsAt }
    }

    var body: some View {
        SportPage {
            calendarPanel
            VStack(alignment: .leading, spacing: 12) {
                SportSectionHeader(scheduleHeading(.dateTime.weekday(.wide).day().month(.wide)))
                if let error = sessions.error {
                    ProblemRow(message: error) { Task { await load() } }
                }
                if loadedWeek == week && !daySessions.isEmpty {
                    sessionTimeline
                } else if sessions.loading || (loadedWeek != week && sessions.error == nil) {
                    ProgressView("Загрузка расписания…").frame(minHeight: 65)
                } else if sessions.error == nil {
                    Text("На этот день занятий нет.")
                        .foregroundStyle(TrainingStyle.secondaryText)
                    if let upcoming = nextAvailableSession, let date = APIDate.parse(upcoming.startsAt) {
                        Button { selectDate(date, animated: true) } label: {
                            VStack(alignment: .leading, spacing: 8) {
                                Divider()
                                HStack(alignment: .firstTextBaseline, spacing: 8) {
                                    Text("Ближайшее занятие")
                                        .font(.subheadline.weight(.semibold))
                                    Spacer(minLength: 4)
                                    Image(systemName: "arrow.right").font(.subheadline.weight(.semibold))
                                }
                                Text(upcoming.groupName).font(TrainingStyle.display(.title3))
                                Text("\(sessionDay(upcoming.startsAt)) · \(trainingTime(upcoming.startsAt))")
                                    .font(.subheadline)
                                    .foregroundStyle(TrainingStyle.secondaryText)
                            }
                            .padding(.vertical, 6)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                    if role == .coach {
                        Button("Добавить занятие", systemImage: "plus") { add = true }
                            .frame(minHeight: 44)
                    }
                }
            }
        }
        .navigationTitle(role == .coach ? "Календарь занятий" : "Расписание")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(role == .athlete ? .hidden : .visible, for: .navigationBar)
        .toolbar {
            if role == .coach {
                ToolbarItem(placement: .primaryAction) {
                    Button("Добавить занятие", systemImage: "plus") { add = true }
                        .labelStyle(.iconOnly)
                        .frame(minWidth: 44, minHeight: 44)
                }
            }
        }
        .sheet(isPresented: $calendarOpen) { dateJump }
        .sheet(isPresented: $add) {
            SessionEditSheet(initialDate: max(selectedDate, .now)) { newSession in
                if let date = APIDate.parse(newSession.startsAt) { selectDate(date) }
                await load()
            }
        }
        .task(id: week) { await load() }
        .refreshable { await load() }
    }

    private var nextAvailableSession: TrainingSession? {
        sessions.items
            .filter { item in
                guard item.status == .scheduled, let date = APIDate.parse(item.startsAt) else { return false }
                return calendar.compare(date, to: selectedDate, toGranularity: .day) == .orderedDescending
            }
            .min { $0.startsAt < $1.startsAt }
    }

    private var calendarPanel: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 0) {
                Button {
                    jumpDate = selectedDate
                    calendarOpen = true
                } label: {
                    HStack(spacing: 7) {
                        Text(scheduleHeading(.dateTime.month(.wide).year()))
                            .font(TrainingStyle.display(.title2))
                        Image(systemName: "chevron.down").font(.caption.weight(.bold))
                    }
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHint("Выбрать дату")
                Spacer(minLength: 0)
                weekButton(offset: -1, title: "Предыдущая неделя", icon: "chevron.left")
                weekButton(offset: 1, title: "Следующая неделя", icon: "chevron.right")
            }
            if typeSize.isAccessibilitySize {
                HStack {
                    dayButton(offset: -1, title: "Предыдущий день", icon: "chevron.left")
                    Spacer(minLength: 2)
                    Text(selectedDate.formatted(.dateTime.day().month(.wide).locale(locale)))
                        .font(.headline)
                    Spacer(minLength: 2)
                    dayButton(offset: 1, title: "Следующий день", icon: "chevron.right")
                }
                .padding(.horizontal, 4)
                .background(TrainingStyle.surface, in: RoundedRectangle(cornerRadius: 12))
            } else {
                TabView(selection: Binding(get: { week }, set: { start in showWeek(start) })) {
                    ForEach(weeks, id: \.self) { start in
                        weekStrip(start).tag(start)
                    }
                }
                .tabViewStyle(.page(indexDisplayMode: .never))
                .frame(height: dayHeight)
            }
        }
        .sensoryFeedback(.selection, trigger: calendar.startOfDay(for: selectedDate))
    }

    private func dayButton(offset: Int, title: String, icon: String) -> some View {
        Button {
            if let date = calendar.date(byAdding: .day, value: offset, to: selectedDate) {
                selectDate(date)
            }
        } label: {
            Image(systemName: icon).frame(width: 44, height: 44)
        }
        .accessibilityLabel(title)
    }

    private func weekStrip(_ start: Date) -> some View {
        let occupied = Set(sessions.items.compactMap { item -> Date? in
            guard item.status == .scheduled, let date = APIDate.parse(item.startsAt) else { return nil }
            return calendar.startOfDay(for: date)
        })
        return HStack(spacing: 0) {
            ForEach(0..<7, id: \.self) { offset in
                if let date = calendar.date(byAdding: .day, value: offset, to: start) {
                    let isSelected = calendar.isDate(date, inSameDayAs: selectedDate)
                    Button {
                        withAnimation(reduceMotion ? nil : .spring(response: 0.30, dampingFraction: 0.85)) {
                            selectedDate = date
                        }
                    } label: {
                        VStack(spacing: 3) {
                            Text(date.formatted(.dateTime.weekday(.abbreviated).locale(locale)).uppercased(with: locale))
                                .font(.caption2.weight(.semibold))
                            Text(date.formatted(.dateTime.day().locale(locale)))
                                .font(TrainingStyle.display(.title3).monospacedDigit())
                            Circle()
                                .fill(occupied.contains(calendar.startOfDay(for: date))
                                      ? (isSelected ? TrainingStyle.onPrimary : Color.primary) : .clear)
                                .frame(width: 5, height: 5)
                                .accessibilityHidden(true)
                        }
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .foregroundStyle(isSelected ? TrainingStyle.onPrimary : Color.primary)
                        .background {
                            if isSelected {
                                RoundedRectangle(cornerRadius: 10)
                                    .fill(TrainingStyle.action)
                                    .matchedGeometryEffect(id: "selected-day", in: daySelection)
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(date.formatted(.dateTime.weekday(.wide).day().month(.wide).locale(locale)))
                    .accessibilityValue(occupied.contains(calendar.startOfDay(for: date)) ? "Есть занятия" : "")
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
                }
            }
        }
    }

    private func weekButton(offset: Int, title: String, icon: String) -> some View {
        Button {
            if let start = calendar.date(byAdding: .weekOfYear, value: offset, to: week) {
                showWeek(start, animated: true)
            }
        } label: {
            Image(systemName: icon)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
    }

    private var sessionTimeline: some View {
        VStack(spacing: 0) {
            ForEach(daySessions) { item in
                NavigationLink {
                    SessionDetailScreen(session: item, role: role, didChange: load)
                } label: {
                    HStack(alignment: .top, spacing: 12) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(trainingTime(item.startsAt)).font(TrainingStyle.display(.title2))
                            Text(trainingTime(item.endsAt)).font(.caption).foregroundStyle(TrainingStyle.secondaryText)
                        }
                        .monospacedDigit()
                        .accessibilityLabel("С \(trainingTime(item.startsAt)) до \(trainingTime(item.endsAt))")
                        Rectangle()
                            .fill(item.status == .scheduled ? TrainingStyle.action : TrainingStyle.divider)
                            .frame(width: 2)
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 5) {
                            Text(item.groupName).font(.headline)
                            if role == .athlete { Text(item.coachName).font(.subheadline) }
                            if !item.location.isEmpty {
                                Label(item.location, systemImage: "location")
                                    .font(.subheadline)
                                    .foregroundStyle(TrainingStyle.secondaryText)
                            }
                            if item.status == .cancelled {
                                Text("Отменено").font(.caption.weight(.semibold)).foregroundStyle(TrainingStyle.secondaryText)
                            } else if role == .athlete && item.isPresent {
                                Label("Присутствие отмечено", systemImage: "checkmark.circle")
                                    .font(.caption.weight(.semibold)).foregroundStyle(TrainingStyle.success)
                            }
                        }
                        Spacer(minLength: 4)
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(TrainingStyle.secondaryText)
                            .accessibilityHidden(true)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(minHeight: 44, alignment: .leading)
                    .padding(.vertical, 14)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                if item.id != daySessions.last?.id { Divider() }
            }
        }
    }

    private var dateJump: some View {
        NavigationStack {
            ScrollView {
                DatePicker("Дата занятия", selection: $jumpDate, displayedComponents: .date)
                    .datePickerStyle(.graphical)
                    .environment(\.locale, locale)
                    .environment(\.calendar, calendar)
                    .padding()
            }
            .navigationTitle("Перейти к дате")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Отмена") { calendarOpen = false }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Готово") {
                        selectDate(jumpDate)
                        calendarOpen = false
                    }
                }
            }
        }
    }

    private func scheduleHeading(_ format: Date.FormatStyle) -> String {
        let value = selectedDate.formatted(format.locale(locale))
        return value.prefix(1).uppercased() + value.dropFirst()
    }

    private func startOfWeek(_ date: Date) -> Date {
        calendar.dateInterval(of: .weekOfYear, for: date)?.start ?? calendar.startOfDay(for: date)
    }

    private func selectDate(_ date: Date, animated: Bool = false) {
        withAnimation(animated && !reduceMotion ? .easeOut(duration: 0.22) : nil) {
            if !weeks.contains(startOfWeek(date)) { weekAnchor = date }
            selectedDate = date
        }
    }

    private func showWeek(_ start: Date, animated: Bool = false) {
        guard start != week else { return }
        let dayOffset = calendar.dateComponents([.day], from: week, to: calendar.startOfDay(for: selectedDate)).day ?? 0
        let date = calendar.date(byAdding: .day, value: dayOffset, to: start) ?? start
        selectDate(date, animated: animated)
    }

    private func load() async {
        let start = week
        guard let end = calendar.date(byAdding: .weekOfYear, value: 2, to: start) else { return }
        let loaded = await sessions.load {
            try await model.requireClient().sessions(role: role, from: APIDate.timestamp(start), to: APIDate.timestamp(end))
        }
        if loaded { loadedWeek = start }
    }
}

struct SessionLabel: View {
    let session: TrainingSession
    let role: Role

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(session.groupName).font(.headline)
            Label("\(trainingTime(session.startsAt))–\(trainingTime(session.endsAt))", systemImage: "clock")
                .monospacedDigit()
            if !session.location.isEmpty { Text(session.location).foregroundStyle(.secondary) }
            if role == .athlete { Text(session.coachName).foregroundStyle(.secondary) }
            if session.status == .cancelled {
                Text("Отменено").foregroundStyle(.secondary)
            } else if role == .athlete && session.isPresent {
                Label("Присутствие отмечено", systemImage: "checkmark.circle").foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 6)
        .frame(minHeight: 44, alignment: .leading)
    }
}

struct SessionDetailScreen: View {
    @Environment(AppModel.self) private var model
    @State private var session: TrainingSession
    @State private var edit = false
    @State private var scan = false
    @State private var qr = false
    @State private var cancelling = false
    @State private var checkedIn = false
    @State private var practice = false
    @State private var practiceFeed = AthletePracticeFeed()
    @State private var action = ActionState()
    let role: Role
    let didChange: () async -> Void

    init(session: TrainingSession, role: Role, didChange: @escaping () async -> Void) {
        _session = State(initialValue: session)
        self.role = role
        self.didChange = didChange
    }

    private var practiceDay: String? { APIDate.parse(session.startsAt).map { PracticeCalendar.day($0) } }

    var body: some View {
        SportPage {
            SportCard {
                VStack(alignment: .leading, spacing: 10) {
                    Text(trainingDate(session.startsAt))
                        .font(.subheadline)
                        .foregroundStyle(TrainingStyle.secondaryText)
                    Text(session.groupName)
                        .font(TrainingStyle.display(.largeTitle))
                        .accessibilityAddTraits(.isHeader)
                    Label("\(trainingTime(session.startsAt))–\(trainingTime(session.endsAt))", systemImage: "clock")
                        .font(.headline)
                        .monospacedDigit()
                    if !session.location.isEmpty {
                        Label(session.location, systemImage: "location")
                    }
                    if role == .athlete {
                        HStack(spacing: 8) {
                            InitialsAvatar(name: session.coachName, size: 28)
                                .accessibilityHidden(true)
                            Text(session.coachName)
                        }
                    }
                    if session.status == .cancelled {
                        Label("Занятие отменено", systemImage: "xmark.circle")
                            .foregroundStyle(TrainingStyle.secondaryText)
                    } else if role == .athlete && (session.isPresent || checkedIn) {
                        Label("Присутствие отмечено", systemImage: "checkmark.circle")
                            .foregroundStyle(TrainingStyle.success)
                    }
                }
            }
            if role == .coach {
                VStack(alignment: .leading, spacing: 8) {
                    SportSectionHeader("Посещаемость")
                    NavigationLink {
                        AttendanceRosterScreen(session: session, didChange: didChange)
                    } label: {
                        Label("Список спортсменов", systemImage: "person.2")
                    }
                    .buttonStyle(SportPrimaryButtonStyle())
                    if session.status == .scheduled {
                        Button("Показать QR для отметки", systemImage: "qrcode") { qr = true }
                            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    }
                }
            } else if session.status == .scheduled && !session.isPresent && !checkedIn {
                Button("Сканировать QR тренировки", systemImage: "qrcode.viewfinder") { scan = true }
                    .buttonStyle(SportPrimaryButtonStyle())
            }
            if session.status == .scheduled, let practiceDay {
                if role == .coach {
                    Button("Отработка группы", systemImage: "play.rectangle.on.rectangle") { practice = true }
                        .buttonStyle(TrainingTextButtonStyle()).accessibilityIdentifier("session.practice")
                } else {
                    PracticeFeedSection(feed: practiceFeed, date: practiceDay, groupID: session.groupId)
                }
            }
            if let error = action.error { ProblemRow(message: error) }
        }
        .modifier(LoadAthletePractice(feed: practiceFeed, date: practiceDay, groupID: session.groupId,
                                     enabled: role == .athlete && session.status == .scheduled && practiceDay != nil))
        .navigationTitle("Тренировка")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if role == .coach && session.status == .scheduled {
                ToolbarItem(placement: .primaryAction) {
                    Menu {
                        Button("Изменить занятие", systemImage: "pencil") { edit = true }
                        Button("Отменить занятие", systemImage: "xmark.circle", role: .destructive) { cancelling = true }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                            .frame(minWidth: 44, minHeight: 44)
                    }
                    .accessibilityLabel("Действия с занятием")
                }
            }
        }
        .disabled(action.busy)
        .sheet(isPresented: $edit) {
            SessionEditSheet(session: session) { updated in
                session = updated
                await didChange()
            }
        }
        .sheet(isPresented: $practice) {
            if let date = APIDate.parse(session.startsAt) {
                GroupPracticeEditor(groupID: session.groupId, groupName: session.groupName, date: date, fixedDate: true)
            }
        }
        .sheet(isPresented: $qr) { AttendanceQRScreen(session: session) }
        .sheet(isPresented: $scan) {
            CheckInScreen { sessionId in
                if sessionId == session.id { checkedIn = true }
                await didChange()
            }
        }
        .confirmationDialog("Отменить занятие?", isPresented: $cancelling, titleVisibility: .visible) {
            Button("Отменить занятие", role: .destructive) {
                Task {
                    await action.run {
                        session = try await model.requireClient().updateSession(id: session.id, SessionUpdate(status: .cancelled))
                        await didChange()
                    }
                }
            }
        } message: {
            Text("Если за занятие были списаны посещения, они вернутся в абонементы.")
        }
    }
}

struct SessionEditSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(AppModel.self) private var model
    @State private var groups = RemoteList<TrainingGroup>()
    @State private var groupId: String?
    @State private var startsAt: Date
    @State private var endsAt: Date
    @State private var location: String
    @State private var action = ActionState()
    let session: TrainingSession?
    let onSave: (TrainingSession) async -> Void

    init(session: TrainingSession? = nil, initialDate: Date = .now, onSave: @escaping (TrainingSession) async -> Void) {
        self.session = session
        self.onSave = onSave
        let nextHour = Calendar.current.date(byAdding: .hour, value: 1, to: initialDate) ?? initialDate
        let start = session.flatMap { APIDate.parse($0.startsAt) } ?? nextHour
        _startsAt = State(initialValue: start)
        _endsAt = State(initialValue: session.flatMap { APIDate.parse($0.endsAt) } ?? start.addingTimeInterval(3600))
        _location = State(initialValue: session?.location ?? "")
        _groupId = State(initialValue: session?.groupId)
    }

    var body: some View {
        EditSheet(title: session == nil ? "Новое занятие" : "Изменить занятие", action: action) {
            if session == nil {
                Section("Группа") {
                    RemoteRows(source: groups, emptyTitle: "Нет групп", emptyDescription: "Сначала создайте группу в разделе «Команда».", retry: load) { items in
                        Picker("Группа", selection: $groupId) {
                            Text("Выберите группу").tag(String?.none)
                            ForEach(items, id: \.id) { Text($0.name).tag(Optional($0.id)) }
                        }
                        .frame(minHeight: 44)
                    }
                }
            }
            Section("Дата и время") {
                DatePicker("Начало", selection: $startsAt)
                DatePicker("Окончание", selection: $endsAt)
                if endsAt <= startsAt { Text("Укажите окончание позже начала.").foregroundStyle(.secondary) }
            }
            .environment(\.locale, Locale(identifier: "ru_RU"))
            Section("Место") { TextField("Адрес или название зала", text: $location).frame(minHeight: 44) }
            if let error = action.error { ProblemRow(message: error) }
            MutationButton(title: "Сохранить занятие", state: action,
                           disabled: groupId == nil || endsAt <= startsAt || location.trimmed.isEmpty, operation: submit)
        }
        .task { if session == nil { await load() } }
        .onChange(of: groupId) { _, id in
            if location.trimmed.isEmpty, let group = groups.items.first(where: { $0.id == id }) {
                location = group.location
            }
        }
        .onChange(of: startsAt) { _, value in
            if endsAt <= value { endsAt = value.addingTimeInterval(3600) }
        }
    }

    private func load() async { await groups.load { try await model.requireClient().groups(role: .coach) } }

    private func submit() async throws {
        guard let groupId else { return }
        let client = try model.requireClient()
        let start = APIDate.timestamp(startsAt)
        let end = APIDate.timestamp(endsAt)
        let result: TrainingSession
        if let session {
            result = try await client.updateSession(id: session.id, SessionUpdate(startsAt: start, endsAt: end, location: location.trimmed))
        } else {
            result = try await client.createSession(SessionCreate(groupId: groupId, startsAt: start, endsAt: end, location: location.trimmed))
        }
        await onSave(result)
        dismiss()
    }
}
