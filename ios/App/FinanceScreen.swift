import BorcuhaCore
import SwiftUI

struct FinanceScreen: View {
    @Environment(AppModel.self) private var model
    @State private var plans = RemoteList<Membership>()
    @State private var payments = RemoteList<Payment>()
    @State private var issue = false
    @State private var receipt = false
    let role: Role

    var body: some View {
        List {
            Section("Абонементы") {
                if role == .coach {
                    Button("Выдать абонемент", systemImage: "plus") { issue = true }.frame(minHeight: 44)
                }
                RemoteRows(source: plans, emptyTitle: "Пока нет абонементов",
                           emptyDescription: role == .coach ? "Абонемент можно выдать подключённому спортсмену." : "Здесь появятся абонементы ваших тренеров.",
                           retry: loadPlans) { items in
                    ForEach(items, id: \.id) { item in
                        NavigationLink {
                            MembershipDetailScreen(membership: item, role: role, didChange: load)
                        } label: { MembershipLabel(membership: item, role: role) }
                    }
                }
            }
            Section("История оплат") {
                if role == .coach && !plans.items.isEmpty {
                    Button("Записать оплату", systemImage: "plus") { receipt = true }.frame(minHeight: 44)
                }
                RemoteRows(source: payments, emptyTitle: "Пока нет записей об оплате",
                           emptyDescription: "Здесь появятся оплаты, которые запишет тренер.", retry: loadPayments) { items in
                    ForEach(items, id: \.id) { payment in
                        PaymentLabel(payment: payment, showAthlete: role == .coach,
                                     membership: plans.items.first { $0.id == payment.membershipId })
                    }
                }
            }
        }
        .navigationTitle(role == .coach ? "Финансы" : "Абонементы")
        .sheet(isPresented: $issue) { MembershipIssueSheet(onSave: load) }
        .sheet(isPresented: $receipt) { PaymentEditSheet(memberships: plans.items, onSave: load) }
        .task { await load() }
        .refreshable { await load() }
    }

    private func load() async {
        async let first: Void = loadPlans()
        async let second: Void = loadPayments()
        _ = await (first, second)
    }

    private func loadPlans() async { await plans.load { try await model.requireClient().memberships(role: role) } }
    private func loadPayments() async { await payments.load { try await model.requireClient().payments(role: role) } }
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
            Text(membershipStatus(membership.status))
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
        .padding(.vertical, 6)
        .frame(minHeight: 44, alignment: .leading)
    }

    private func membershipStatus(_ status: String) -> String {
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

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(Money.formatted(payment.amountMinor, currency: payment.currency))
                .font(.headline)
                .monospacedDigit()
            if let membership {
                Text(showAthlete ? membership.title : "\(membership.coachName) · \(membership.title)")
            }
            if showAthlete { Text(payment.athleteName) }
            Text(trainingDate(payment.paidAt)).foregroundStyle(.secondary)
            if let note = payment.note.optionalValue { Text(note).foregroundStyle(.secondary) }
        }
        .padding(.vertical, 6)
    }
}

private struct MembershipDetailScreen: View {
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

private struct PaymentEditSheet: View {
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
