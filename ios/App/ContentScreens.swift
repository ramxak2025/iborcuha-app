import BorcuhaCore
import SafariServices
import SwiftUI

struct MaterialByline: View {
    let item: TrainingMaterial
    let catalog: MaterialCatalog

    var body: some View {
        Text([item.coachName, catalog.displayName(for: item.category)].filter { !$0.isEmpty }.joined(separator: " · "))
            .font(.subheadline)
            .foregroundStyle(TrainingStyle.secondaryText)
    }
}

struct MaterialVideoCover: View {
    let url: URL?
    var compact = false
    private var provider: String { url.map(platformName) ?? "Видео" }

    var body: some View {
        TrainingStyle.surface
            .aspectRatio(16.0 / 9.0, contentMode: .fit)
            .overlay {
                if let url, let thumbnail = youtubeThumbnail(for: url) {
                    AsyncImage(url: thumbnail) { phase in
                        if let image = phase.image {
                            image.resizable().scaledToFill()
                        } else {
                            providerCover
                        }
                    }
                } else {
                    providerCover
                }
            }
            .overlay(alignment: .bottomTrailing) {
                if url != nil {
                    Image(systemName: "play.fill")
                        .font(compact ? .caption2 : .body)
                        .foregroundStyle(TrainingStyle.ivory)
                        .frame(width: compact ? 25 : 39, height: compact ? 25 : 39)
                        .background(TrainingStyle.graphite, in: Circle())
                        .padding(compact ? 5 : 12)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: compact ? 8 : 13))
            .accessibilityHidden(true)
    }

    private var providerCover: some View {
        TrainingStyle.elevated
            .overlay(alignment: .bottomLeading) {
                if !compact {
                    Text(provider).font(.headline)
                        .foregroundStyle(.primary)
                        .padding(14)
                }
            }
    }
}

struct MaterialDetailScreen: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @State private var material: TrainingMaterial
    @State private var edit = false
    @State private var delete = false
    @State private var playback: TrainingMaterial?
    @State private var readAccess = ReadAccess.checking
    @State private var validationID = UUID()
    @State private var action = ActionState()
    let role: Role
    let catalog: MaterialCatalog
    let verify: (String) async -> MaterialAccess
    let didChange: () async -> Void

    private enum ReadAccess { case checking, granted, unavailable, failure(String) }

    init(material: TrainingMaterial, role: Role, catalog: MaterialCatalog,
         verify: @escaping (String) async -> MaterialAccess, didChange: @escaping () async -> Void) {
        _material = State(initialValue: material)
        self.role = role
        self.catalog = catalog
        self.verify = verify
        self.didChange = didChange
    }

    var body: some View {
        SportPage {
            if role == .athlete {
                switch readAccess {
                case .checking: ProgressView("Проверка доступа…")
                case .granted: details
                case .unavailable:
                    EmptyRow(title: "Материал недоступен", description: "У вашего аккаунта больше нет доступа к этому видео.")
                case .failure(let message):
                    ProblemRow(message: message) { Task { await updateReadAccess() } }
                }
            } else {
                details
            }
            if let error = action.error { ProblemRow(message: error) }
        }
        .modifier(MaterialPlayback(request: $playback, role: role, verify: { id in
            let result = await verify(id)
            if case .unavailable = result { readAccess = .unavailable }
            if case .failure(let message) = result { readAccess = .failure(message) }
            return result
        }))
        .task(id: scenePhase) {
            guard role == .athlete else { return }
            if scenePhase == .active { await updateReadAccess() }
            if scenePhase == .background { hideProtectedDetail() }
        }
        .onDisappear { hideProtectedDetail() }
        .navigationTitle("Материал")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if role == .coach {
                ToolbarItem(placement: .primaryAction) {
                    Menu {
                        Button("Изменить материал", systemImage: "pencil") { edit = true }
                        Button("Удалить материал", systemImage: "trash", role: .destructive) { delete = true }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                            .frame(minWidth: 44, minHeight: 44)
                    }
                    .accessibilityLabel("Действия с материалом")
                }
            }
        }
        .disabled(action.busy)
        .sheet(isPresented: $edit) {
            MaterialEditSheet(material: material, catalog: catalog) { updated in
                material = updated
                await didChange()
            }
        }
        .confirmationDialog("Удалить материал?", isPresented: $delete, titleVisibility: .visible) {
            Button("Удалить", role: .destructive) {
                Task {
                    await action.run {
                        try await model.requireClient().deleteMaterial(id: material.id)
                        await didChange()
                        dismiss()
                    }
                }
            }
        }
    }

    @ViewBuilder private var details: some View {
        VStack(alignment: .leading, spacing: 14) {
            Button { playback = material } label: { MaterialVideoCover(url: supportedMaterialURL(material.url)) }
                .buttonStyle(.plain)
                .disabled(supportedMaterialURL(material.url) == nil)
                .accessibilityLabel("Смотреть видео: \(material.title)")
            Text(material.title)
                .font(TrainingStyle.display(.largeTitle))
                .accessibilityAddTraits(.isHeader)
            MaterialByline(item: material, catalog: catalog)
        }
        if let url = supportedMaterialURL(material.url) {
            Button { playback = material } label: {
                if role == .athlete, playback != nil { ProgressView("Проверка доступа…") }
                else { Label("Открыть в \(platformName(url))", systemImage: "arrow.up.right") }
            }
            .buttonStyle(SportPrimaryButtonStyle())
        } else {
            ProblemRow(message: "Ссылка недоступна.")
        }
        if role == .coach {
            Label(material.groupIds.isEmpty ? "Доступно всей команде" : "Групп с доступом: \(material.groupIds.count)",
                  systemImage: "person.2").font(.subheadline).foregroundStyle(TrainingStyle.secondaryText)
        }
    }

    private func updateReadAccess() async {
        let id = UUID()
        validationID = id
        readAccess = .checking
        let result = await verify(material.id)
        guard !Task.isCancelled, validationID == id, scenePhase == .active else { return }
        switch result {
        case .available(let current): material = current; readAccess = .granted
        case .unavailable: readAccess = .unavailable
        case .failure(let message): readAccess = .failure(message)
        case .cancelled: break
        }
    }

    private func hideProtectedDetail() {
        validationID = UUID()
        readAccess = .checking
    }
}

struct MaterialSafariView: UIViewControllerRepresentable {
    @Environment(\.dismiss) private var dismiss
    let url: URL

    func makeCoordinator() -> Coordinator { Coordinator(dismiss: dismiss) }

    func makeUIViewController(context: Context) -> SFSafariViewController {
        let controller = SFSafariViewController(url: url)
        controller.delegate = context.coordinator
        return controller
    }

    func updateUIViewController(_ controller: SFSafariViewController, context: Context) {}

    @MainActor
    final class Coordinator: NSObject, @preconcurrency SFSafariViewControllerDelegate {
        let dismiss: DismissAction

        init(dismiss: DismissAction) {
            self.dismiss = dismiss
        }

        func safariViewControllerDidFinish(_ controller: SFSafariViewController) {
            dismiss()
        }
    }
}

private func youtubeThumbnail(for url: URL) -> URL? {
    guard platformName(url) == "YouTube" else { return nil }

    let path = url.pathComponents.dropFirst()
    let id: String?
    if url.host?.lowercased() == "youtu.be" {
        id = path.first
    } else if path.first == "watch" {
        id = URLComponents(url: url, resolvingAgainstBaseURL: false)?
            .queryItems?.first(where: { $0.name == "v" })?.value
    } else if let route = path.first, ["shorts", "embed", "live", "v"].contains(route) {
        id = path.dropFirst().first
    } else {
        id = nil
    }
    guard let id, id.range(of: #"^[A-Za-z0-9_-]{11}$"#, options: .regularExpression) != nil else { return nil }
    return URL(string: "https://i.ytimg.com/vi/\(id)/hqdefault.jpg")
}

struct MaterialEditSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var title: String
    @State private var url: String
    @State private var category: String
    @State private var selection: Set<String>
    @State private var everyone: Bool
    @State private var groups = RemoteList<TrainingGroup>()
    @State private var action = ActionState()
    @State private var choosingCategory = false
    let material: TrainingMaterial?
    let catalog: MaterialCatalog
    let onSave: (TrainingMaterial) async -> Void

    init(material: TrainingMaterial? = nil, catalog: MaterialCatalog, initialCategory: String? = nil,
         onSave: @escaping (TrainingMaterial) async -> Void) {
        self.material = material
        self.catalog = catalog
        self.onSave = onSave
        _title = State(initialValue: material?.title ?? "")
        _url = State(initialValue: material?.url ?? "")
        _category = State(initialValue: material?.category ?? initialCategory ?? "")
        _selection = State(initialValue: Set(material?.groupIds ?? []))
        _everyone = State(initialValue: material?.groupIds.isEmpty ?? true)
    }

    var body: some View {
        EditSheet(title: material == nil ? "Новый материал" : "Изменить материал", action: action) {
            Section("Ссылка") {
                TextField("Название", text: $title).frame(minHeight: 44)
                TextField("HTTPS-ссылка YouTube или VK", text: $url)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .frame(minHeight: 44)
                if !url.trimmed.isEmpty && supportedMaterialURL(url) == nil {
                    Text("Вставьте HTTPS-ссылку на YouTube или VK Видео.").foregroundStyle(.secondary)
                }
            }
            Section("Категория") {
                Button { choosingCategory = true } label: {
                    HStack(spacing: 8) {
                        Text(category.isEmpty ? "Выбрать категорию" : catalog.displayName(for: category))
                            .multilineTextAlignment(.leading)
                        Spacer(minLength: 4)
                        Image(systemName: "chevron.up.chevron.down").font(.footnote.weight(.semibold))
                            .accessibilityHidden(true)
                    }
                    .frame(minHeight: 44)
                }
                .accessibilityLabel("Категория материала")
                .accessibilityValue(category.isEmpty ? "Не выбрана" : catalog.displayName(for: category))
            }
            GroupAccessRows(groups: groups, everyone: $everyone, selection: $selection, load: load)
            if !everyone, groups.loaded, groups.error == nil, let material,
               !Set(material.groupIds).isSubset(of: activeGroupIDs) {
                Text("В прежней аудитории есть недоступная группа. При изменении доступа останутся только выбранные действующие группы.")
                    .font(.subheadline)
                    .foregroundStyle(TrainingStyle.secondaryText)
            }
            if let error = action.error { ProblemRow(message: error) }
            MutationButton(title: "Сохранить материал", state: action,
                           disabled: title.trimmed.isEmpty || category.trimmed.isEmpty || supportedMaterialURL(url) == nil || !validAudience) {
                let client = try model.requireClient()
                let result: TrainingMaterial
                let targets = everyone ? [] : selection.intersection(activeGroupIDs).sorted()
                if let material {
                    result = try await client.updateMaterial(
                        id: material.id,
                        MaterialUpdate(title: title.trimmed, url: url.trimmed,
                                       category: category == material.category ? nil : category.trimmed,
                                       groupIds: audienceChanged ? targets : nil)
                    )
                } else {
                    result = try await client.createMaterial(
                        MaterialCreate(title: title.trimmed, url: url.trimmed, category: category.trimmed, groupIds: targets)
                    )
                }
                await onSave(result)
                dismiss()
            }
        }
        .sheet(isPresented: $choosingCategory) {
            MaterialCategoryPickerView(catalog: catalog, selected: category) { category = $0 }
        }
        .task { await load() }
    }

    private var activeGroupIDs: Set<String> { Set(groups.items.map(\.id)) }

    private var audienceChanged: Bool {
        guard let material else { return true }
        return everyone != material.groupIds.isEmpty || (!everyone && selection != Set(material.groupIds))
    }

    private var validAudience: Bool {
        if everyone || !audienceChanged { return true }
        return groups.loaded && groups.error == nil && !selection.isDisjoint(with: activeGroupIDs)
    }

    private func load() async { await groups.load { try await model.requireClient().groups(role: .coach) } }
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
    guard let url = URL(string: value.trimmed), url.scheme?.lowercased() == "https",
          let host = url.host?.lowercased(), url.user == nil, url.password == nil,
          ["youtube.com", "www.youtube.com", "m.youtube.com", "youtu.be",
           "vk.com", "www.vk.com", "m.vk.com", "vkvideo.ru", "www.vkvideo.ru"].contains(host) else { return nil }
    return url
}

private func platformName(_ url: URL) -> String {
    url.host?.lowercased().contains("youtu") == true ? "YouTube" : "VK Видео"
}
