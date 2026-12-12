import BorcuhaCore
import SwiftUI

struct TeamScreen: View {
    @Environment(AppModel.self) private var model
    @State private var groups = RemoteList<TrainingGroup>()
    @State private var athletes = RemoteList<AthleteSummary>()
    @State private var create = false
    @State private var invite = false

    private enum SectionMode: String, CaseIterable, Identifiable {
        case groups = "Группы"
        case athletes = "Спортсмены"
        var id: Self { self }
    }

    @State private var section = SectionMode.groups
    @State private var query = ""
    @State private var editGroup: TrainingGroup?
    @State private var inviteGroup: TrainingGroup?

    var body: some View {
        SportPage {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    Picker("Показывать", selection: $section) {
                        ForEach(SectionMode.allCases) { mode in Text(mode.rawValue).tag(mode) }
                    }
                    .pickerStyle(.segmented)
                    NavigationLink { ScheduleScreen(role: .coach) } label: {
                        Image(systemName: "calendar")
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel("Календарь занятий")
                }
                if !query.isEmpty || !groups.items.isEmpty || !athletes.items.isEmpty {
                    HStack(spacing: 8) {
                        Image(systemName: "magnifyingglass").foregroundStyle(TrainingStyle.secondaryText)
                        TextField("Поиск по команде", text: $query)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .submitLabel(.search)
                            .frame(minHeight: 44)
                        if !query.isEmpty {
                            Button { query = "" } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .foregroundStyle(TrainingStyle.secondaryText)
                                    .frame(width: 44, height: 44)
                                    .contentShape(Rectangle())
                            }
                            .accessibilityLabel("Очистить поиск")
                        }
                    }
                    .padding(.leading, 12)
                    .padding(.trailing, 4)
                    .background(TrainingStyle.surface, in: RoundedRectangle(cornerRadius: 10))
                }
            }
            if section == .groups { groupRows } else { athleteRows }
        }
        .navigationTitle("Команда")
        .toolbar(.hidden, for: .navigationBar)
        .scrollDismissesKeyboard(.interactively)
        .sheet(isPresented: $create) { GroupEditSheet { _ in await loadGroups() } }
        .sheet(isPresented: $invite, onDismiss: { Task { await loadAthletes() } }) { InvitationSheet() }
        .sheet(item: $editGroup) { group in GroupEditSheet(group: group) { _ in await loadGroups() } }
        .sheet(item: $inviteGroup, onDismiss: { Task { await load() } }) { group in
            InvitationSheet(groupId: group.id)
        }
        .sensoryFeedback(.selection, trigger: section)
        .task { await load() }
        .refreshable { await load() }
    }

    private var groupRows: some View {
        let visible = groups.items.filter { matches($0.name, $0.sport, $0.location) }
        return VStack(alignment: .leading, spacing: 4) {
            sectionHeader(count: groups.loaded ? visible.count : nil, action: "Создать группу") { create = true }
            RemoteRows(source: groups, emptyTitle: "Пока нет групп",
                       emptyDescription: "Для создания группы нужны название и вид спорта.", retry: loadGroups) { _ in
                if visible.isEmpty {
                    EmptyRow(title: "Группы не найдены", description: "Попробуйте другое название или вид спорта.")
                } else {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(visible) { group in
                            NavigationLink { GroupDetailScreen(group: group, didChange: load) } label: {
                                SportRow { GroupLabel(group: group) }
                            }
                            .buttonStyle(.plain)
                            .contextMenu {
                                Button("Изменить группу", systemImage: "pencil") { editGroup = group }
                                Button("Пригласить в группу", systemImage: "person.badge.plus") { inviteGroup = group }
                            }
                            if group.id != visible.last?.id { Divider().overlay(TrainingStyle.divider) }
                        }
                    }
                }
            }
        }
    }

    private var athleteRows: some View {
        let visible = athletes.items.filter { matches($0.name, $0.email) }
        return VStack(alignment: .leading, spacing: 4) {
            sectionHeader(count: athletes.loaded ? visible.count : nil, action: "Пригласить в команду") { invite = true }
            RemoteRows(source: athletes, emptyTitle: "Пока нет спортсменов",
                       emptyDescription: "Отправьте спортсмену приглашение в команду.", retry: loadAthletes) { _ in
                if visible.isEmpty {
                    EmptyRow(title: "Спортсмены не найдены", description: "Попробуйте другое имя или адрес почты.")
                } else {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(visible) { athlete in
                            NavigationLink {
                                AthleteDetailScreen(athlete: athlete, groups: groups.items, didChange: load)
                            } label: {
                                SportRow { AthleteLabel(athlete: athlete) }
                            }
                            .buttonStyle(.plain)
                            if athlete.id != visible.last?.id { Divider().overlay(TrainingStyle.divider) }
                        }
                    }
                }
            }
        }
    }

    private func sectionHeader(count: Int?, action: String, perform: @escaping () -> Void) -> some View {
        HStack(spacing: 8) {
            if let count {
                Text(query.trimmed.isEmpty ? "Всего \(count)" : "Найдено \(count)")
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(TrainingStyle.secondaryText)
            }
            Spacer(minLength: 4)
            Button(action, systemImage: "plus", action: perform)
                .buttonStyle(TrainingTextButtonStyle())
        }
    }

    private func matches(_ values: String...) -> Bool {
        let term = query.trimmed
        return term.isEmpty || values.contains { $0.localizedStandardContains(term) }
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
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(group.name).font(.headline)
                let sport = group.name.localizedStandardContains(group.sport) ? "" : group.sport
                let detail = [sport, group.location].filter { !$0.isEmpty }.joined(separator: " · ")
                if !detail.isEmpty {
                    Text(detail).font(.subheadline).foregroundStyle(TrainingStyle.secondaryText)
                }
            }
            Spacer(minLength: 4)
            Label("\(group.memberCount)", systemImage: "person.2")
                .font(.subheadline.monospacedDigit())
                .foregroundStyle(TrainingStyle.secondaryText)
                .accessibilityLabel("Спортсменов: \(group.memberCount)")
        }
        .padding(.vertical, 10)
        .frame(minHeight: 58, alignment: .leading)
    }
}

private struct AthleteLabel: View {
    let athlete: AthleteSummary

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            InitialsAvatar(name: athlete.name)
            VStack(alignment: .leading, spacing: 3) {
                Text(athlete.name).font(.headline)
                Text(athlete.email).font(.subheadline).foregroundStyle(TrainingStyle.secondaryText)
            }
        }
        .padding(.vertical, 7)
        .frame(minHeight: 52, alignment: .leading)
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
    @State private var practice = false
    @State private var addMaterial = false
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
            Section {
                Button("Отработка сегодня", systemImage: "play.rectangle.on.rectangle") { practice = true }
                    .frame(minHeight: 44).accessibilityIdentifier("group.practice")
                Button("Добавить материал для группы", systemImage: "plus") { addMaterial = true }
                    .frame(minHeight: 44).accessibilityIdentifier("group.addMaterial")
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
        .scrollContentBackground(.hidden)
        .background(TrainingStyle.canvas)
        .navigationTitle(group.name)
        .navigationBarTitleDisplayMode(.inline)
        .disabled(action.busy)
        .sheet(isPresented: $practice) { GroupPracticeEditor(groupID: group.id, groupName: group.name) }
        .sheet(isPresented: $addMaterial) { MaterialEditSheet(initialGroupID: group.id) { _ in } }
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

struct GroupEditSheet: View {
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
                groupField("Название группы", text: $name, example: "Например, вечерняя группа")
                groupField("Вид спорта", text: $sport, example: "Например, грэпплинг")
            } header: {
                Text("Обязательно").foregroundStyle(TrainingStyle.secondaryText)
            }
            Section {
                groupField("Зал или адрес", text: $place, example: "Например, большой зал", optional: true)
                groupField("Обычное расписание", text: $usualTime, example: "Например, пн и ср в 19:00", optional: true, axis: .vertical)
            } header: {
                Text("Необязательно").foregroundStyle(TrainingStyle.secondaryText)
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

    private func groupField(
        _ title: String, text: Binding<String>, example: String,
        optional: Bool = false, axis: Axis = .horizontal
    ) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.primary)
                .accessibilityHidden(true)
            TextField(title, text: text, prompt: Text(example).foregroundStyle(TrainingStyle.secondaryText), axis: axis)
                .accessibilityLabel(optional ? "\(title), необязательно" : "\(title), обязательно")
                .frame(minHeight: 44)
                .contentShape(Rectangle())
        }
        .padding(.vertical, 3)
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
        .scrollContentBackground(.hidden)
        .background(TrainingStyle.canvas)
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

struct InvitationSheet: View {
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
                    ShareLink(item: "Приглашение в Matori от \(invite.coachName)\nКод: \(invite.code)") {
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
