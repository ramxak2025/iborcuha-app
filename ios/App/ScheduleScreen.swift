import BorcuhaCore
import SwiftUI

struct ScheduleScreen: View {
    @Environment(AppModel.self) private var model
    @State private var sessions = RemoteList<TrainingSession>()
    @State private var selectedDate = Date.now
    @State private var add = false
    let role: Role

    private var calendar: Calendar { .current }
    private var interval: DateInterval? { calendar.dateInterval(of: .month, for: selectedDate) }

    private var rows: [(day: Date, items: [TrainingSession])] {
        let dated: [(Date, TrainingSession)] = sessions.items.compactMap { item in
            guard let date = APIDate.parse(item.startsAt),
                  calendar.isDate(date, equalTo: selectedDate, toGranularity: .month) else { return nil }
            return (calendar.startOfDay(for: date), item)
        }
        let grouped = Dictionary(grouping: dated, by: { $0.0 })
        return grouped.sorted { $0.key < $1.key }.map { day, entries in
            (day, entries.map(\.1).sorted { $0.startsAt < $1.startsAt })
        }
    }

    var body: some View {
        List {
            Section {
                DatePicker("Месяц расписания", selection: $selectedDate, displayedComponents: .date)
                    .environment(\.locale, Locale(identifier: "ru_RU"))
                    .frame(minHeight: 44)
            }
            RemoteRows(source: sessions, emptyTitle: "В этом месяце занятий нет",
                       emptyDescription: role == .coach ? "Создайте занятие или выберите другой месяц." : "Выберите другой месяц или обновите расписание.",
                       retry: load) { _ in
                ForEach(rows, id: \.day) { day in
                    Section(day.day.formatted(.dateTime.weekday(.wide).day().month(.wide).locale(Locale(identifier: "ru_RU")))) {
                        ForEach(day.items, id: \.id) { item in
                            NavigationLink {
                                SessionDetailScreen(session: item, role: role, didChange: load)
                            } label: { SessionLabel(session: item, role: role) }
                        }
                    }
                }
            }
        }
        .navigationTitle(role == .coach ? "Календарь занятий" : "Расписание")
        .toolbar {
            if role == .coach {
                ToolbarItem(placement: .primaryAction) {
                    Button("Добавить занятие", systemImage: "plus") { add = true }
                        .labelStyle(.iconOnly)
                        .frame(minWidth: 44, minHeight: 44)
                }
            }
        }
        .sheet(isPresented: $add) {
            SessionEditSheet(initialDate: max(selectedDate, .now)) { newSession in
                if let date = APIDate.parse(newSession.startsAt) { selectedDate = date }
                await load()
            }
        }
        .task(id: interval?.start) { await load() }
        .refreshable { await load() }
    }

    private func load() async {
        let range = interval
        await sessions.load {
            try await model.requireClient().sessions(
                role: role,
                from: range.map { APIDate.timestamp($0.start) },
                to: range.map { APIDate.timestamp($0.end.addingTimeInterval(-1)) }
            )
        }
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
    @State private var action = ActionState()
    let role: Role
    let didChange: () async -> Void

    init(session: TrainingSession, role: Role, didChange: @escaping () async -> Void) {
        _session = State(initialValue: session)
        self.role = role
        self.didChange = didChange
    }

    var body: some View {
        List {
            Section(trainingDate(session.startsAt)) { SessionLabel(session: session, role: role) }
            if role == .coach {
                Section("Посещаемость") {
                    NavigationLink("Список спортсменов", destination: AttendanceRosterScreen(session: session, didChange: didChange))
                        .frame(minHeight: 44)
                    if session.status == .scheduled {
                        Button("Показать QR для отметки", systemImage: "qrcode") { qr = true }
                            .frame(minHeight: 44)
                    }
                }
                if session.status == .scheduled {
                    Section {
                        Button("Изменить занятие") { edit = true }.frame(minHeight: 44)
                        Button("Отменить занятие", role: .destructive) { cancelling = true }.frame(minHeight: 44)
                        if let error = action.error { ProblemRow(message: error) }
                    }
                }
            } else if session.status == .scheduled && !session.isPresent && !checkedIn {
                Button("Сканировать QR тренировки", systemImage: "qrcode.viewfinder") { scan = true }
                    .frame(minHeight: 44)
            } else if checkedIn {
                StatusText(message: "Присутствие отмечено")
            }
        }
        .navigationTitle("Тренировка")
        .navigationBarTitleDisplayMode(.inline)
        .disabled(action.busy)
        .sheet(isPresented: $edit) {
            SessionEditSheet(session: session) { updated in
                session = updated
                await didChange()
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

private struct SessionEditSheet: View {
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
