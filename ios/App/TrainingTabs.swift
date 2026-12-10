import BorcuhaCore
import SwiftUI

struct TrainingTabs: View {
    private enum Destination: Hashable { case home, schedule, tournaments, materials, progress, team, finance }

    @Environment(AppModel.self) private var model
    @State private var selected: Destination = .home

    var body: some View {
        TabView(selection: $selected) {
            Tab("Главная", systemImage: "house", value: .home) {
                NavigationStack {
                    TrainingHome(role: model.role, showSchedule: { selected = .schedule }, showProgress: { selected = .progress })
                }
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
                    TournamentPlaceholder().toolbar(.hidden, for: .navigationBar)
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
    @Namespace private var sessionTransition
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(AppModel.self) private var model
    @State private var sessions = RemoteList<TrainingSession>()
    @State private var groups = RemoteList<TrainingGroup>()
    @State private var plans = RemoteList<Membership>()
    @State private var announcements = RemoteList<Announcement>()
    @State private var profile = false
    @State private var scan = false
    @State private var join = false
    @State private var invite = false
    @State private var payment = false
    @State private var coachPlans = RemoteList<Membership>()
    @State private var connections = RemoteList<CoachConnection>()
    @State private var createGroup = false
    @State private var createSession = false
    let role: Role
    let showSchedule: () -> Void
    let showProgress: () -> Void

    private var needsGroup: Bool {
        role == .coach && groups.loaded && groups.error == nil && groups.items.isEmpty
    }

    private var independentAthlete: Bool {
        role == .athlete && connections.loaded && connections.error == nil && connections.items.isEmpty
    }

    private var nextSession: TrainingSession? {
        sessions.items.filter {
            $0.status == .scheduled && (APIDate.parse($0.endsAt) ?? .distantPast) >= .now
        }
        .min { (APIDate.parse($0.startsAt) ?? .distantFuture) < (APIDate.parse($1.startsAt) ?? .distantFuture) }
    }

    var body: some View {
        SportPage {
            HStack(spacing: 8) {
                if typeSize.isAccessibilitySize {
                    BrandLogo(size: 48)
                } else {
                    ViewThatFits(in: .horizontal) {
                        BrandSignature()
                        BrandLogo(size: 48)
                    }
                }
                Spacer(minLength: 4)
                VStack(alignment: .trailing, spacing: 2) {
                    if let name = model.account?.name {
                        Text(name).font(.subheadline.weight(.semibold))
                    }
                    Text(role == .coach ? "Тренер" : "Спортсмен")
                        .font(.caption)
                        .foregroundStyle(TrainingStyle.secondaryText)
                }
                Button { profile = true } label: {
                    InitialsAvatar(name: model.account?.name ?? "", size: 40)
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Профиль")
            }
            .padding(.top, 5)
            if model.roundTimer.isActive {
                RoundTimerHomeEntry()
            }
            VStack(alignment: .leading, spacing: 4) {
                nextTraining
                quickActions
            }
            if !model.roundTimer.isActive {
                RoundTimerHomeEntry()
            }
            if role == .coach {
                if !needsGroup || nextSession != nil { groupSection }
            } else {
                membershipSection
            }
            announcementsSection
        }
        .navigationTitle("Главная")
        .toolbar(.hidden, for: .navigationBar)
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
        .sheet(isPresented: $createGroup) { GroupEditSheet { _ in await load() } }
        .sheet(isPresented: $createSession) { SessionEditSheet { _ in await load() } }
        .sheet(isPresented: $invite, onDismiss: { Task { await loadGroups() } }) { InvitationSheet() }
        .sheet(isPresented: $payment) { PaymentEditSheet(memberships: coachPlans.items, onSave: loadCoachPlans) }
        .task {
            if role == .athlete && model.pendingInvitation != nil { join = true }
            await load()
        }
        .onChange(of: model.pendingInvitation) { _, code in
            if code != nil && role == .athlete { join = true }
        }
        .refreshable { await load() }
    }

    @ViewBuilder private var nextTraining: some View {
        if let error = sessions.error {
            ProblemRow(message: error) { Task { await loadSessions() } }
        }
        if let session = nextSession {
            TrainingPoster {
                NavigationLink {
                    SessionDetailScreen(session: session, role: role, didChange: load)
                        .trainingZoom(id: session.id, in: sessionTransition, enabled: !reduceMotion)
                } label: {
                    VStack(alignment: .leading, spacing: 16) {
                        HStack(alignment: .top, spacing: 12) {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(sessionDay(session.startsAt))
                                    .font(.subheadline.weight(.medium))
                                Text("\(trainingTime(session.startsAt))–\(trainingTime(session.endsAt))")
                                    .font(.headline.monospacedDigit())
                            }
                            Spacer(minLength: 0)
                            if !typeSize.isAccessibilitySize {
                                Image("BrandRibbon")
                                    .resizable()
                                    .renderingMode(.original)
                                    .scaledToFit()
                                    .frame(width: 84, height: 45)
                                    .padding(.trailing, -20)
                                    .accessibilityHidden(true)
                            }
                        }
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text(session.groupName)
                                .font(TrainingStyle.display(.largeTitle))
                                .accessibilityAddTraits(.isHeader)
                            Spacer(minLength: 0)
                            Image(systemName: "arrow.up.right")
                                .font(.subheadline.weight(.semibold))
                                .accessibilityHidden(true)
                        }
                        VStack(alignment: .leading, spacing: 5) {
                            if !session.location.isEmpty {
                                Label(session.location, systemImage: "mappin")
                                    .font(.subheadline)
                            }
                            if role == .athlete {
                                Label(session.coachName, systemImage: "person")
                                    .font(.subheadline)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                    .matchedTransitionSource(id: session.id, in: sessionTransition)
                }
                .buttonStyle(.plain)
                .accessibilityHint("Подробности ближайшей тренировки")
                if role == .coach {
                    NavigationLink {
                        AttendanceRosterScreen(session: session, didChange: loadSessions)
                    } label: {
                        PosterAction(title: "Отметить спортсменов", symbol: "checklist")
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Отметить спортсменов, посещаемость")
                } else if session.isPresent {
                    Label("Присутствие отмечено", systemImage: "checkmark.circle.fill")
                        .font(.headline)
                        .frame(minHeight: 44)
                } else {
                    Button { scan = true } label: {
                        PosterAction(title: "Сканировать QR", symbol: "qrcode.viewfinder")
                    }
                    .buttonStyle(.plain)
                }
            }
        } else if sessions.loading && !sessions.loaded {
            ProgressView("Загрузка расписания…")
                .frame(maxWidth: .infinity, minHeight: 100)
        } else if sessions.loaded && sessions.error == nil {
            if (role == .coach && !groups.loaded && groups.error == nil) ||
                (role == .athlete && !connections.loaded && connections.error == nil) {
                ProgressView("Загрузка…").frame(maxWidth: .infinity, minHeight: 100)
            } else {
                TrainingPoster {
                    if needsGroup {
                        emptyTrainingText("Первая группа", detail: "Укажите название и вид спорта. Зал и расписание можно добавить позже.")
                        Button { createGroup = true } label: {
                            PosterAction(title: "Создать группу", symbol: "person.2")
                        }
                    } else if role == .coach {
                        emptyTrainingText("Ближайших занятий нет", detail: "Назначьте дату и время следующей тренировки группы.")
                        Button { createSession = true } label: {
                            PosterAction(title: "Добавить занятие", symbol: "calendar.badge.plus")
                        }
                    } else if independentAthlete {
                        emptyTrainingText("Тренировки с тренером", detail: "Введите код от тренера, чтобы видеть занятия группы и отмечать посещения.")
                        Button { join = true } label: {
                            PosterAction(title: "Подключить тренера", symbol: "person.badge.plus")
                        }
                    } else {
                        emptyTrainingText("Ближайших занятий нет", detail: "В календаре можно посмотреть прошедшие занятия и выбрать другую дату.")
                        Button(action: showSchedule) {
                            PosterAction(title: "Открыть расписание", symbol: "calendar")
                        }
                    }
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func emptyTrainingText(_ title: String, detail: String) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            Text(title)
                .font(TrainingStyle.display(.largeTitle))
                .accessibilityAddTraits(.isHeader)
            Text(detail).font(.body)
        }
    }

    private var quickActions: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 0) { quickLinks(vertical: false) }
            VStack(alignment: .leading, spacing: 0) { quickLinks(vertical: true) }
        }
        .buttonStyle(.plain)
        .padding(.top, 5)
    }

    @ViewBuilder private func quickLinks(vertical: Bool) -> some View {
        if role == .coach {
            if !needsGroup || nextSession != nil {
                NavigationLink { ScheduleScreen(role: .coach) } label: {
                    quickLabel("Календарь", symbol: "calendar", vertical: vertical)
                }
            }
            Button { invite = true } label: {
                quickLabel("Пригласить", symbol: "person.badge.plus", vertical: vertical)
            }
            if !coachPlans.items.isEmpty {
                Button { payment = true } label: {
                    quickLabel("Оплата", symbol: "wallet.bifold", vertical: vertical)
                }
            }
        } else {
            NavigationLink { ConnectionsScreen() } label: {
                quickLabel("Мои тренеры", symbol: "person.2", vertical: vertical)
            }
            if independentAthlete && nextSession == nil {
                Button(action: showProgress) {
                    quickLabel("Мой прогресс", symbol: "chart.xyaxis.line", vertical: vertical)
                }
            } else if nextSession?.isPresent != false {
                Button { scan = true } label: {
                    quickLabel("Сканировать QR", symbol: "qrcode.viewfinder", vertical: vertical)
                }
            } else {
                NavigationLink { FinanceScreen(role: .athlete, initialSection: .payments) } label: {
                    quickLabel("История оплат", symbol: "receipt", vertical: vertical)
                }
            }
        }
    }

    private func quickLabel(_ title: String, symbol: String, vertical: Bool) -> some View {
        Label(title, systemImage: symbol)
            .font(.subheadline.weight(.semibold))
            .fixedSize(horizontal: !vertical, vertical: true)
            .padding(.horizontal, 4)
            .frame(maxWidth: .infinity, minHeight: 46, alignment: vertical ? .leading : .center)
            .contentShape(Rectangle())
    }

    private var groupSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            SportSectionHeader("Группы")
            RemoteRows(source: groups, emptyTitle: "Пока нет групп",
                       emptyDescription: "Добавьте первую группу в разделе «Команда».", retry: loadGroups) { items in
                let visible = Array(items.prefix(3))
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(visible) { group in
                        NavigationLink { GroupDetailScreen(group: group, didChange: loadGroups) } label: {
                            SportRow { GroupLabel(group: group) }
                        }
                        .buttonStyle(.plain)
                        Divider().overlay(TrainingStyle.divider)
                    }
                }
            }
        }
    }

    private var membershipSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                SportSectionHeader("Абонементы")
                Spacer(minLength: 8)
                NavigationLink { FinanceScreen(role: .athlete) } label: {
                    SectionLinkLabel(title: "Все")
                }
                .accessibilityLabel("Все абонементы и история оплат")
            }
            RemoteRows(source: plans, emptyTitle: "Пока нет абонементов",
                       emptyDescription: "Здесь появятся абонементы, которые выдаст тренер.", retry: loadPlans) { items in
                MembershipPasses(items: items) { item in
                    MembershipDetailScreen(membership: item, role: .athlete, didChange: loadPlans)
                }
            }
        }
    }

    private var announcementsSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                SportSectionHeader("Объявления")
                Spacer(minLength: 8)
                NavigationLink { AnnouncementsScreen(role: role) } label: {
                    SectionLinkLabel(title: "Все")
                }
                .accessibilityLabel("Все объявления")
            }
            RemoteRows(source: announcements, emptyTitle: "Пока нет объявлений",
                       emptyDescription: role == .coach ? "Сообщения для групп появятся здесь." : "Здесь будут сообщения от тренеров.",
                       retry: loadAnnouncements) { items in
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(items.prefix(2), id: \.id) { item in
                        NavigationLink {
                            AnnouncementDetail(item: item, role: role, didChange: loadAnnouncements)
                        } label: {
                            SportRow { AnnouncementLabel(item: item, role: role) }
                        }
                        .buttonStyle(.plain)
                        Divider().overlay(TrainingStyle.divider)
                    }
                }
            }
        }
    }

    private func load() async {
        async let schedule: Void = loadSessions()
        async let news: Void = loadAnnouncements()
        if role == .coach {
            async let groupWork: Void = loadGroups()
            await loadCoachPlans()
            _ = await groupWork
        } else {
            async let coachWork: Void = loadConnections()
            await loadPlans()
            _ = await coachWork
        }
        _ = await (schedule, news)
    }

    private func loadConnections() async { await connections.load { try await model.requireClient().connections() } }
    private func loadSessions() async { await sessions.load { try await model.requireClient().sessions(role: role) } }
    private func loadCoachPlans() async { await coachPlans.load { try await model.requireClient().memberships(role: .coach) } }
    private func loadGroups() async { await groups.load { try await model.requireClient().groups(role: .coach) } }
    private func loadPlans() async { await plans.load { try await model.requireClient().memberships(role: .athlete) } }
    private func loadAnnouncements() async { await announcements.load { try await model.requireClient().announcements(role: role) } }
}


private struct SectionLinkLabel: View {
    let title: String

    var body: some View {
        HStack(spacing: 4) {
            Text(title)
            Image(systemName: "arrow.right").font(.caption.weight(.bold))
        }
        .font(.subheadline.weight(.semibold))
        .frame(minWidth: 44, minHeight: 44, alignment: .trailing)
        .contentShape(Rectangle())
    }
}

private struct TrainingPoster<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 18) { content }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
            .foregroundStyle(TrainingStyle.posterInk)
            .background(TrainingStyle.posterSurface)
            .clipShape(RoundedRectangle(cornerRadius: 14))
    }
}

private struct PosterAction: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    let title: String
    let symbol: String

    var body: some View {
        HStack(spacing: 10) {
            if !typeSize.isAccessibilitySize { Image(systemName: symbol).accessibilityHidden(true) }
            Text(title)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .layoutPriority(1)
            if !typeSize.isAccessibilitySize {
                Spacer(minLength: 6)
                Image(systemName: "arrow.right").accessibilityHidden(true)
            }
        }
        .font(.headline)
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
        .foregroundStyle(TrainingStyle.onPrimary)
        .background(TrainingStyle.action, in: RoundedRectangle(cornerRadius: 12))
        .contentShape(Rectangle())
    }
}

private struct TournamentPlaceholder: View {
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                Canvas { context, size in
                    let ink = GraphicsContext.Shading.color(TrainingStyle.graphite)
                    let w = size.width, h = size.height
                    let steps = [0.19, 0.39, 0.61, 0.81]
                    for mirrored in [false, true] {
                        func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
                            CGPoint(x: (mirrored ? 1 - x : x) * w, y: y * h)
                        }
                        var bracket = Path()
                        for (index, y) in steps.enumerated() {
                            bracket.move(to: point(0.10, y))
                            bracket.addLine(to: point(0.25, y))
                            bracket.addLine(to: point(0.25, index < 2 ? 0.29 : 0.71))
                        }
                        for y in [0.29, 0.71] {
                            bracket.move(to: point(0.25, y))
                            bracket.addLine(to: point(0.39, y))
                            bracket.addLine(to: point(0.39, 0.50))
                        }
                        bracket.move(to: point(0.39, 0.50))
                        bracket.addLine(to: point(0.50, 0.50))
                        context.stroke(bracket, with: ink, lineWidth: 2)
                    }
                    let side = min(w, h) * 0.08
                    let medal = CGRect(x: w * 0.5 - side / 2, y: h * 0.5 - side / 2, width: side, height: side)
                    context.fill(Path(ellipseIn: medal), with: .color(TrainingStyle.violet))
                }
                .aspectRatio(1.95, contentMode: .fit)
                .background(TrainingStyle.ivory, in: RoundedRectangle(cornerRadius: 14))
                .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 7) {
                    Text("Турниры пока недоступны")
                        .font(TrainingStyle.display(.title))
                        .accessibilityAddTraits(.isHeader)
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 8)
            .frame(maxWidth: 700)
            .frame(maxWidth: .infinity)
        }
        .background(TrainingStyle.canvas.ignoresSafeArea())
        .toolbarBackground(TrainingStyle.canvas, for: .navigationBar)
    }
}
