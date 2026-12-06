import BorcuhaCore
import SwiftUI

struct FinanceScreen: View {
    enum AthleteSection { case memberships, payments }

    @Environment(AppModel.self) private var model
    @State private var plans = RemoteList<Membership>()
    @State private var payments = RemoteList<Payment>()
    @State private var issue = false
    @State private var receipt = false
    let role: Role
    let initialSection: AthleteSection

    @State private var period = PaymentPeriod.month

    init(role: Role, initialSection: AthleteSection = .memberships) {
        self.role = role
        self.initialSection = initialSection
    }

    private var screenTitle: String {
        if role == .coach { return "Финансы" }
        return initialSection == .payments ? "История оплат" : "Абонементы"
    }

    var body: some View {
        SportPage {
            if role == .coach {
                overview
                history
                memberships
            } else if initialSection == .payments {
                history
                memberships
            } else {
                memberships
                history
            }
        }
        .navigationTitle(screenTitle)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(role == .coach ? .hidden : .visible, for: .navigationBar)
        .sheet(isPresented: $issue) { MembershipIssueSheet(onSave: load) }
        .sheet(isPresented: $receipt) { PaymentEditSheet(memberships: plans.items, onSave: load) }
        .task { await load() }
        .refreshable { await load() }
    }

    private var visiblePayments: [Payment] {
        let now = Date.now
        return payments.items.filter { period.includes($0.paidAt, relativeTo: now) }
    }

    private var overview: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("Получено").font(.headline)
                Spacer(minLength: 4)
                Picker("Период", selection: $period) {
                    ForEach(PaymentPeriod.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.menu)
                .font(.subheadline)
                .frame(minHeight: 44)
            }
            if payments.loaded && payments.error == nil {
                totals
            } else if payments.loading {
                ProgressView("Загрузка оплат…")
            }
            if !plans.items.isEmpty {
                Button("Записать оплату", systemImage: "plus") { receipt = true }
                    .buttonStyle(SportPrimaryButtonStyle())
                    .padding(.top, 8)
            }
        }
        .sensoryFeedback(.selection, trigger: period)
    }

    private var totals: some View {
        let byCurrency = Dictionary(grouping: visiblePayments, by: \.currency)
        let currencies = byCurrency.keys.sorted()
        return VStack(alignment: .leading, spacing: 4) {
            if currencies.isEmpty {
                Text("0 ₽")
            }
            ForEach(currencies, id: \.self) { currency in
                Text(formattedTotal(byCurrency[currency, default: []], currency: currency))
            }
        }
        .font(TrainingStyle.display(size: 49, relativeTo: .largeTitle))
        .monospacedDigit()
        .contentTransition(.numericText())
    }

    private func formattedTotal(_ items: [Payment], currency: String) -> String {
        var total = 0
        for item in items {
            let (amount, overflow) = total.addingReportingOverflow(item.amountMinor)
            guard !overflow else { return "Сумма недоступна" }
            total = amount
        }
        return Money.formatted(total, currency: currency)
    }

    private var memberships: some View {
        VStack(alignment: .leading, spacing: 10) {
            if role == .coach || initialSection != .memberships {
                HStack {
                    SportSectionHeader("Абонементы")
                    Spacer(minLength: 4)
                    if role == .coach {
                        Button("Выдать", systemImage: "plus") { issue = true }
                            .buttonStyle(TrainingTextButtonStyle())
                            .accessibilityLabel("Выдать абонемент")
                    }
                }
            }
            RemoteRows(source: plans, emptyTitle: "Пока нет абонементов",
                       emptyDescription: role == .coach ? "Абонемент можно выдать подключённому спортсмену." : "Здесь появятся абонементы ваших тренеров.",
                       retry: loadPlans) { items in
                if role == .athlete {
                    MembershipPasses(items: items) { item in
                        MembershipDetailScreen(membership: item, role: role, didChange: load)
                    }
                } else {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(items) { item in
                            NavigationLink {
                                MembershipDetailScreen(membership: item, role: role, didChange: load)
                            } label: { SportRow { MembershipLabel(membership: item, role: role) } }
                            .buttonStyle(.plain)
                            if item.id != items.last?.id { Divider().overlay(TrainingStyle.divider) }
                        }
                    }
                }
            }
        }
    }

    private var history: some View {
        VStack(alignment: .leading, spacing: 10) {
            if role == .coach || initialSection != .payments { SportSectionHeader("История оплат") }
            RemoteRows(source: payments, emptyTitle: "Пока нет записей об оплате",
                       emptyDescription: "Здесь появятся оплаты, которые запишет тренер.", retry: loadPayments) { items in
                let visible = role == .coach ? visiblePayments : items
                if visible.isEmpty {
                    EmptyRow(title: "За этот период оплат нет", description: "Выберите другой период, чтобы посмотреть предыдущие записи.")
                } else {
                    LazyVStack(alignment: .leading, spacing: 8) {
                        ForEach(visible) { payment in
                            PaymentLabel(payment: payment, showAthlete: role == .coach,
                                         membership: plans.items.first { $0.id == payment.membershipId })
                            if payment.id != visible.last?.id { Divider().overlay(TrainingStyle.divider) }
                        }
                    }
                }
            }
        }
    }

    private func load() async {
        async let first: Void = loadPlans()
        async let second: Void = loadPayments()
        _ = await (first, second)
    }

    private func loadPlans() async { await plans.load { try await model.requireClient().memberships(role: role) } }
    private func loadPayments() async { await payments.load { try await model.requireClient().payments(role: role) } }
}

private enum PaymentPeriod: String, CaseIterable, Identifiable {
    case month = "Этот месяц"
    case recent = "Последние 30 дней"
    case all = "Всё время"

    var id: Self { self }

    func includes(_ value: String, relativeTo now: Date) -> Bool {
        guard self != .all else { return true }
        guard let date = APIDate.parse(value) else { return false }
        let calendar = Calendar.current
        switch self {
        case .month:
            return calendar.isDate(date, equalTo: now, toGranularity: .month)
        case .recent:
            let today = calendar.startOfDay(for: now)
            let start = calendar.date(byAdding: .day, value: -29, to: today) ?? today
            return date >= start && date <= now
        case .all:
            return true
        }
    }
}

struct MembershipPasses<Destination: View>: View {
    @Namespace private var passTransition
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var current: String?
    let items: [Membership]
    @ViewBuilder let destination: (Membership) -> Destination

    private var sorted: [Membership] {
        items.filter { $0.status == "active" } + items.filter { $0.status != "active" }
    }

    var body: some View {
        if sorted.count == 1, let item = sorted.first {
            passLink(item)
        } else {
            VStack(alignment: .leading, spacing: 7) {
                ScrollView(.horizontal) {
                    LazyHStack(alignment: .top, spacing: 10) {
                        ForEach(sorted) { item in
                            passLink(item)
                                .containerRelativeFrame(.horizontal) { width, _ in max(0, width - 32) }
                                .id(item.id)
                        }
                    }
                    .scrollTargetLayout()
                }
                .scrollIndicators(.hidden)
                .scrollTargetBehavior(.viewAligned(limitBehavior: .always))
                .scrollPosition(id: $current, anchor: .leading)
                let index = sorted.firstIndex { $0.id == current } ?? 0
                Text("Абонемент \(index + 1) из \(sorted.count)")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(TrainingStyle.secondaryText)
                    .accessibilityHidden(true)
            }
        }
    }

    private func passLink(_ item: Membership) -> some View {
        NavigationLink {
            destination(item)
                .trainingZoom(id: item.id, in: passTransition, enabled: !reduceMotion)
        } label: {
            MembershipPass(membership: item)
                .matchedTransitionSource(id: item.id, in: passTransition)
        }
        .buttonStyle(.plain)
    }
}

private struct MembershipPass: View {
    let membership: Membership

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(membership.title)
                        .font(TrainingStyle.display(.title3))
                    Text(membership.coachName)
                        .font(.subheadline)
                }
                Spacer(minLength: 4)
                Image(systemName: "arrow.up.right")
                    .font(.subheadline.weight(.semibold))
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 17)
            .padding(.top, 15)
            .padding(.bottom, 10)
            Canvas { context, size in
                let y = size.height / 2
                var line = Path()
                line.move(to: CGPoint(x: 0, y: y))
                line.addLine(to: CGPoint(x: size.width, y: y))
                context.stroke(line, with: .color(TrainingStyle.printInk.opacity(0.35)),
                               style: StrokeStyle(lineWidth: 0.8, dash: [3, 3]))
                for x in [CGFloat.zero, size.width] {
                    context.fill(Path(ellipseIn: CGRect(x: x - 5, y: y - 5, width: 10, height: 10)), with: .color(TrainingStyle.canvas))
                }
            }
            .frame(height: 10)
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 6) {
                if let remaining = membership.visitsRemaining, let total = membership.visitsTotal, total > 0 {
                    ViewThatFits(in: .horizontal) {
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text("\(remaining) / \(total)").font(TrainingStyle.display(.title)).monospacedDigit()
                            Text("посещений осталось").font(.subheadline)
                        }
                        VStack(alignment: .leading, spacing: 2) {
                            Text("\(remaining) / \(total)").font(TrainingStyle.display(.title)).monospacedDigit()
                            Text("посещений осталось").font(.subheadline)
                        }
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("Осталось посещений: \(remaining) из \(total)")
                }
                if let end = membership.endsOn {
                    Label("До \(trainingDate(end))", systemImage: "calendar")
                        .font(.headline)
                }
                Text(MembershipLabel.membershipStatus(membership.status))
                    .font(.caption.weight(.semibold))
            }
            .padding(.horizontal, 17)
            .padding(.top, 4)
            .padding(.bottom, 14)
        }
        .foregroundStyle(TrainingStyle.printInk)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(TrainingStyle.paper)
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

struct MembershipLabel: View {
    let membership: Membership
    let role: Role

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(membership.title).font(.headline)
            Text(role == .coach ? membership.athleteName : membership.coachName)
                .foregroundStyle(.secondary)
            if let remaining = membership.visitsRemaining, let total = membership.visitsTotal {
                Text("Осталось посещений: \(remaining) из \(total)").monospacedDigit()
            }
            if let end = membership.endsOn {
                Text("Действует до \(trainingDate(end))")
            }
            Text(Self.membershipStatus(membership.status))
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
        .padding(.vertical, 6)
        .frame(minHeight: 44, alignment: .leading)
    }

    static func membershipStatus(_ status: String) -> String {
        switch status {
        case "active": "Действует"
        case "pending", "upcoming", "scheduled": "Скоро начнётся"
        case "expired": "Срок истёк"
        case "exhausted", "depleted": "Посещения закончились"
        case "cancelled", "inactive": "Не действует"
        default: "Статус уточняется"
        }
    }
}

private struct PaymentLabel: View {
    let payment: Payment
    let showAthlete: Bool
    var membership: Membership?

    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 5))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 12))
        layout {
            VStack(alignment: .leading, spacing: 4) {
                if showAthlete { Text(payment.athleteName).font(.headline) }
                if let membership {
                    Text(showAthlete ? membership.title : "\(membership.coachName) · \(membership.title)")
                        .font(showAthlete ? .subheadline : .headline)
                }
                Text(trainingDate(payment.paidAt))
                    .font(.subheadline)
                    .foregroundStyle(TrainingStyle.secondaryText)
                if let note = payment.note.optionalValue {
                    Text(note).font(.subheadline).foregroundStyle(TrainingStyle.secondaryText)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Text(Money.formatted(payment.amountMinor, currency: payment.currency))
                .font(.headline.monospacedDigit())
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, 8)
        .accessibilityElement(children: .combine)
    }
}

struct MembershipDetailScreen: View {
    @Environment(AppModel.self) private var model
    @State private var payments = RemoteList<Payment>()
    @State private var add = false
    let membership: Membership
    let role: Role
    let didChange: () async -> Void

    var body: some View {
        List {
            Section {
                MembershipLabel(membership: membership, role: role)
                LabeledContent("Начало", value: trainingDate(membership.startsOn))
                LabeledContent("Стоимость", value: Money.formatted(membership.priceMinor, currency: membership.currency))
            }
            Section("История оплат по абонементу") {
                if role == .coach {
                    Button("Записать оплату", systemImage: "plus") { add = true }.frame(minHeight: 44)
                }
                RemoteRows(source: payments, emptyTitle: "Пока нет записей об оплате",
                           emptyDescription: "Здесь появятся зарегистрированные оплаты.", retry: load) { items in
                    ForEach(items, id: \.id) { PaymentLabel(payment: $0, showAthlete: false) }
                }
            }
        }
        .navigationTitle("Абонемент")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $add) {
            PaymentEditSheet(memberships: [membership], selected: membership.id) {
                await load()
                await didChange()
            }
        }
        .task { await load() }
        .refreshable { await load() }
    }

    private func load() async {
        await payments.load { try await model.requireClient().payments(role: role).filter { $0.membershipId == membership.id } }
    }
}

private struct MembershipIssueSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(AppModel.self) private var model
    @State private var athletes = RemoteList<AthleteSummary>()
    @State private var groups = RemoteList<TrainingGroup>()
    @State private var athleteId: String?
    @State private var groupId: String?
    @State private var title = ""
    @State private var type: MembershipType = .period
    @State private var price = ""
    @State private var payment = ""
    @State private var visits = ""
    @State private var startsOn = Date.now
    @State private var endsOn = Calendar.current.date(byAdding: .month, value: 1, to: .now) ?? .now
    @State private var paidAt = Date.now
    @State private var note = ""
    @State private var action = ActionState()
    @State private var submission = FinanceSubmission<MembershipCreate>()
    let onSave: () async -> Void

    private var groupsForAthlete: [TrainingGroup] {
        let eligible = athletes.items.first(where: { $0.id == athleteId })?.groupIds ?? []
        return groups.items.filter { eligible.contains($0.id) }
    }

    private var validVisits: Int? {
        guard let number = Int(visits.trimmed), (1...10_000).contains(number) else { return nil }
        return number
    }

    private var input: MembershipCreate? {
        let first = APIDate.dateOnly(startsOn)
        let last = APIDate.dateOnly(endsOn)
        guard let athleteId, !title.trimmed.isEmpty,
              let priceMinor = amount(price), let paymentMinor = amount(payment),
              type == .period ? first <= last : validVisits != nil else { return nil }
        return MembershipCreate(athleteId: athleteId, groupId: groupId, title: title.trimmed,
                                type: type, priceMinor: priceMinor, startsOn: first,
                                endsOn: type == .period ? last : nil, visitsTotal: type == .visits ? validVisits : nil,
                                paymentAmountMinor: paymentMinor, paidAt: APIDate.timestamp(paidAt), note: note.optionalValue)
    }

    var body: some View {
        EditSheet(title: "Выдать абонемент", action: action, uncertain: submission.requiresRetry) {
            Group {
                Section("Кому") {
                    RemoteRows(source: athletes, emptyTitle: "Пока нет спортсменов",
                               emptyDescription: "Пригласите спортсмена через раздел «Команда».", retry: loadAthletes) { items in
                        Picker("Спортсмен", selection: $athleteId) {
                            Text("Выберите спортсмена").tag(String?.none)
                            ForEach(items, id: \.id) { Text($0.name).tag(Optional($0.id)) }
                        }
                    }
                    if let error = groups.error { ProblemRow(message: error) { Task { await loadGroups() } } }
                    if groups.loading { ProgressView("Загрузка групп…") }
                    if !groupsForAthlete.isEmpty {
                        Picker("Группа", selection: $groupId) {
                            Text("Без ограничения").tag(String?.none)
                            ForEach(groupsForAthlete, id: \.id) { Text($0.name).tag(Optional($0.id)) }
                        }
                    }
                }
                Section("Абонемент") {
                    TextField("Название", text: $title).frame(minHeight: 44)
                    Picker("Тип", selection: $type) {
                        Text("На период").tag(MembershipType.period)
                        Text("На посещения").tag(MembershipType.visits)
                    }
                    DatePicker("Начало действия", selection: $startsOn, displayedComponents: .date)
                    if type == .period {
                        DatePicker("Конец действия", selection: $endsOn, in: Calendar.current.startOfDay(for: startsOn)..., displayedComponents: .date)
                    } else {
                        TextField("Количество посещений", text: $visits)
                            .keyboardType(.numberPad)
                            .frame(minHeight: 44)
                    }
                    TextField("Стоимость, ₽", text: $price).keyboardType(.decimalPad).frame(minHeight: 44)
                }
                Section {
                    TextField("Получено, ₽", text: $payment).keyboardType(.decimalPad).frame(minHeight: 44)
                    DatePicker("Дата оплаты", selection: $paidAt, in: ...Date.now)
                    TextField("Комментарий к оплате", text: $note, axis: .vertical).frame(minHeight: 44)
                } header: {
                    Text("Оплата")
                } footer: {
                    Text("Укажите фактически полученную сумму или 0, если оплаты ещё не было.")
                }
            }
            .disabled(action.busy || submission.requiresRetry)
            .environment(\.locale, Locale(identifier: "ru_RU"))
            if let error = action.error { ProblemRow(message: error) }
            if submission.requiresRetry {
                Text("Повторите сохранение, чтобы проверить результат предыдущей попытки.")
                    .foregroundStyle(.secondary)
            }
            MutationButton(title: submission.requiresRetry ? "Повторить сохранение" : "Выдать абонемент", state: action, disabled: input == nil) {
                guard let input else { return }
                let client = try model.requireClient()
                try await submission.send(input) { input, key in
                    _ = try await client.createMembership(input, idempotencyKey: key)
                }
                await onSave()
                dismiss()
            }
        }
        .task {
            async let first: Void = loadAthletes()
            async let second: Void = loadGroups()
            _ = await (first, second)
        }
        .onChange(of: athleteId) { groupId = nil }
        .onChange(of: startsOn) { _, value in
            if endsOn < Calendar.current.startOfDay(for: value) { endsOn = value }
        }
    }

    private func loadAthletes() async { await athletes.load { try await model.requireClient().athletes() } }
    private func loadGroups() async { await groups.load { try await model.requireClient().groups(role: .coach) } }
}

struct PaymentEditSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(AppModel.self) private var model
    @State private var membershipId: String?
    @State private var paid = ""
    @State private var paidAt = Date.now
    @State private var note = ""
    @State private var action = ActionState()
    @State private var submission = FinanceSubmission<PaymentCreate>()
    let memberships: [Membership]
    let onSave: () async -> Void

    init(memberships: [Membership], selected: String? = nil, onSave: @escaping () async -> Void) {
        self.memberships = memberships
        self.onSave = onSave
        _membershipId = State(initialValue: selected)
    }

    private var input: PaymentCreate? {
        guard let membershipId, let value = amount(paid), value > 0 else { return nil }
        return PaymentCreate(membershipId: membershipId, amountMinor: value, paidAt: APIDate.timestamp(paidAt), note: note.trimmed)
    }

    var body: some View {
        EditSheet(title: "Записать оплату", action: action, uncertain: submission.requiresRetry) {
            Section {
                Picker("Абонемент", selection: $membershipId) {
                    Text("Выберите абонемент").tag(String?.none)
                    ForEach(memberships, id: \.id) { Text("\($0.athleteName) · \($0.title)").tag(Optional($0.id)) }
                }
                TextField("Получено, ₽", text: $paid).keyboardType(.decimalPad).frame(minHeight: 44)
                DatePicker("Дата оплаты", selection: $paidAt, in: ...Date.now)
                TextField("Комментарий к оплате", text: $note, axis: .vertical).frame(minHeight: 44)
            }
            .disabled(action.busy || submission.requiresRetry)
            .environment(\.locale, Locale(identifier: "ru_RU"))
            if let error = action.error { ProblemRow(message: error) }
            if submission.requiresRetry {
                Text("Повторите сохранение, чтобы проверить результат предыдущей попытки.")
                    .foregroundStyle(.secondary)
            }
            MutationButton(title: submission.requiresRetry ? "Повторить сохранение" : "Сохранить оплату", state: action, disabled: input == nil) {
                guard let input else { return }
                let client = try model.requireClient()
                try await submission.send(input) { input, key in
                    _ = try await client.createPayment(input, idempotencyKey: key)
                }
                await onSave()
                dismiss()
            }
        }
    }
}

@MainActor @Observable
private final class FinanceSubmission<Input: Equatable & Sendable> {
    private var previous: Input?
    private var key = UUID()
    private(set) var requiresRetry = false

    func send(_ input: Input, operation: @MainActor (Input, UUID) async throws -> Void) async throws {
        if previous != input { key = UUID() }
        previous = input
        do {
            try await operation(input, key)
            requiresRetry = false
        } catch {
            if let api = error as? BorcuhaError,
               case let .server(status, _, _) = api, (400..<500).contains(status) {
                requiresRetry = false
            } else {
                requiresRetry = true
            }
            throw error
        }
    }
}

private func amount(_ value: String) -> Int? {
    Money.minorUnits(from: value) ?? Money.minorUnits(from: value, locale: Locale(identifier: "en_US_POSIX"))
}
