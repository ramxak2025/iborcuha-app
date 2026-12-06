import BorcuhaCore
import SwiftUI

struct TrainingTabs: View {
    private enum Destination: Hashable { case home, schedule, tournaments, materials, progress, team, finance }

    @Environment(AppModel.self) private var model
    @State private var selected: Destination = .home

    var body: some View {
        TabView(selection: $selected) {
            Tab("Главная", systemImage: "house", value: .home) {
                NavigationStack { TrainingHome(role: model.role) }
                    .id(model.role)
            }
            if model.role == .athlete {
                Tab("Расписание", systemImage: "calendar", value: .schedule) {
                    NavigationStack { ScheduleScreen(role: .athlete) }
                }
            } else {
                Tab("Команда", systemImage: "person.2", value: .team) {
                    NavigationStack { TeamScreen() }
                }
            }
            Tab("Турниры", systemImage: "trophy", value: .tournaments) {
                NavigationStack {
                    ContentUnavailableView(
                        "Турниры ещё недоступны",
                        systemImage: "trophy",
                        description: Text("Здесь появится раздел соревнований.")
                    )
                    .navigationTitle("Турниры")
                }
            }
            if model.role == .coach {
                Tab("Финансы", systemImage: "wallet.bifold", value: .finance) {
                    NavigationStack { FinanceScreen(role: .coach) }
                }
            }
            Tab("Материалы", systemImage: "play.rectangle", value: .materials) {
                NavigationStack { MaterialsScreen(role: model.role) }
                    .id(model.role)
            }
            if model.role == .athlete {
                Tab("Прогресс", systemImage: "chart.line.uptrend.xyaxis", value: .progress) {
                    NavigationStack { ProgressScreen() }
                }
            }
        }
        .onChange(of: model.role) { selected = .home }
        .onChange(of: model.pendingInvitation) { _, value in
            if value != nil { selected = .home }
        }
        .sheet(item: Binding(get: { model.authLink }, set: { model.authLink = $0 })) { link in
            AuthLinkSheet(link: link) { model.authNotice = $0 }
        }
    }
}

struct TrainingHome: View {
    @Environment(AppModel.self) private var model
    @State private var sessions = RemoteList<TrainingSession>()
    @State private var groups = RemoteList<TrainingGroup>()
    @State private var plans = RemoteList<Membership>()
    @State private var announcements = RemoteList<Announcement>()
    @State private var profile = false
    @State private var scan = false
    @State private var join = false
    let role: Role

    private var nextSession: TrainingSession? {
        sessions.items.filter {
            $0.status == .scheduled && (APIDate.parse($0.endsAt) ?? .distantPast) >= .now
        }
        .min { $0.startsAt < $1.startsAt }
    }

    var body: some View {
        List {
            if let account = model.account {
                identity(account.name)
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                    .listRowInsets(EdgeInsets(top: 0, leading: 5, bottom: 4, trailing: 5))
            }
            Section("Ближайшая тренировка") {
                if let error = sessions.error { ProblemRow(message: error) { Task { await loadSessions() } } }
                if let session = nextSession {
                    sessionFeature(session)
                } else if sessions.loading && !sessions.loaded {
                    ProgressView("Загрузка расписания…")
                } else if sessions.loaded && sessions.error == nil {
                    VStack(alignment: .leading, spacing: 9) {
                        Text("Пока без тренировок")
                            .font(.system(.title2, weight: .black).width(.condensed))
                            .accessibilityAddTraits(.isHeader)
                        Text(role == .coach ? "Создайте занятие для группы в календаре." : "Тренировка появится здесь, когда тренер добавит её в расписание.")
                            .foregroundStyle(.secondary)
                        if role == .athlete {
                            Button("Подключить тренера", systemImage: "person.badge.plus") { join = true }
                                .frame(minHeight: 44, alignment: .leading)
                        } else {
                            NavigationLink("Открыть календарь") { ScheduleScreen(role: .coach) }
                                .frame(minHeight: 44, alignment: .leading)
                        }
                    }
                    .padding(.vertical, 9)
                }
                if role == .athlete && nextSession == nil {
                    Button("Сканировать QR тренировки", systemImage: "qrcode.viewfinder") { scan = true }
                        .frame(minHeight: 44, alignment: .leading)
                }
            }
            if role == .coach {
                Section("Группы") {
                    RemoteRows(source: groups, emptyTitle: "Пока нет групп",
                               emptyDescription: "Добавьте первую группу в разделе «Команда».", retry: loadGroups) { items in
                        ForEach(items.prefix(3), id: \.id) { group in
                            NavigationLink { GroupDetailScreen(group: group, didChange: loadGroups) } label: { GroupLabel(group: group) }
                        }
                    }
                    NavigationLink("Календарь занятий", destination: ScheduleScreen(role: .coach))
                        .frame(minHeight: 44)
                }
            } else {
                Section("Абонементы") {
                    RemoteRows(source: plans, emptyTitle: "Пока нет абонементов",
                               emptyDescription: "Здесь появятся абонементы, которые выдаст тренер.", retry: loadPlans) { items in
                        ForEach(items.prefix(3), id: \.id) { item in
                            MembershipLabel(membership: item, role: .athlete)
                        }
                    }
                    NavigationLink("Абонементы и история оплат", destination: FinanceScreen(role: .athlete))
                        .frame(minHeight: 44)
                    NavigationLink("Мои тренеры", destination: ConnectionsScreen())
                        .frame(minHeight: 44)
                }
            }
            Section("Объявления") {
                RemoteRows(source: announcements, emptyTitle: "Пока нет объявлений",
                           emptyDescription: role == .coach ? "Сообщения для групп появятся здесь." : "Здесь будут сообщения от тренеров.",
                           retry: loadAnnouncements) { items in
                    ForEach(items.prefix(2), id: \.id) { item in
                        NavigationLink {
                            AnnouncementDetail(item: item, role: role, didChange: loadAnnouncements)
                        } label: { AnnouncementLabel(item: item, role: role) }
                    }
                }
                NavigationLink("Все объявления", destination: AnnouncementsScreen(role: role))
                    .frame(minHeight: 44)
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("Главная")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { profile = true } label: {
                    Image(systemName: "person.crop.circle")
                        .font(.title2)
                        .frame(minWidth: 44, minHeight: 44)
                }
                .accessibilityLabel("Профиль")
            }
        }
        .sheet(isPresented: $profile, onDismiss: { Task { await load() } }) { ProfileScreen() }
        .sheet(isPresented: $scan, onDismiss: { Task { await loadSessions(); await loadPlans() } }) {
            CheckInScreen()
        }
        .sheet(isPresented: $join, onDismiss: {
            model.pendingInvitation = nil
            Task { await load() }
        }) {
            JoinCoachSheet(initialCode: model.pendingInvitation ?? "") {}
        }
        .task {
            if role == .athlete && model.pendingInvitation != nil { join = true }
            await load()
        }
        .onChange(of: model.pendingInvitation) { _, code in
            if code != nil && role == .athlete { join = true }
        }
        .refreshable { await load() }
    }

    private func identity(_ name: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(name).font(.title3.weight(.bold))
            Text(role == .coach ? "Режим тренера" : "Режим спортсмена")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private func sessionFeature(_ session: TrainingSession) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: 14) {
                    timeLabel(session)
                    Text(trainingDate(session.startsAt)).font(.subheadline.weight(.medium))
                }
                VStack(alignment: .leading) {
                    timeLabel(session)
                    Text(trainingDate(session.startsAt)).font(.subheadline.weight(.medium))
                }
            }
            Text(session.groupName).font(.headline)
            if role == .athlete {
                Text(session.coachName).font(.subheadline)
            }
            if !session.location.isEmpty {
                Label(session.location, systemImage: "location")
                    .font(.subheadline)
            }
            if role == .coach {
                NavigationLink {
                    AttendanceRosterScreen(session: session, didChange: loadSessions)
                } label: {
                    Text("Открыть посещаемость")
                        .font(.subheadline.weight(.semibold))
                        .frame(minHeight: 44, alignment: .leading)
                }
            } else if session.isPresent {
                Label("Присутствие отмечено", systemImage: "checkmark.circle")
                    .font(.subheadline)
            } else {
                Button {
                    scan = true
                } label: {
                    Label("Сканировать QR", systemImage: "qrcode.viewfinder")
                        .font(.subheadline.weight(.semibold))
                        .frame(minHeight: 44, alignment: .leading)
                }
                .buttonStyle(.borderless)
            }
        }
        .environment(\.colorScheme, .dark)
        .tint(.white)
        .foregroundStyle(.white)
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .listRowBackground(TrainingStyle.ink)
    }

    private func timeLabel(_ session: TrainingSession) -> some View {
        Text(trainingTime(session.startsAt))
            .font(TrainingStyle.display)
            .monospacedDigit()
            .accessibilityLabel("Начало в \(trainingTime(session.startsAt))")
    }

    private func load() async {
        async let schedule: Void = loadSessions()
        async let news: Void = loadAnnouncements()
        if role == .coach { await loadGroups() } else { await loadPlans() }
        _ = await (schedule, news)
    }

    private func loadSessions() async { await sessions.load { try await model.requireClient().sessions(role: role) } }
    private func loadGroups() async { await groups.load { try await model.requireClient().groups(role: .coach) } }
    private func loadPlans() async { await plans.load { try await model.requireClient().memberships(role: .athlete) } }
    private func loadAnnouncements() async { await announcements.load { try await model.requireClient().announcements(role: role) } }
}
