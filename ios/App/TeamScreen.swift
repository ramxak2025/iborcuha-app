import BorcuhaCore
import SwiftUI

struct TeamScreen: View {
    @Environment(AppModel.self) private var model
    @State private var groups = RemoteList<TrainingGroup>()
    @State private var athletes = RemoteList<AthleteSummary>()
    @State private var create = false
    @State private var invite = false

    var body: some View {
        List {
            Section("Группы") {
                RemoteRows(source: groups, emptyTitle: "Пока нет групп",
                           emptyDescription: "Укажите вид спорта, зал и обычное расписание.", retry: loadGroups) { items in
                    ForEach(items, id: \.id) { group in
                        NavigationLink { GroupDetailScreen(group: group, didChange: load) } label: { GroupLabel(group: group) }
                    }
                }
                Button("Создать группу", systemImage: "plus") { create = true }.frame(minHeight: 44)
                NavigationLink("Календарь занятий", destination: ScheduleScreen(role: .coach)).frame(minHeight: 44)
            }
            Section("Спортсмены") {
                RemoteRows(source: athletes, emptyTitle: "Пока нет спортсменов",
                           emptyDescription: "Отправьте спортсмену приглашение в команду.", retry: loadAthletes) { items in
                    ForEach(items, id: \.id) { athlete in
                        NavigationLink {
                            AthleteDetailScreen(athlete: athlete, groups: groups.items, didChange: load)
                        } label: {
                            AthleteLabel(athlete: athlete)
                        }
                    }
                }
                Button("Пригласить в команду", systemImage: "person.badge.plus") { invite = true }.frame(minHeight: 44)
            }
        }
        .navigationTitle("Команда")
        .sheet(isPresented: $create) { GroupEditSheet { _ in await loadGroups() } }
        .sheet(isPresented: $invite, onDismiss: { Task { await loadAthletes() } }) { InvitationSheet() }
        .task { await load() }
        .refreshable { await load() }
    }

    private func load() async {
        async let groupWork: Void = loadGroups()
        async let athleteWork: Void = loadAthletes()
        _ = await (groupWork, athleteWork)
    }

    private func loadGroups() async { await groups.load { try await model.requireClient().groups(role: .coach) } }
    private func loadAthletes() async { await athletes.load { try await model.requireClient().athletes() } }
}

struct GroupLabel: View {
    let group: TrainingGroup

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(group.name).font(.headline)
            Text(group.sport).foregroundStyle(.secondary)
            Label("\(group.memberCount)", systemImage: "person.2")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .accessibilityLabel("Спортсменов: \(group.memberCount)")
        }
        .padding(.vertical, 6)
        .frame(minHeight: 44, alignment: .leading)
    }
}

private struct AthleteLabel: View {
    let athlete: AthleteSummary

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(athlete.name).font(.headline)
            Text(athlete.email).font(.subheadline).foregroundStyle(.secondary)
        }
        .padding(.vertical, 6)
        .frame(minHeight: 44, alignment: .leading)
    }
}

struct GroupDetailScreen: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(AppModel.self) private var model
    @State private var group: TrainingGroup
    @State private var members = RemoteList<AthleteSummary>()
    @State private var action = ActionState()
    @State private var invite = false
    @State private var edit = false
    @State private var add = false
    @State private var archive = false
    @State private var remove: AthleteSummary?
    let didChange: () async -> Void

    init(group: TrainingGroup, didChange: @escaping () async -> Void = {}) {
        _group = State(initialValue: group)
        self.didChange = didChange
    }

    var body: some View {
        List {
            Section("О группе") {
                LabeledContent("Вид спорта", value: group.sport)
                if !group.location.isEmpty { LabeledContent("Зал", value: group.location) }
                if !group.scheduleText.isEmpty { LabeledContent("Обычное расписание", value: group.scheduleText) }
            }
            Section("Участники") {
                RemoteRows(source: members, emptyTitle: "В группе пока никого нет",
                           emptyDescription: "Добавьте спортсмена команды или отправьте приглашение.", retry: load) { items in
                    ForEach(items, id: \.id) { athlete in
                        AthleteLabel(athlete: athlete)
                            .swipeActions {
                                Button("Убрать", role: .destructive) { remove = athlete }
                            }
                            .contextMenu {
                                Button("Убрать из группы", role: .destructive) { remove = athlete }
                            }
                            .accessibilityAction(named: "Убрать из группы") { remove = athlete }
                    }
                }
                Button("Добавить из команды", systemImage: "plus") { add = true }.frame(minHeight: 44)
                Button("Пригласить в группу", systemImage: "person.badge.plus") { invite = true }.frame(minHeight: 44)
            }
            Section {
                Button("Изменить группу") { edit = true }.frame(minHeight: 44)
                Button("Архивировать группу", role: .destructive) { archive = true }.frame(minHeight: 44)
                if let error = action.error { ProblemRow(message: error) }
            }
        }
        .navigationTitle(group.name)
        .navigationBarTitleDisplayMode(.inline)
        .disabled(action.busy)
        .sheet(isPresented: $invite, onDismiss: { Task { await load(); await didChange() } }) {
            InvitationSheet(groupId: group.id)
        }
        .sheet(isPresented: $add) {
            GroupMemberSheet(groupId: group.id, existing: Set(members.items.map(\.id))) {
                await load()
                await didChange()
            }
        }
        .sheet(isPresented: $edit) {
            GroupEditSheet(group: group) { result in
                group = result
                await didChange()
            }
        }
        .confirmationDialog("Архивировать группу?", isPresented: $archive, titleVisibility: .visible) {
            Button("Архивировать", role: .destructive) {
                Task {
                    await action.run {
                        try await model.requireClient().deleteGroup(id: group.id)
                        await didChange()
                        dismiss()
                    }
                }
            }
        } message: { Text("История занятий и учёт платежей сохранятся.") }
        .confirmationDialog("Убрать спортсмена из группы?", isPresented: Binding(
            get: { remove != nil }, set: { if !$0 { remove = nil } }
        ), titleVisibility: .visible, presenting: remove) { athlete in
            Button("Убрать \(athlete.name)", role: .destructive) {
                Task {
                    await action.run {
                        try await model.requireClient().removeGroupMember(groupId: group.id, athleteId: athlete.id)
                        await load()
                        await didChange()
                    }
                }
            }
        }
        .task { await load() }
        .refreshable { await load() }
    }

    private func load() async { await members.load { try await model.requireClient().athletes(groupId: group.id) } }
}

private struct GroupEditSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(AppModel.self) private var model
    @State private var name: String
    @State private var sport: String
    @State private var place: String
    @State private var usualTime: String
    @State private var action = ActionState()
    let group: TrainingGroup?
    let onSave: (TrainingGroup) async -> Void

    init(group: TrainingGroup? = nil, onSave: @escaping (TrainingGroup) async -> Void) {
        self.group = group
        self.onSave = onSave
        _name = State(initialValue: group?.name ?? "")
        _sport = State(initialValue: group?.sport ?? "")
        _place = State(initialValue: group?.location ?? "")
        _usualTime = State(initialValue: group?.scheduleText ?? "")
    }

    var body: some View {
        EditSheet(title: group == nil ? "Новая группа" : "Изменить группу", action: action) {
            Section {
                TextField("Название группы", text: $name).frame(minHeight: 44)
                TextField("Вид спорта", text: $sport).frame(minHeight: 44)
                TextField("Зал или адрес", text: $place).frame(minHeight: 44)
                TextField("Обычное расписание", text: $usualTime, axis: .vertical).frame(minHeight: 44)
            }
            if let error = action.error { ProblemRow(message: error) }
            MutationButton(title: "Сохранить группу", state: action, disabled: name.trimmed.isEmpty || sport.trimmed.isEmpty) {
                let client = try model.requireClient()
                let result: TrainingGroup
                if let group {
                    result = try await client.updateGroup(id: group.id, GroupUpdate(name: name.trimmed, sport: sport.trimmed, location: place.trimmed, scheduleText: usualTime.trimmed))
                } else {
                    result = try await client.createGroup(GroupCreate(name: name.trimmed, sport: sport.trimmed, location: place.trimmed, scheduleText: usualTime.trimmed))
                }
                await onSave(result)
                dismiss()
            }
        }
    }
}

private struct GroupMemberSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(AppModel.self) private var model
    @State private var athletes = RemoteList<AthleteSummary>()
    @State private var selected: String?
    @State private var action = ActionState()
    let groupId: String
    let existing: Set<String>
    let onSave: () async -> Void

    var body: some View {
        EditSheet(title: "Добавить спортсмена", action: action) {
            RemoteRows(source: athletes, emptyTitle: "Все спортсмены команды уже в группе",
                       emptyDescription: "Отправьте приглашение, чтобы подключить нового спортсмена.", retry: load) { items in
                Picker("Спортсмен", selection: $selected) {
                    Text("Выберите спортсмена").tag(String?.none)
                    ForEach(items, id: \.id) { Text($0.name).tag(Optional($0.id)) }
                }
                .frame(minHeight: 44)
                MutationButton(title: "Добавить", state: action, disabled: selected == nil) {
                    guard let selected else { return }
                    try await model.requireClient().addGroupMember(groupId: groupId, athleteId: selected)
                    await onSave()
                    dismiss()
                }
            }
            if let error = action.error { ProblemRow(message: error) }
        }
        .task { await load() }
    }

    private func load() async {
        await athletes.load { try await model.requireClient().athletes().filter { !existing.contains($0.id) } }
    }
}

private struct AthleteDetailScreen: View {
    @Environment(AppModel.self) private var model
    @State private var athlete: AthleteSummary
    @State private var memberships: Set<String>
    @State private var action = ActionState()
    @State private var removal: TrainingGroup?
    let groups: [TrainingGroup]
    let didChange: () async -> Void

    init(athlete: AthleteSummary, groups: [TrainingGroup], didChange: @escaping () async -> Void) {
        _athlete = State(initialValue: athlete)
        _memberships = State(initialValue: Set(athlete.groupIds))
        self.groups = groups
        self.didChange = didChange
    }

    var body: some View {
        List {
            Section {
                AthleteLabel(athlete: athlete)
                if let phone = athlete.phone?.optionalValue { LabeledContent("Телефон", value: phone) }
                if let sport = athlete.sport?.optionalValue { LabeledContent("Спорт", value: sport) }
                if let rank = athlete.rank?.optionalValue { LabeledContent("Пояс или ранг", value: rank) }
            }
            Section("Группы") {
                if groups.isEmpty { Text("Групп пока нет.").foregroundStyle(.secondary) }
                ForEach(groups, id: \.id) { group in
                    let joined = memberships.contains(group.id)
                    Button {
                        if joined {
                            removal = group
                        } else {
                            Task {
                                await action.run {
                                    try await model.requireClient().addGroupMember(groupId: group.id, athleteId: athlete.id)
                                    memberships.insert(group.id)
                                    await didChange()
                                }
                            }
                        }
                    } label: {
                        Label(group.name, systemImage: joined ? "checkmark.circle.fill" : "plus.circle")
                            .frame(minHeight: 44)
                    }
                    .accessibilityValue(joined ? "В группе" : "Вне группы")
                    .accessibilityHint(joined ? "Убрать из группы" : "Добавить в группу")
                }
                if let error = action.error { ProblemRow(message: error) }
            }
        }
        .navigationTitle(athlete.name)
        .navigationBarTitleDisplayMode(.inline)
        .disabled(action.busy)
        .confirmationDialog("Убрать спортсмена из группы?", isPresented: Binding(
            get: { removal != nil }, set: { if !$0 { removal = nil } }
        ), titleVisibility: .visible, presenting: removal) { group in
            Button("Убрать из группы «\(group.name)»", role: .destructive) {
                Task {
                    await action.run {
                        try await model.requireClient().removeGroupMember(groupId: group.id, athleteId: athlete.id)
                        memberships.remove(group.id)
                        await didChange()
                    }
                }
            }
        }
    }
}

private struct InvitationSheet: View {
    @Environment(AppModel.self) private var model
    @State private var invite: Invitation?
    @State private var action = ActionState()
    let groupId: String?

    init(groupId: String? = nil) { self.groupId = groupId }

    var body: some View {
        EditSheet(title: groupId == nil ? "Приглашение в команду" : "Приглашение в группу", action: action) {
            if let invite {
                Section {
                    Text(invite.code).font(TrainingStyle.display).monospacedDigit().textSelection(.enabled)
                    Text("Действует до \(trainingDate(invite.expiresAt)), \(trainingTime(invite.expiresAt))")
                        .foregroundStyle(.secondary)
                    ShareLink(item: "Приглашение iBorcuha от \(invite.coachName)\nКод: \(invite.code)") {
                        Label("Поделиться кодом", systemImage: "square.and.arrow.up")
                    }
                    .frame(minHeight: 44)
                }
            } else {
                Text("Передайте код спортсмену. Он сможет подключиться через раздел «Мои тренеры».")
                    .foregroundStyle(.secondary)
            }
            if let error = action.error { ProblemRow(message: error) }
            MutationButton(title: invite == nil ? "Создать код" : "Создать ещё один код", state: action) {
                invite = try await model.requireClient().createInvitation(groupId: groupId)
            }
        }
    }
}
