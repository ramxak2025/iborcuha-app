import BorcuhaCore
import SafariServices
import SwiftUI

struct MaterialsScreen: View {
    @Environment(AppModel.self) private var model
    @State private var materials = RemoteList<TrainingMaterial>()
    @State private var action = ActionState()
    @State private var category: String?
    @State private var edit: TrainingMaterial?
    @State private var delete: TrainingMaterial?
    @State private var add = false
    @State private var playing: TrainingMaterial?
    let role: Role

    private var categories: [String] {
        Set(materials.items.map(\.category)).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    var body: some View {
        SportPage {
            if !categories.isEmpty || role == .coach {
                HStack(spacing: 8) {
                    if !categories.isEmpty { categorySelector }
                    if role == .coach {
                        Spacer(minLength: 0)
                        Button { add = true } label: {
                            Label("Добавить", systemImage: "plus")
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .buttonStyle(TrainingTextButtonStyle())
                        .accessibilityLabel("Добавить материал")
                    }
                }
            }
            if let error = action.error { ProblemRow(message: error) }
            RemoteRows(source: materials, emptyTitle: "Пока нет материалов",
                       emptyDescription: role == .coach ? "Добавьте полезную ссылку YouTube или VK Видео." : "Здесь появятся материалы, которыми поделятся тренеры.",
                       retry: load) { items in
                let filtered = items.filter { category == nil || $0.category == category }
                LazyVStack(alignment: .leading, spacing: 17) {
                    ForEach(filtered) { item in
                        materialTile(item, featured: item.id == filtered.first?.id)
                        if item.id != filtered.last?.id { Divider() }
                    }
                }
            }
        }
        .navigationTitle("Материалы")
        .toolbar(.hidden, for: .navigationBar)
        .sensoryFeedback(.selection, trigger: category)
        .sheet(item: $playing) { item in
            if let url = supportedMaterialURL(item.url) { MaterialSafariView(url: url).ignoresSafeArea() }
        }
        .sheet(isPresented: $add) { MaterialEditSheet { _ in await load() } }
        .sheet(item: $edit) { item in MaterialEditSheet(material: item) { _ in await load() } }
        .alert("Удалить материал?", isPresented: Binding(
            get: { delete != nil },
            set: { if !$0 { delete = nil } }
        ), presenting: delete) { item in
            Button("Удалить", role: .destructive) {
                Task {
                    await action.run {
                        try await model.requireClient().deleteMaterial(id: item.id)
                        await load()
                    }
                }
            }
            Button("Отмена", role: .cancel) {}
        } message: { item in
            Text(item.title)
        }
        .disabled(action.busy)
        .task { await load() }
        .refreshable { await load() }
    }

    private var categorySelector: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                categoryButton("Все", value: nil)
                ForEach(categories, id: \.self) { value in categoryButton(value, value: value) }
            }
        }
        .scrollIndicators(.hidden)
        .accessibilityLabel("Категории материалов")
    }

    private func categoryButton(_ title: String, value: String?) -> some View {
        Button { category = value } label: {
            SportChip(title, selected: category == value)
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(category == value ? .isSelected : [])
    }

    private func materialTile(_ item: TrainingMaterial, featured: Bool) -> some View {
        let compact = !featured
        let layout = featured
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 9))
            : AnyLayout(HStackLayout(alignment: .center, spacing: 12))
        return layout {
            Button { playing = item } label: {
                MaterialVideoCover(url: supportedMaterialURL(item.url), compact: compact)
                    .frame(width: compact ? 95 : nil)
            }
            .buttonStyle(.plain)
            .disabled(supportedMaterialURL(item.url) == nil)
            .accessibilityLabel("Смотреть видео: \(item.title)")
            NavigationLink {
                MaterialDetailScreen(material: item, role: role, didChange: load)
            } label: {
                HStack(spacing: 6) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(item.title)
                            .font(featured ? TrainingStyle.display(.title2) : .headline)
                            .fixedSize(horizontal: false, vertical: true)
                        MaterialByline(item: item)
                    }
                    Spacer(minLength: 4)
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(TrainingStyle.secondaryText)
                        .accessibilityHidden(true)
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contextMenu {
            if role == .coach {
                Button("Изменить материал", systemImage: "pencil") { edit = item }
                Button("Удалить материал", systemImage: "trash", role: .destructive) { delete = item }
            }
        }
    }

    private func load() async {
        if await materials.load({ try await model.requireClient().materials(role: role) }),
           let category, !categories.contains(category) {
            self.category = nil
        }
    }
}

private struct MaterialByline: View {
    let item: TrainingMaterial

    var body: some View {
        Text([item.coachName, item.category].filter { !$0.isEmpty }.joined(separator: " · "))
            .font(.subheadline)
            .foregroundStyle(TrainingStyle.secondaryText)
    }
}

private struct MaterialVideoCover: View {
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
                        .foregroundStyle(TrainingStyle.paper)
                        .frame(width: compact ? 25 : 39, height: compact ? 25 : 39)
                        .background(TrainingStyle.printInk, in: Circle())
                        .padding(compact ? 5 : 12)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: compact ? 8 : 13))
            .accessibilityHidden(true)
    }

    private var providerCover: some View {
        TrainingStyle.paper
            .overlay {
                Canvas { context, size in
                    let step = size.width * 0.075
                    for i in 0..<4 {
                        let shift = CGFloat(i) * step
                        var frame = Path()
                        frame.move(to: CGPoint(x: size.width * 0.51 + shift, y: -4))
                        frame.addLine(to: CGPoint(x: size.width * 0.36 + shift, y: size.height * 0.78))
                        frame.addLine(to: CGPoint(x: size.width * 0.93 + shift, y: size.height * 0.78))
                        frame.addLine(to: CGPoint(x: size.width * 1.08 + shift, y: -4))
                        context.stroke(frame, with: .color(TrainingStyle.printInk.opacity(0.28)), lineWidth: 1)
                    }
                }
            }
            .overlay(alignment: .bottomLeading) {
                if !compact {
                    Text(provider).font(TrainingStyle.display(.title3))
                        .foregroundStyle(TrainingStyle.printInk).padding(14)
                }
            }
    }
}

private struct MaterialDetailScreen: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var material: TrainingMaterial
    @State private var edit = false
    @State private var delete = false
    @State private var showVideo = false
    @State private var action = ActionState()
    let role: Role
    let didChange: () async -> Void

    init(material: TrainingMaterial, role: Role, didChange: @escaping () async -> Void) {
        _material = State(initialValue: material)
        self.role = role
        self.didChange = didChange
    }

    var body: some View {
        SportPage {
            VStack(alignment: .leading, spacing: 14) {
                Button { showVideo = true } label: {
                    MaterialVideoCover(url: supportedMaterialURL(material.url))
                }
                .buttonStyle(.plain)
                .disabled(supportedMaterialURL(material.url) == nil)
                .accessibilityLabel("Смотреть видео: \(material.title)")
                Text(material.title)
                    .font(TrainingStyle.display(.largeTitle))
                    .accessibilityAddTraits(.isHeader)
                MaterialByline(item: material)
            }
            if let url = supportedMaterialURL(material.url) {
                Button("Открыть в \(platformName(url))", systemImage: "arrow.up.right") { showVideo = true }
                    .buttonStyle(SportPrimaryButtonStyle())

            } else {
                ProblemRow(message: "Ссылка недоступна.")
            }
            if role == .coach {
                Label(material.groupIds.isEmpty ? "Доступно всей команде" : "Групп с доступом: \(material.groupIds.count)",
                      systemImage: "person.2")
                    .font(.subheadline)
                    .foregroundStyle(TrainingStyle.secondaryText)
            }
            if let error = action.error { ProblemRow(message: error) }
        }
        .sheet(isPresented: $showVideo) {
            if let url = supportedMaterialURL(material.url) { MaterialSafariView(url: url).ignoresSafeArea() }
        }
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
            MaterialEditSheet(material: material) { updated in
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
}

private struct MaterialSafariView: UIViewControllerRepresentable {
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

private struct MaterialEditSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var title: String
    @State private var url: String
    @State private var category: String
    @State private var selection: Set<String>
    @State private var everyone: Bool
    @State private var groups = RemoteList<TrainingGroup>()
    @State private var action = ActionState()
    let material: TrainingMaterial?
    let onSave: (TrainingMaterial) async -> Void

    init(material: TrainingMaterial? = nil, onSave: @escaping (TrainingMaterial) async -> Void) {
        self.material = material
        self.onSave = onSave
        _title = State(initialValue: material?.title ?? "")
        _url = State(initialValue: material?.url ?? "")
        _category = State(initialValue: material?.category ?? "")
        _selection = State(initialValue: Set(material?.groupIds ?? []))
        _everyone = State(initialValue: material?.groupIds.isEmpty ?? true)
    }

    var body: some View {
        EditSheet(title: material == nil ? "Новый материал" : "Изменить материал", action: action) {
            Section("Ссылка") {
                TextField("Название", text: $title).frame(minHeight: 44)
                TextField("Категория", text: $category).frame(minHeight: 44)
                TextField("HTTPS-ссылка YouTube или VK", text: $url)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .frame(minHeight: 44)
                if !url.trimmed.isEmpty && supportedMaterialURL(url) == nil {
                    Text("Вставьте HTTPS-ссылку на YouTube или VK Видео.").foregroundStyle(.secondary)
                }
            }
            GroupAccessRows(groups: groups, everyone: $everyone, selection: $selection, load: load)
            if let error = action.error { ProblemRow(message: error) }
            MutationButton(title: "Сохранить материал", state: action,
                           disabled: title.trimmed.isEmpty || category.trimmed.isEmpty || supportedMaterialURL(url) == nil || (!everyone && selection.isEmpty)) {
                let client = try model.requireClient()
                let result: TrainingMaterial
                let targets = everyone ? [] : selection.sorted()
                if let material {
                    let updatedTargets = Set(targets) == Set(material.groupIds) ? nil : targets
                    result = try await client.updateMaterial(
                        id: material.id,
                        MaterialUpdate(title: title.trimmed, url: url.trimmed, category: category.trimmed, groupIds: updatedTargets)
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
        .task { await load() }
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

private func supportedMaterialURL(_ value: String) -> URL? {
    guard let url = URL(string: value.trimmed), url.scheme?.lowercased() == "https",
          let host = url.host?.lowercased(), url.user == nil, url.password == nil,
          ["youtube.com", "www.youtube.com", "m.youtube.com", "youtu.be",
           "vk.com", "www.vk.com", "m.vk.com", "vkvideo.ru", "www.vkvideo.ru"].contains(host) else { return nil }
    return url
}

private func platformName(_ url: URL) -> String {
    url.host?.lowercased().contains("youtu") == true ? "YouTube" : "VK Видео"
}
