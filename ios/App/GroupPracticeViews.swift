import BorcuhaCore
import SwiftUI

enum PracticeCalendar {
    static let timeZone = TimeZone(identifier: "Europe/Moscow") ?? .gmt
    static func day(_ date: Date) -> String { APIDate.dateOnly(date, timeZone: timeZone) }
    static func label(_ date: Date) -> String {
        var style = Date.FormatStyle.dateTime.day().month(.wide).year().locale(Locale(identifier: "ru_RU"))
        style.timeZone = timeZone
        return date.formatted(style)
    }
    static func nextDay(after date: Date) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        return calendar.dateInterval(of: .day, for: date)?.end ?? date.addingTimeInterval(86_400)
    }
}

/// The same group and civil day can be prepared from the group card or its scheduled class.
struct GroupPracticeEditor: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var date: Date
    @State private var pendingDate: Date?
    @State private var confirmDiscard = false
    @State private var choices: [TrainingMaterial] = []
    @State private var selected: [String] = []
    @State private var saved: [String] = []
    @State private var loadedDay: String?
    @State private var generation = UUID()
    @State private var readError: String?
    @State private var action = ActionState()
    @State private var query = ""
    @State private var adding = false
    let groupID: String
    let groupName: String
    let fixedDate: Bool
    let didSave: () async -> Void

    init(groupID: String, groupName: String, date: Date = .now, fixedDate: Bool = false,
         didSave: @escaping () async -> Void = {}) {
        self.groupID = groupID
        self.groupName = groupName
        self.fixedDate = fixedDate
        self.didSave = didSave
        _date = State(initialValue: date)
    }

    private var day: String { PracticeCalendar.day(date) }
    private var dirty: Bool { selected != saved }
    private var matches: [TrainingMaterial] {
        let term = query.trimmed
        return choices.filter { term.isEmpty || $0.title.localizedStandardContains(term) || $0.category.localizedStandardContains(term) }
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Label(groupName, systemImage: "person.2").font(.headline).frame(minHeight: 44)
                    if fixedDate { LabeledContent("Дата", value: PracticeCalendar.label(date)) }
                    else {
                        DatePicker("Дата отработки", selection: Binding(get: { date }, set: { newDate in selectDate(newDate) }), displayedComponents: .date)
                            .environment(\.timeZone, PracticeCalendar.timeZone).environment(\.locale, Locale(identifier: "ru_RU"))
                            .frame(minHeight: 44)
                    }
                }
                if let error = readError { ProblemRow(message: error) { Task { await load(keepingSelection: dirty) } } }
                else if loadedDay != day { ProgressView("Загрузка видео группы…") }
                else {
                    selectionRows
                    Button("Добавить материал для группы", systemImage: "plus") { adding = true }
                        .frame(minHeight: 44).accessibilityIdentifier("practice.addMaterial")
                }
                if let error = action.error { ProblemRow(message: error) { Task { await load(keepingSelection: true) } } }
            }
            .scrollContentBackground(.hidden).background(TrainingStyle.canvas)
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle("Отработка").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Отмена") { if dirty { pendingDate = nil; confirmDiscard = true } else { dismiss() } }
                        .disabled(action.busy)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button { Task { await action.run(save) } } label: {
                        if action.busy { ProgressView().accessibilityLabel("Сохранение") } else { Text("Сохранить") }
                    }
                    .disabled(action.busy || loadedDay != day || readError != nil || !dirty)
                    .accessibilityIdentifier("practice.save")
                }
            }
            .disabled(action.busy)
        }
        .interactiveDismissDisabled(action.busy || dirty)
        .task(id: day) { if loadedDay != day { await load() } }
        .sheet(isPresented: $adding) {
            MaterialEditSheet(initialGroupID: groupID) { item in
                guard isEligible(item) else { return }
                choices.removeAll { $0.id == item.id }
                choices.insert(item, at: 0)
                if selected.count < 100 { selected.append(item.id) }
                query = ""
            }
        }
        .confirmationDialog("Сбросить изменения отработки?", isPresented: $confirmDiscard, titleVisibility: .visible) {
            Button("Сбросить изменения", role: .destructive) {
                if let pendingDate { switchDate(to: pendingDate); self.pendingDate = nil } else { dismiss() }
            }
            Button("Продолжить выбор", role: .cancel) { pendingDate = nil }
        } message: { Text("Изменения списка видео ещё не сохранены.") }
    }

    @ViewBuilder private var selectionRows: some View {
        if choices.isEmpty {
            Section { EmptyRow(title: "У группы пока нет видео", description: "Добавьте материал для этой группы или откройте ей доступ к видео в библиотеке.") }
        } else {
            Section {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass").foregroundStyle(TrainingStyle.secondaryText).accessibilityHidden(true)
                    TextField("Найти видео", text: $query).submitLabel(.search).textInputAutocapitalization(.never)
                    if !query.isEmpty {
                        Button { query = "" } label: { Image(systemName: "xmark.circle.fill").frame(minWidth: 44, minHeight: 44) }.accessibilityLabel("Очистить поиск")
                    }
                }
                .frame(minHeight: 44)
                if matches.isEmpty { Text("По этому запросу видео не найдены.").foregroundStyle(TrainingStyle.secondaryText) }
                ForEach(matches) { item in
                    let chosen = selected.contains(item.id)
                    Button { toggle(item.id) } label: {
                        HStack(spacing: 12) {
                            Image(systemName: chosen ? "checkmark.circle.fill" : "circle")
                                .font(.title3).foregroundStyle(chosen ? TrainingStyle.action : TrainingStyle.secondaryText).accessibilityHidden(true)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(item.title).font(.body.weight(.medium)).foregroundStyle(.primary)
                                let byline = [item.category.optionalValue, supportedMaterialURL(item.url).map(platformName)].compactMap { $0 }.joined(separator: " · ")
                                if !byline.isEmpty { Text(byline).font(.subheadline).foregroundStyle(TrainingStyle.secondaryText) }
                            }
                            Spacer(minLength: 0)
                        }
                        .multilineTextAlignment(.leading).padding(.vertical, 4).frame(minHeight: 44).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).accessibilityAddTraits(chosen ? .isSelected : [])
                    .accessibilityIdentifier("practice.select.\(item.id)")
                }
            } header: { Text("Видео из материалов · выбрано \(selected.count)") } footer: {
                if !saved.isEmpty && selected.isEmpty { Text("После сохранения отработка на эту дату будет снята.") }
            }
        }
    }

    private func selectDate(_ newDate: Date) {
        guard PracticeCalendar.day(newDate) != day else { return }
        if dirty { pendingDate = newDate; confirmDiscard = true } else { switchDate(to: newDate) }
    }

    private func switchDate(to newDate: Date) {
        saved = []
        selected = []
        choices = []
        query = ""
        loadedDay = nil
        date = newDate
    }

    private func toggle(_ id: String) {
        if selected.contains(id) { selected.removeAll { $0 == id } }
        else if selected.count < 100 { selected.append(id) }
        else { action.error = "Для одной отработки можно выбрать до 100 видео." }
    }

    private func isEligible(_ item: TrainingMaterial) -> Bool {
        item.coachId == model.account?.id && (item.groupIds.isEmpty || item.groupIds.contains(groupID))
    }

    private func load(keepingSelection: Bool = false) async {
        guard model.role == .coach, let owner = model.account?.id else { return }
        let expected = day
        let token = UUID()
        let draft = keepingSelection && dirty ? selected : nil
        generation = token
        loadedDay = nil
        readError = nil
        action.error = nil
        do {
            let client = try model.requireClient()
            async let videoWork = client.materials(role: .coach)
            async let existing = client.practice(role: .coach, date: expected, groupId: groupID)
            let (videos, practice) = try await (videoWork, existing)
            guard !Task.isCancelled, generation == token, expected == day, model.role == .coach, model.account?.id == owner else { return }
            choices = videos.filter(isEligible)
            let ids = Set(choices.map(\.id))
            saved = (practice.first { $0.groupId == groupID && $0.date == expected }?.materials ?? []).map(\.id).filter(ids.contains)
            selected = draft?.filter(ids.contains) ?? saved
            loadedDay = expected
        } catch {
            guard !Task.isCancelled, generation == token, expected == day, model.role == .coach, model.account?.id == owner else { return }
            readError = readableError(error)
        }
    }

    private func save() async throws {
        guard model.role == .coach, let owner = model.account?.id, loadedDay == day, dirty else { return }
        let result = try await model.requireClient().setPractice(groupId: groupID, date: day, materialIds: selected)
        guard !Task.isCancelled, model.account?.id == owner, model.role == .coach, result.groupId == groupID, result.date == day else { return }
        saved = result.materials.map(\.id)
        selected = saved
        await didSave()
        dismiss()
    }
}

struct PracticeFeedSection: View {
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var scenePhase
    @State private var items: [GroupPractice] = []
    @State private var error: String?
    @State private var previouslyVisible = false
    @State private var verifiedDay: String?
    @State private var revision = 0
    var date: String? = nil
    var groupID: String? = nil
    var refresh = 0
    var expanded = false
    private var title: String { date == nil ? "Отработка сегодня" : "Отработка" }
    private var request: Request { Request(date: date, group: groupID, owner: model.account?.id, role: model.role, phase: scenePhase, refresh: refresh, retry: revision) }

    private struct Request: Equatable {
        let date: String?
        let group: String?
        let owner: String?
        let role: Role
        let phase: ScenePhase
        let refresh: Int
        let retry: Int
    }

    var body: some View {
        Group {
            if let error, previouslyVisible || expanded || groupID != nil {
                ProblemRow(message: error) { revision += 1 }
            } else if verifiedDay == (date ?? PracticeCalendar.day(.now)), model.role == .athlete, scenePhase == .active {
                if !items.isEmpty { rows }
                else if expanded { EmptyRow(title: "Отработка снята", description: "У ваших групп на эту дату нет назначенных видео.") }
            } else if expanded { ProgressView("Загрузка отработки…") }
        }
        .task(id: request) {
            let expected = request
            items = []
            verifiedDay = nil
            error = nil
            guard expected.phase == .active, expected.role == .athlete, expected.owner != nil else { return }
            repeat {
                let day = date ?? PracticeCalendar.day(.now)
                do {
                    let result = try await model.requireClient().practice(role: .athlete, date: day, groupId: groupID)
                    guard !Task.isCancelled, request == expected else { return }
                    items = result.filter { !$0.materials.isEmpty && $0.date == day && (groupID == nil || $0.groupId == groupID) }
                    verifiedDay = day
                    previouslyVisible = !items.isEmpty
                    error = nil
                } catch {
                    guard !Task.isCancelled, request == expected else { return }
                    items = []; verifiedDay = nil; self.error = readableError(error)
                }
                guard date == nil else { return }
                do { try await Task.sleep(for: .seconds(max(1, PracticeCalendar.nextDay(after: .now).timeIntervalSinceNow))) }
                catch { return }
                items = []; verifiedDay = nil
            } while !Task.isCancelled
        }
    }

    private var rows: some View {
        let perGroup = expanded ? Int.max : max(1, 3 / items.count)
        let visible = expanded ? items : Array(items.prefix(3))
        let showAll = !expanded && (visible.count != items.count || visible.contains { $0.materials.count > perGroup })
        return VStack(alignment: .leading, spacing: 12) {
            if !expanded {
                HStack {
                    SportSectionHeader(title)
                    Spacer(minLength: 6)
                    if showAll {
                        NavigationLink {
                            SportPage { PracticeFeedSection(date: date, groupID: groupID, expanded: true) }
                                .navigationTitle(title).navigationBarTitleDisplayMode(.inline).toolbar(.visible, for: .navigationBar)
                        } label: { Text("Все").font(.subheadline.weight(.semibold)).frame(minWidth: 44, minHeight: 44) }
                        .accessibilityLabel("Все видео отработки")
                    }
                }
            }
            ForEach(visible) { group in
                VStack(alignment: .leading, spacing: 3) {
                    if groupID == nil {
                        Text([group.groupName, group.coachName].filter { !$0.isEmpty }.joined(separator: " · "))
                            .font(.subheadline.weight(.semibold)).foregroundStyle(TrainingStyle.secondaryText).accessibilityAddTraits(.isHeader)
                    }
                    ForEach(group.materials.prefix(perGroup)) { item in
                        NavigationLink { MaterialPlayerScreen(materialID: item.id, role: .athlete) } label: {
                            HStack(spacing: 12) {
                                Image(systemName: "play.circle.fill").font(.title2).foregroundStyle(TrainingStyle.action).accessibilityHidden(true)
                                Text(item.title).font(.body.weight(.medium)).foregroundStyle(.primary).multilineTextAlignment(.leading)
                                Spacer(minLength: 4)
                                Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(TrainingStyle.secondaryText).accessibilityHidden(true)
                            }
                            .padding(.vertical, 4).frame(minHeight: 44).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain).accessibilityLabel("Смотреть \(item.title)").accessibilityIdentifier("practice.play.\(item.id)")
                    }
                }
            }
        }
        .accessibilityElement(children: .contain).accessibilityIdentifier(groupID == nil ? "practice.home" : "session.practice.videos")
    }
}
