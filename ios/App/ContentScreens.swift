import BorcuhaCore
import SwiftUI

struct MaterialsScreen: View {
    @Environment(AppModel.self) private var model
    @State private var materials = RemoteList<TrainingMaterial>()
    @State private var add = false
    let role: Role

    private var categories: [String] {
        Set(materials.items.map(\.category)).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    var body: some View {
        List {
            RemoteRows(source: materials, emptyTitle: "Пока нет материалов",
                       emptyDescription: role == .coach ? "Добавьте полезную ссылку YouTube или VK Видео." : "Здесь появятся материалы, которыми поделятся тренеры.",
                       retry: load) { items in
                ForEach(categories, id: \.self) { category in
                    Section(category) {
                        ForEach(items.filter { $0.category == category }, id: \.id) { material in
                            NavigationLink {
                                MaterialDetailScreen(material: material, role: role, didChange: load)
                            } label: {
                                VStack(alignment: .leading, spacing: 5) {
                                    Text(material.title).font(.headline)
                                    if role == .athlete { Text(material.coachName).foregroundStyle(.secondary) }
                                    Label(supportedMaterialURL(material.url).map(platformName) ?? "Видео", systemImage: "play.rectangle")
                                        .font(.subheadline)
                                        .foregroundStyle(.secondary)
                                }
                                .padding(.vertical, 6)
                                .frame(minHeight: 44, alignment: .leading)
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle("Материалы")
        .toolbar {
            if role == .coach {
                ToolbarItem(placement: .primaryAction) {
                    Button("Добавить материал", systemImage: "plus") { add = true }
                        .labelStyle(.iconOnly)
                        .frame(minWidth: 44, minHeight: 44)
                }
            }
        }
        .sheet(isPresented: $add) { MaterialEditSheet { _ in await load() } }
        .task { await load() }
        .refreshable { await load() }
    }

    private func load() async { await materials.load { try await model.requireClient().materials(role: role) } }
}

private struct MaterialDetailScreen: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var material: TrainingMaterial
    @State private var edit = false
    @State private var delete = false
    @State private var action = ActionState()
    let role: Role
    let didChange: () async -> Void

    init(material: TrainingMaterial, role: Role, didChange: @escaping () async -> Void) {
        _material = State(initialValue: material)
        self.role = role
        self.didChange = didChange
    }

    var body: some View {
        List {
            Section(material.category) {
                Text(material.title).font(.title2.bold())
                if role == .athlete { Text(material.coachName).foregroundStyle(.secondary) }
                if let url = supportedMaterialURL(material.url) {
                    Link(destination: url) {
                        Label("Открыть в \(platformName(url))", systemImage: "arrow.up.right")
                            .frame(minHeight: 44, alignment: .leading)
                    }
                } else {
                    ProblemRow(message: "Ссылка недоступна.")
                }
            }
            if role == .coach {
                Section {
                    Text(material.groupIds.isEmpty ? "Доступно всей команде" : "Групп с доступом: \(material.groupIds.count)")
                        .foregroundStyle(.secondary)
                    Button("Изменить материал") { edit = true }.frame(minHeight: 44)
                    Button("Удалить материал", role: .destructive) { delete = true }.frame(minHeight: 44)
                    if let error = action.error { ProblemRow(message: error) }
                }
            }
        }
        .navigationTitle("Материал")
        .navigationBarTitleDisplayMode(.inline)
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
    @State private var add = false
    let role: Role

    var body: some View {
        List {
            RemoteRows(source: announcements, emptyTitle: "Пока нет объявлений",
                       emptyDescription: role == .coach ? "Опубликуйте сообщение для одной или нескольких групп." : "Здесь появятся сообщения ваших тренеров.",
                       retry: load) { items in
                ForEach(items, id: \.id) { item in
                    NavigationLink {
                        AnnouncementDetail(item: item, role: role, didChange: load)
                    } label: { AnnouncementLabel(item: item, role: role) }
                }
            }
        }
        .navigationTitle("Объявления")
        .toolbar {
            if role == .coach {
                ToolbarItem(placement: .primaryAction) {
                    Button("Написать объявление", systemImage: "plus") { add = true }
                        .labelStyle(.iconOnly)
                        .frame(minWidth: 44, minHeight: 44)
                }
            }
        }
        .sheet(isPresented: $add) { AnnouncementEditSheet(onSave: load) }
        .task { await load() }
        .refreshable { await load() }
    }

    private func load() async { await announcements.load { try await model.requireClient().announcements(role: role) } }
}

struct AnnouncementLabel: View {
    let item: Announcement
    let role: Role

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(item.title).font(.headline)
            Text(item.body).lineLimit(2).foregroundStyle(.secondary)
            Text(role == .athlete ? "\(item.coachName) · \(trainingDate(item.createdAt))" : trainingDate(item.createdAt))
                .font(.subheadline)
                .foregroundStyle(.secondary)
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
    @State private var delete = false
    @State private var action = ActionState()
    let item: Announcement
    let role: Role
    let didChange: () async -> Void

    var body: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 12) {
                    Text(item.title).font(.title2.bold())
                    Text("\(item.coachName) · \(trainingDate(item.createdAt))")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    Text(item.body).textSelection(.enabled)
                }
                .padding(.vertical, 6)
            }
            if role == .coach {
                Section {
                    Text(item.groupIds.isEmpty ? "Для всей команды" : "Групп: \(item.groupIds.count)")
                        .foregroundStyle(.secondary)
                    Button("Удалить объявление", role: .destructive) { delete = true }.frame(minHeight: 44)
                }
            }
            if let error = action.error { ProblemRow(message: error) }
        }
        .navigationTitle("Объявление")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            guard role == .athlete, item.readAt == nil else { return }
            await action.run {
                try await model.requireClient().readAnnouncement(id: item.id)
                await didChange()
            }
        }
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
