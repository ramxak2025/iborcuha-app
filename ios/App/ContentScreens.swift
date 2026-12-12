import BorcuhaCore
import SwiftUI

struct MaterialByline: View {
    let item: TrainingMaterial
    let catalog: MaterialCatalog

    var body: some View {
        let path = catalog.path(for: item).map(\.title).joined(separator: " › ")
        Text([item.coachName, path.isEmpty ? item.category : path].filter { !$0.isEmpty }.joined(separator: " · "))
            .font(.subheadline)
            .foregroundStyle(TrainingStyle.secondaryText)
    }
}

struct MaterialVideoCover: View {
    let url: URL?
    var compact = false

    var body: some View {
        TrainingStyle.posterSurface
            .aspectRatio(16.0 / 9.0, contentMode: .fit)
            .overlay {
                if let url, let thumbnail = youtubeThumbnail(for: url) {
                    AsyncImage(url: thumbnail) { phase in
                        if let image = phase.image { image.resizable().scaledToFill() }
                        else { providerLabel }
                    }
                } else { providerLabel }
            }
            .overlay(alignment: .bottomTrailing) {
                Image(systemName: "play.fill")
                    .font(compact ? .system(size: 10, weight: .semibold) : .body.weight(.medium))
                    .foregroundStyle(.white)
                    .frame(width: compact ? 24 : 38, height: compact ? 24 : 38)
                    .background(TrainingStyle.graphite.opacity(0.9), in: Circle())
                    .padding(compact ? 5 : 12)
            }
            .clipShape(RoundedRectangle(cornerRadius: compact ? 9 : 14))
            .accessibilityHidden(true)
    }

    private var providerLabel: some View {
        Text(url.map(platformName) ?? "Видео")
            .font(compact ? .caption2.weight(.semibold) : TrainingStyle.display(.title2))
            .foregroundStyle(TrainingStyle.posterInk)
            .padding(compact ? 7 : 16)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

struct MaterialDetailScreen: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @State private var material: TrainingMaterial?
    @State private var groups = RemoteList<TrainingGroup>()
    @State private var issue: String?
    @State private var generation = UUID()
    @State private var edit = false
    @State private var delete = false
    @State private var action = ActionState()
    let materialID: String
    let role: Role
    let catalog: MaterialCatalog
    let didChange: () async -> Void

    var body: some View {
        SportPage {
            if let issue { ProblemRow(message: issue) { Task { await load() } } }
            else if let material, model.role == role {
                VStack(alignment: .leading, spacing: 12) {
                    NavigationLink { MaterialPlayerScreen(materialID: material.id, role: role) } label: {
                        MaterialVideoCover(url: supportedMaterialURL(material.url))
                    }
                    .buttonStyle(.plain).accessibilityLabel("Смотреть видео \(material.title)")
                    Text(material.title).font(TrainingStyle.display(.largeTitle)).accessibilityAddTraits(.isHeader)
                    MaterialByline(item: material, catalog: catalog)
                }
                NavigationLink { MaterialPlayerScreen(materialID: material.id, role: role) } label: {
                    Label("Смотреть видео", systemImage: "play.fill")
                }
                .buttonStyle(SportPrimaryButtonStyle()).accessibilityIdentifier("material.detail.play")
                if role == .coach {
                    Label(audience(of: material), systemImage: "person.2")
                        .font(.subheadline).foregroundStyle(TrainingStyle.secondaryText)
                }
            } else { ProgressView("Загрузка материала…") }
            if let error = action.error { ProblemRow(message: error) }
        }
        .navigationTitle("Материал").navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .toolbar {
            if role == .coach, material != nil {
                ToolbarItem(placement: .primaryAction) {
                    Menu {
                        Button("Изменить материал", systemImage: "pencil") { edit = true }
                        Button("Удалить материал", systemImage: "trash", role: .destructive) { delete = true }
                    } label: { Image(systemName: "ellipsis.circle").frame(minWidth: 44, minHeight: 44) }
                    .accessibilityLabel("Действия с материалом")
                }
            }
        }
        .disabled(action.busy)
        .sheet(isPresented: $edit) {
            if let material { MaterialEditSheet(material: material) { updated in
                self.material = updated
                await didChange()
            } }
        }
        .confirmationDialog("Удалить материал?", isPresented: $delete, titleVisibility: .visible) {
            Button("Удалить", role: .destructive) {
                Task { await action.run {
                    try await model.requireClient().deleteMaterial(id: materialID)
                    await didChange()
                    dismiss()
                } }
            }
        }
        .task(id: scenePhase) {
            if scenePhase == .active {
                async let reading: Void = load()
                if role == .coach { await groups.load { try await model.requireClient().groups(role: .coach) } }
                await reading
            } else { invalidate() }
        }
    }

    private func audience(of item: TrainingMaterial) -> String {
        guard !item.groupIds.isEmpty else { return "Вся команда" }
        let names = groups.items.filter { item.groupIds.contains($0.id) }.map(\.name).sorted()
        return names.count == item.groupIds.count ? names.joined(separator: " · ") : "Групп с доступом: \(item.groupIds.count)"
    }

    private func invalidate() {
        generation = UUID()
        material = nil
        issue = nil
    }

    private func load() async {
        invalidate()
        let current = generation
        guard let owner = model.account?.id, role == model.role else { return }
        do {
            let response = try await model.requireClient().material(id: materialID, role: role)
            guard !Task.isCancelled, current == generation, owner == model.account?.id,
                  role == model.role, scenePhase == .active, response.id == materialID else { return }
            material = response
        } catch {
            guard !Task.isCancelled, current == generation, owner == model.account?.id, role == model.role else { return }
            issue = materialReadError(error)
        }
    }
}

private func youtubeThumbnail(for url: URL) -> URL? {
    guard platformName(url) == "YouTube" else { return nil }
    let id = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "v" })?.value
    guard let id, id.range(of: #"^[A-Za-z0-9_-]{11}$"#, options: .regularExpression) != nil else { return nil }
    return URL(string: "https://i.ytimg.com/vi/\(id)/hqdefault.jpg")
}

struct MaterialEditSheet: View {
    private enum Audience { case groups, everyone }
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var title: String
    @State private var url: String
    @State private var category: MaterialCategoryChoice
    @State private var audience: Audience?
    @State private var selection: Set<String>
    @State private var groups = RemoteList<TrainingGroup>()
    @State private var categories = RemoteList<MaterialCategory>()
    @State private var action = ActionState()
    @State private var choosingCategory = false
    let material: TrainingMaterial?
    let onSave: (TrainingMaterial) async -> Void

    init(material: TrainingMaterial? = nil, initialCategory: MaterialCategoryChoice = .none,
         initialGroupID: String? = nil, onSave: @escaping (TrainingMaterial) async -> Void) {
        self.material = material
        self.onSave = onSave
        _title = State(initialValue: material?.title ?? "")
        _url = State(initialValue: material?.url ?? "")
        _category = State(initialValue: material.map(MaterialCategoryChoice.init(material:)) ?? initialCategory)
        _selection = State(initialValue: Set(material?.groupIds ?? initialGroupID.map { [$0] } ?? []))
        _audience = State(initialValue: material.map { $0.groupIds.isEmpty ? .everyone : .groups } ?? (initialGroupID == nil ? nil : .groups))
    }

    var body: some View {
        EditSheet(title: material == nil ? "Новый материал" : "Изменить материал", action: action) {
            Section("Видео") {
                TextField("Название материала", text: $title).frame(minHeight: 44)
                    .accessibilityIdentifier("material.title")
                TextField("Ссылка YouTube или VK Видео", text: $url)
                    .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                    .frame(minHeight: 44).accessibilityIdentifier("material.url")
                if !url.trimmed.isEmpty && MaterialVideoLink(url.trimmed) == nil {
                    Text("Вставьте ссылку на конкретное видео YouTube или VK Видео.").font(.subheadline).foregroundStyle(TrainingStyle.secondaryText)
                }
            }
            Section("Категория") {
                Button { choosingCategory = true } label: {
                    HStack { Text(category.title(in: categories.items, fallback: material?.category)); Spacer(); Image(systemName: "chevron.up.chevron.down").font(.footnote) }
                        .multilineTextAlignment(.leading).frame(minHeight: 44)
                }
                .accessibilityLabel("Категория материала").accessibilityValue(category.title(in: categories.items, fallback: material?.category))
            }
            Section("Кто увидит видео") {
                audienceButton("Выбранные группы", mode: .groups)
                audienceButton("Вся команда", mode: .everyone)
            }
            if audience == .groups { groupRows }
            if let error = action.error { ProblemRow(message: error) }
            MutationButton(title: "Сохранить материал", state: action,
                           disabled: title.trimmed.isEmpty || title.trimmed.utf16.count > 160 || MaterialVideoLink(url.trimmed) == nil || !validAudience,
                           operation: save)
                .accessibilityIdentifier("material.save")
        }
        .sheet(isPresented: $choosingCategory) {
            MaterialCategoryPickerView(source: categories, selected: category, reload: loadCategories) { category = $0 }
        }
        .task {
            async let categoryWork: Void = loadCategories()
            await loadGroups()
            await categoryWork
        }
    }

    private func audienceButton(_ name: String, mode: Audience) -> some View {
        Button { audience = mode } label: {
            HStack(spacing: 12) {
                Image(systemName: audience == mode ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(audience == mode ? TrainingStyle.action : TrainingStyle.secondaryText).accessibilityHidden(true)
                Text(name).foregroundStyle(.primary)
                Spacer()
            }
            .frame(minHeight: 44).contentShape(Rectangle())
        }
        .accessibilityAddTraits(audience == mode ? .isSelected : [])
        .accessibilityIdentifier(mode == .groups ? "material.audience.groups" : "material.audience.team")
    }

    private var groupRows: some View {
        Section {
            RemoteRows(source: groups, emptyTitle: "Пока нет групп", emptyDescription: "Создайте группу в разделе «Команда», чтобы открыть ей видео.", retry: loadGroups) { items in
                ForEach(items) { group in
                    Button {
                        if selection.contains(group.id) { selection.remove(group.id) } else { selection.insert(group.id) }
                    } label: {
                        HStack {
                            Text(group.name).foregroundStyle(.primary)
                            Spacer()
                            Image(systemName: selection.contains(group.id) ? "checkmark.square.fill" : "square")
                                .foregroundStyle(selection.contains(group.id) ? TrainingStyle.action : TrainingStyle.secondaryText).accessibilityHidden(true)
                        }
                        .frame(minHeight: 44).contentShape(Rectangle())
                    }
                    .accessibilityAddTraits(selection.contains(group.id) ? .isSelected : [])
                    .accessibilityIdentifier("material.group.\(group.id)")
                }
            }
        } header: { Text("Группы с доступом") } footer: {
            if let material, groups.loaded, groups.error == nil, !Set(material.groupIds).isSubset(of: availableGroupIDs) {
                Text("Часть прежних групп в архиве. При изменении аудитории доступ получат выбранные действующие группы.")
            } else if selection.isEmpty { Text("Выберите хотя бы одну группу.") }
        }
    }

    private var availableGroupIDs: Set<String> { Set(groups.items.map(\.id)) }
    private var audienceChanged: Bool {
        guard let material else { return true }
        return (audience == .everyone) != material.groupIds.isEmpty || (audience == .groups && selection != Set(material.groupIds))
    }
    private var validAudience: Bool {
        guard let audience else { return false }
        return audience == .everyone || !audienceChanged || (groups.loaded && groups.error == nil && !selection.isDisjoint(with: availableGroupIDs))
    }

    private func save() async throws {
        guard validAudience, let audience, MaterialVideoLink(url.trimmed) != nil else { return }
        let client = try model.requireClient()
        let targets = audience == .everyone ? [] : selection.intersection(availableGroupIDs).sorted()
        guard audience == .everyone || !audienceChanged || !targets.isEmpty else { return }
        let categoryID: String?
        let legacy: String?
        switch category {
        case .category(let id): categoryID = id; legacy = nil
        case .legacy(let label): categoryID = nil; legacy = label
        case .none: categoryID = nil; legacy = nil
        }
        let result: TrainingMaterial
        if let material {
            let changed = category != MaterialCategoryChoice(material: material)
            result = try await client.updateMaterial(id: material.id, .init(
                title: title.trimmed, url: url.trimmed, category: changed ? legacy : nil,
                categoryId: changed ? categoryID : nil, clearCategory: changed && category == .none,
                groupIds: audienceChanged ? targets : nil))
        } else {
            result = try await client.createMaterial(.init(title: title.trimmed, url: url.trimmed, category: legacy ?? "Без категории", categoryId: categoryID, groupIds: targets))
        }
        await onSave(result)
        dismiss()
    }

    private func loadGroups() async { await groups.load { try await model.requireClient().groups(role: .coach) } }
    private func loadCategories() async { await categories.load { try await model.requireClient().materialCategories(role: .coach) } }
}

struct AnnouncementsScreen: View {
    @Environment(AppModel.self) private var model
    @State private var announcements = RemoteList<Announcement>()
    @State private var groups = RemoteList<TrainingGroup>()
    @State private var add = false
    let role: Role

    var body: some View {
        SportPage {
            RemoteRows(source: announcements, emptyTitle: "Пока нет объявлений",
                       emptyDescription: role == .coach ? "Опубликуйте сообщение для одной или нескольких групп." : "Здесь появятся сообщения ваших тренеров.",
                       retry: load) { items in
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(items) { item in
                        NavigationLink {
                            AnnouncementDetail(item: item, role: role, didChange: load)
                        } label: {
                            feedItem(item)
                        }
                        .buttonStyle(.plain)
                        if item.id != items.last?.id { Divider() }
                    }
                }
            }
        }
        .navigationTitle("Объявления")
        .toolbar {
            if role == .coach {
                ToolbarItem(placement: .primaryAction) {
                    Button("Написать объявление", systemImage: "square.and.pencil") { add = true }
                        .labelStyle(.iconOnly)
                        .frame(minWidth: 44, minHeight: 44)
                }
            }
        }
        .sheet(isPresented: $add) { AnnouncementEditSheet(onSave: load) }
        .task { await loadFeed() }
        .refreshable { await loadFeed() }
    }

    private func feedItem(_ item: Announcement) -> some View {
        let unread = role == .athlete && item.readAt == nil
        return VStack(alignment: .leading, spacing: 10) {
            AnnouncementByline(item: item)
            Text(item.title)
                .font(TrainingStyle.display(.title2))
                .foregroundStyle(.primary)
            Text(item.body)
                .lineLimit(3)
                .font(.body)
                .foregroundStyle(TrainingStyle.secondaryText)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) {
                    AnnouncementAudience(item: item, groups: groups.items)
                    if unread { newLabel }
                }
                VStack(alignment: .leading, spacing: 5) {
                    AnnouncementAudience(item: item, groups: groups.items)
                    if unread { newLabel }
                }
            }
            .font(.caption.weight(.semibold))
        }
        .multilineTextAlignment(.leading)
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .padding(.vertical, 16)
        .contentShape(Rectangle())
        .accessibilityValue(role == .athlete && !unread ? "Прочитано" : "")
    }

    private var newLabel: some View {
        Label("Новое", systemImage: "circle.fill")
            .foregroundStyle(TrainingStyle.action)
    }

    private func load() async {
        await announcements.load { try await model.requireClient().announcements(role: role) }
    }

    private func loadFeed() async {
        async let messages: Void = load()
        await groups.load { try await model.requireClient().groups(role: role) }
        await messages
    }
}

private struct AnnouncementByline: View {
    let item: Announcement

    var body: some View {
        HStack(spacing: 10) {
            InitialsAvatar(name: item.coachName)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.coachName).font(.subheadline.weight(.semibold)).foregroundStyle(.primary)
                Text(trainingDate(item.createdAt)).font(.caption).foregroundStyle(TrainingStyle.secondaryText)
            }
        }
    }
}

private struct AnnouncementAudience: View {
    let item: Announcement
    let groups: [TrainingGroup]

    private var audience: String {
        if item.groupIds.isEmpty { return "Вся команда" }
        let names = groups.filter { item.groupIds.contains($0.id) }.map(\.name).sorted()
        return names.count == item.groupIds.count ? names.joined(separator: " · ") : "Групп: \(item.groupIds.count)"
    }

    var body: some View {
        Label(audience, systemImage: "person.2")
            .foregroundStyle(TrainingStyle.secondaryText)
    }
}

struct AnnouncementLabel: View {
    let item: Announcement
    let role: Role

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(item.title).font(.headline)
            Text(item.body).lineLimit(2).foregroundStyle(TrainingStyle.secondaryText)
            Text("\(item.coachName) · \(trainingDate(item.createdAt))")
                .font(.subheadline)
                .foregroundStyle(TrainingStyle.secondaryText)
            if role == .athlete && item.readAt == nil {
                Label("Новое", systemImage: "circle.fill")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(TrainingStyle.action)
            }
        }
        .padding(.vertical, 6)
        .frame(minHeight: 44, alignment: .leading)
    }
}

struct AnnouncementDetail: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var groups = RemoteList<TrainingGroup>()
    @State private var delete = false
    @State private var markedRead = false
    @State private var action = ActionState()
    let item: Announcement
    let role: Role
    let didChange: () async -> Void

    var body: some View {
        SportPage {
            VStack(alignment: .leading, spacing: 15) {
                AnnouncementByline(item: item)
                Text(item.title)
                    .font(TrainingStyle.display(.largeTitle))
                    .accessibilityAddTraits(.isHeader)
                AnnouncementAudience(item: item, groups: groups.items)
                    .font(.subheadline)
                if role == .athlete && (markedRead || item.readAt != nil) {
                    Label("Прочитано", systemImage: "checkmark")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(TrainingStyle.secondaryText)
                }
            }
            Divider()
            Text(item.body)
                .font(.body)
                .lineSpacing(5)
                .textSelection(.enabled)
            if let error = action.error {
                if role == .athlete {
                    ProblemRow(message: error) { Task { await markRead() } }
                } else {
                    ProblemRow(message: error)
                }
            }
        }
        .navigationTitle("Объявление")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if role == .coach {
                ToolbarItem(placement: .primaryAction) {
                    Button("Удалить объявление", systemImage: "trash", role: .destructive) { delete = true }
                        .labelStyle(.iconOnly)
                        .frame(minWidth: 44, minHeight: 44)
                        .disabled(action.busy)
                }
            }
        }
        .task { await markRead() }
        .task { await groups.load { try await model.requireClient().groups(role: role) } }
        .confirmationDialog("Удалить объявление?", isPresented: $delete, titleVisibility: .visible) {
            Button("Удалить", role: .destructive) {
                Task {
                    await action.run {
                        try await model.requireClient().deleteAnnouncement(id: item.id)
                        await didChange()
                        dismiss()
                    }
                }
            }
        }
    }

    private func markRead() async {
        guard role == .athlete, item.readAt == nil, !markedRead else { return }
        await action.run {
            try await model.requireClient().readAnnouncement(id: item.id)
            markedRead = true
            await didChange()
        }
    }
}

private struct AnnouncementEditSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var groups = RemoteList<TrainingGroup>()
    @State private var action = ActionState()
    @State private var title = ""
    @State private var message = ""
    @State private var everyone = false
    @State private var selection: Set<String> = []
    let onSave: () async -> Void

    var body: some View {
        EditSheet(title: "Новое объявление", action: action) {
            Section {
                TextField("Заголовок", text: $title).frame(minHeight: 44)
                TextField("Сообщение", text: $message, axis: .vertical)
                    .lineLimit(3...10)
                    .frame(minHeight: 44)
            }
            GroupAccessRows(groups: groups, everyone: $everyone, selection: $selection, load: load)
            if let error = action.error { ProblemRow(message: error) }
            MutationButton(title: "Опубликовать", state: action,
                           disabled: title.trimmed.isEmpty || message.trimmed.isEmpty || message.trimmed.count > 4_000 || (!everyone && selection.isEmpty)) {
                _ = try await model.requireClient().createAnnouncement(
                    AnnouncementCreate(title: title.trimmed, body: message.trimmed, groupIds: everyone ? [] : selection.sorted())
                )
                await onSave()
                dismiss()
            }
        }
        .task { await load() }
    }

    private func load() async { await groups.load { try await model.requireClient().groups(role: .coach) } }
}

private struct GroupAccessRows: View {
    let groups: RemoteList<TrainingGroup>
    @Binding var everyone: Bool
    @Binding var selection: Set<String>
    let load: () async -> Void

    var body: some View {
        Section("Получатели") {
            Toggle("Вся команда", isOn: $everyone).frame(minHeight: 44)
            if !everyone {
                RemoteRows(source: groups, emptyTitle: "Групп пока нет",
                           emptyDescription: "Группы можно создать в разделе «Команда».", retry: load) { items in
                    ForEach(items, id: \.id) { group in
                        Toggle(group.name, isOn: Binding(
                            get: { selection.contains(group.id) },
                            set: { enabled in
                                if enabled { selection.insert(group.id) } else { selection.remove(group.id) }
                            }
                        ))
                        .frame(minHeight: 44)
                    }
                }
                if !groups.items.isEmpty && selection.isEmpty {
                    Text("Выберите хотя бы одну группу.").foregroundStyle(.secondary)
                }
            }
        }
    }
}

func supportedMaterialURL(_ value: String) -> URL? {
    MaterialVideoLink(value.trimmed)?.canonicalURL
}

func platformName(_ url: URL) -> String {
    url.host?.lowercased().contains("youtu") == true ? "YouTube" : "VK Видео"
}
