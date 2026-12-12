import BorcuhaCore
import SwiftUI

struct MaterialsScreen: View {
    @Environment(AppModel.self) private var model
    @State private var store = MaterialLibraryStore()
    let role: Role

    var body: some View {
        MaterialLibraryPage(role: role, store: store, location: .library, reload: load)
            .navigationDestination(for: LibraryRoute.self) { route in
                switch route {
                case .location(let location):
                    MaterialLibraryPage(role: role, store: store, location: location, reload: load)
                case .material(let id):
                    if let item = store.records.first(where: { $0.id == id }) {
                        MaterialDetailScreen(material: item, role: role, catalog: store.catalog,
                                             verify: { await store.verify($0, model: model, role: role) }, didChange: load)
                    } else {
                        ContentUnavailableView("Материал недоступен", systemImage: "play.rectangle")
                            .navigationBarTitleDisplayMode(.inline)
                    }
                }
            }
            .task { if role == .coach { await load() } }
    }

    private func load() async {
        _ = await store.load(model: model, role: role)
    }
}

private enum LibraryRoute: Hashable {
    case location(MaterialLocation), material(String)
}

private enum MaterialLocation: Hashable {
    case library, all, category(MaterialCategoryNode)

    var title: String {
        switch self {
        case .library: "Категории"
        case .all: "Все видео"
        case .category(let node): node.title
        }
    }

    var category: MaterialCategoryNode? {
        if case .category(let node) = self { return node }
        return nil
    }
}

private enum LibraryAudience: Hashable {
    case all, wholeTeam, group(String)
}

private enum LibraryProvider: String, CaseIterable {
    case youtube = "YouTube", vk = "VK Видео"

    func matches(_ material: TrainingMaterial) -> Bool {
        guard let host = supportedMaterialURL(material.url)?.host?.lowercased() else { return false }
        let isYouTube = host == "youtu.be" || host == "youtube.com" || host.hasSuffix(".youtube.com")
        return self == .youtube ? isYouTube : !isYouTube
    }
}

private struct LibraryFilters: Equatable {
    var provider: LibraryProvider?
    var coachID: String?
    var audience: LibraryAudience = .all

    func includes(_ item: TrainingMaterial) -> Bool {
        guard provider?.matches(item) != false, coachID == nil || coachID == item.coachId else { return false }
        switch audience {
        case .all: return true
        case .wholeTeam: return item.groupIds.isEmpty
        case .group(let id): return item.groupIds.isEmpty || item.groupIds.contains(id)
        }
    }
}

@MainActor @Observable
private final class MaterialLibraryStore {
    let materials = RemoteList<TrainingMaterial>()
    let groups = RemoteList<TrainingGroup>()
    private(set) var records: [TrainingMaterial] = []
    private(set) var catalog = MaterialCatalog(materials: [])
    private(set) var filtered: [TrainingMaterial] = []
    private(set) var counts: [String: Int] = [:]
    private(set) var assigned: [String: [TrainingMaterial]] = [:]
    private(set) var coaches: [TrainingMaterial] = []
    @ObservationIgnored private var pendingRead: (id: UUID, task: Task<Bool, Never>)?
    var filters = LibraryFilters() {
        didSet { if filters != oldValue { applyFilters() } }
    }

    func load(model: AppModel, role: Role) async -> Bool {
        async let groupWork: Void = loadGroups(model: model, role: role)
        let success = await refreshMaterials(model: model, role: role)
        await groupWork
        return success
    }

    func refreshMaterials(model: AppModel, role: Role) async -> Bool {
        guard let owner = model.account?.id, model.role == role else { return false }
        // A playback check must see a response requested after the tap. Serialize
        // it behind an in-flight reload without invalidating the caller's result.
        let previous = pendingRead?.task
        let id = UUID()
        let task = Task {
            if let previous { _ = await previous.value }
            guard !Task.isCancelled, model.account?.id == owner, model.role == role else { return false }
            return await fetchMaterials(model: model, role: role, owner: owner)
        }
        pendingRead = (id, task)
        let success = await withTaskCancellationHandler {
            await task.value
        } onCancel: { task.cancel() }
        if pendingRead?.id == id { pendingRead = nil }
        return success && !Task.isCancelled && model.account?.id == owner && model.role == role
    }

    private func fetchMaterials(model: AppModel, role: Role, owner: String) async -> Bool {
        let loaded = await materials.load { try await model.requireClient().materials(role: role) }
        if loaded, owner == model.account?.id, role == model.role, !Task.isCancelled {
            if records == materials.items { return true }
            records = materials.items
            catalog = MaterialCatalog(materials: records)
            coaches = Dictionary(grouping: records, by: \.coachId)
                .compactMap { $0.value.first }.sorted { $0.coachName.localizedStandardCompare($1.coachName) == .orderedAscending }
            if let id = filters.coachID, !coaches.contains(where: { $0.coachId == id }) {
                filters.coachID = nil
            } else {
                applyFilters()
            }
            return true
        }
        return false
    }

    func verify(_ id: String, model: AppModel, role: Role) async -> MaterialAccess {
        let owner = model.account?.id
        let loaded = await refreshMaterials(model: model, role: role)
        guard !Task.isCancelled, owner != nil, owner == model.account?.id, role == model.role else { return .cancelled }
        guard loaded else { return .failure(materials.error ?? "Не удалось проверить доступ к видео.") }
        guard let item = records.first(where: { $0.id == id }) else { return .unavailable }
        return .available(item)
    }

    private func loadGroups(model: AppModel, role: Role) async {
        guard role == .coach else { return }
        if await groups.load({ try await model.requireClient().groups(role: .coach) }),
           case .group(let id) = filters.audience, !groups.items.contains(where: { $0.id == id }) {
            filters.audience = .all
        }
    }

    private func applyFilters() {
        filtered = records.filter(filters.includes)
        counts = catalog.counts(for: filtered)
        assigned = Dictionary(grouping: filtered) { catalog.path(for: $0.category).last?.id ?? "" }
    }
}

private struct MaterialLibraryPage: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.scenePhase) private var scenePhase
    @State private var query = ""
    @State private var action = ActionState()
    @State private var playing: TrainingMaterial?
    @State private var editing: TrainingMaterial?
    @State private var deleting: TrainingMaterial?
    @State private var adding = false
    @State private var showsEmptyCategories = false
    @State private var athleteAccessChecked = false
    @State private var validationID = UUID()
    let role: Role
    @Bindable var store: MaterialLibraryStore
    let location: MaterialLocation
    let reload: () async -> Void
    private var materials: RemoteList<TrainingMaterial> { store.materials }
    private var filters: LibraryFilters { store.filters }

    var body: some View {
        let catalog = store.catalog
        return SportPage {
            if let error = action.error { ProblemRow(message: error) }
            if let error = materials.error { ProblemRow(message: error) { Task { await refreshPage() } } }
            if (materials.loading && !materials.loaded) ||
                (role == .athlete && !athleteAccessChecked && materials.error == nil) {
                ProgressView("Загрузка материалов…")
            }
            if materials.loaded && (role == .coach || athleteAccessChecked) {
                if filters != LibraryFilters() { filterSummary }
                content(catalog: catalog, filtered: store.filtered)
            }
        }
        .navigationTitle(location.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always),
                    prompt: "Название, категория или тренер")
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                if !store.records.isEmpty && (role == .coach || athleteAccessChecked) { filterMenu }
                if role == .coach {
                    Button { adding = true } label: { Image(systemName: "plus") }
                        .accessibilityLabel("Добавить материал")
                }
            }
        }
        .modifier(MaterialPlayback(request: $playing, role: role, verify: verify))
        .sheet(isPresented: $adding) {
            MaterialEditSheet(catalog: catalog, initialCategory: location.category?.storageValue) { _ in await reload() }
        }
        .sheet(item: $editing) { material in
            MaterialEditSheet(material: material, catalog: catalog) { _ in await reload() }
        }
        .alert("Удалить материал?", isPresented: Binding(
            get: { deleting != nil }, set: { if !$0 { deleting = nil } }
        ), presenting: deleting) { item in
            Button("Удалить", role: .destructive) {
                Task {
                    await action.run {
                        try await model.requireClient().deleteMaterial(id: item.id)
                        await reload()
                    }
                }
            }
            Button("Отмена", role: .cancel) {}
        } message: { item in Text(item.title) }
        .disabled(action.busy)
        .task(id: scenePhase) {
            guard role == .athlete else { return }
            if scenePhase == .active {
                athleteAccessChecked = false
                await refreshPage()
            }
            if scenePhase == .background { hideProtectedRows() }
        }
        .onDisappear { hideProtectedRows() }
        .refreshable { await refreshPage() }
    }

    private func refreshPage() async {
        if role == .athlete {
            let id = UUID()
            validationID = id
            let checked = await store.refreshMaterials(model: model, role: role)
            if !Task.isCancelled, validationID == id { athleteAccessChecked = checked }
        } else {
            await reload()
        }
    }

    private func hideProtectedRows() {
        validationID = UUID()
        athleteAccessChecked = false
    }

    private func verify(_ id: String) async -> MaterialAccess { await store.verify(id, model: model, role: role) }

    @ViewBuilder private func content(catalog: MaterialCatalog, filtered: [TrainingMaterial]) -> some View {
        if !query.trimmed.isEmpty {
            let result = catalog.matching(filtered, category: location.category, query: query)
            if result.isEmpty {
                EmptyRow(title: "Ничего не найдено", description: "Попробуйте другое название, категорию или имя тренера.")
            } else {
                videos(result, title: "Найдено \(result.count) видео", catalog: catalog)
            }
        } else {
            switch location {
            case .library:
                if store.records.isEmpty {
                    EmptyRow(title: "Пока нет материалов",
                             description: role == .coach ? "Добавьте ссылку на YouTube или VK Видео и выберите, кому она доступна." :
                                "Здесь появятся видео, которыми с вами поделятся тренеры.")
                } else {
                    NavigationLink(value: LibraryRoute.location(.all)) {
                        HStack(spacing: 12) {
                            Image(systemName: "play.rectangle.on.rectangle").foregroundStyle(TrainingStyle.action)
                            Text("Все видео").font(.headline)
                            Spacer(minLength: 4)
                            countAndChevron(filtered.count)
                        }
                        .padding(.horizontal, 14)
                        .frame(minHeight: 55)
                        .background(TrainingStyle.surface, in: RoundedRectangle(cornerRadius: 12))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Все видео")
                    .accessibilityValue(String(filtered.count))
                }
                let available = catalog.roots.filter { (store.counts[$0.id] ?? 0) > 0 }
                if !available.isEmpty { categoryList(available) }
                if filters == LibraryFilters() {
                    let empty = catalog.roots.filter { (store.counts[$0.id] ?? 0) == 0 }
                    if !empty.isEmpty {
                        DisclosureGroup(isExpanded: $showsEmptyCategories) {
                            categoryList(empty)
                        } label: {
                            Text(available.isEmpty ? "Посмотреть категории" : "Категории без видео")
                                .font(.headline).frame(minHeight: 44, alignment: .leading)
                        }
                    }
                } else if available.isEmpty { noVideos }
            case .all:
                if filtered.isEmpty { noVideos } else { videos(filtered, title: nil, catalog: catalog) }
            case .category(let node):
                let live = catalog.path(for: node).last
                let children = live?.children ?? []
                let direct = store.assigned[node.id] ?? []
                if !children.isEmpty {
                    categoryList(children, title: "Подкатегории")
                }
                if !direct.isEmpty {
                    videos(direct, title: children.isEmpty ? nil : "Видео в этой категории", catalog: catalog)
                } else if children.isEmpty || (store.counts[node.id] ?? 0) == 0 {
                    noVideos
                }
            }
        }
    }

    private var noVideos: some View {
        if filters != LibraryFilters() {
            return EmptyRow(title: "Нет видео с такими фильтрами", description: "Сбросьте фильтры, чтобы увидеть все доступные видео.")
        }
        return EmptyRow(title: "Здесь пока нет видео", description: role == .coach
                        ? "Нажмите плюс, чтобы добавить материал в этот раздел."
                        : "Видео появятся, когда тренер откроет к ним доступ.")
    }

    private func categoryList(_ nodes: [MaterialCategoryNode], title: String? = nil) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if let title { SportSectionHeader(title) }
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(nodes) { node in
                    let count = store.counts[node.id] ?? 0
                    NavigationLink(value: LibraryRoute.location(.category(node))) {
                        HStack(alignment: .center, spacing: 12) {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(node.title).font(.headline)
                                if !node.children.isEmpty {
                                    Text(node.children.prefix(3).map(\.title).joined(separator: ", "))
                                        .font(.subheadline)
                                        .foregroundStyle(TrainingStyle.secondaryText)
                                        .lineLimit(typeSize.isAccessibilitySize ? nil : 2)
                                }
                            }
                            Spacer(minLength: 4)
                            countAndChevron(count)
                        }
                        .padding(.vertical, 11)
                        .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(node.title)
                    .accessibilityValue("\(count) видео")
                    if node.id != nodes.last?.id { Divider() }
                }
            }
        }
    }

    private func countAndChevron(_ count: Int) -> some View {
        HStack(spacing: 10) {
            Text(String(count)).font(.subheadline.weight(.medium).monospacedDigit())
            Image(systemName: "chevron.right").font(.footnote.weight(.semibold))
        }
        .foregroundStyle(TrainingStyle.secondaryText)
        .accessibilityHidden(true)
    }

    private func videos(_ items: [TrainingMaterial], title: String?, catalog: MaterialCatalog) -> some View {
        LazyVStack(alignment: .leading, spacing: 14) {
            if let title { SportSectionHeader(title) }
            ForEach(items) { item in
                let featured = items.first?.id == item.id && query.trimmed.isEmpty
                let vertical = featured || typeSize.isAccessibilitySize
                let layout = vertical ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) :
                    AnyLayout(HStackLayout(alignment: .center, spacing: 12))
                layout {
                    Button { playing = item } label: {
                        MaterialVideoCover(url: supportedMaterialURL(item.url), compact: !vertical)
                            .frame(width: vertical ? nil : 90)
                            .overlay {
                                if role == .athlete && playing?.id == item.id {
                                    ProgressView().padding(8).background(TrainingStyle.surface, in: Circle())
                                        .accessibilityHidden(true)
                                }
                            }
                    }
                    .buttonStyle(.plain)
                    .disabled(supportedMaterialURL(item.url) == nil)
                    .accessibilityLabel("Смотреть видео: \(item.title)")
                    NavigationLink(value: LibraryRoute.material(item.id)) {
                        HStack(spacing: 6) {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(item.title).font(featured ? TrainingStyle.display(.title2) : .headline)
                                MaterialByline(item: item, catalog: catalog)
                            }
                            Spacer(minLength: 2)
                            Image(systemName: "chevron.right").font(.footnote.weight(.semibold))
                                .foregroundStyle(TrainingStyle.secondaryText).accessibilityHidden(true)
                        }
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                .contextMenu {
                    if role == .coach {
                        Button("Изменить материал", systemImage: "pencil") { editing = item }
                        Button("Удалить материал", systemImage: "trash", role: .destructive) { deleting = item }
                    }
                }
                if item.id != items.last?.id { Divider() }
            }
        }
    }

    private var filterMenu: some View {
        Menu {
            Picker("Источник", selection: $store.filters.provider) {
                Text("Все источники").tag(nil as LibraryProvider?)
                ForEach(LibraryProvider.allCases, id: \.self) { Text($0.rawValue).tag(Optional($0)) }
            }
            if role == .athlete && store.coaches.count > 1 {
                Picker("Тренер", selection: $store.filters.coachID) {
                    Text("Все тренеры").tag(nil as String?)
                    ForEach(store.coaches) { Text($0.coachName).tag(Optional($0.coachId)) }
                }
            }
            if role == .coach {
                Picker("Доступ", selection: $store.filters.audience) {
                    Text("Весь каталог").tag(LibraryAudience.all)
                    Text("Общие для команды").tag(LibraryAudience.wholeTeam)
                    ForEach(store.groups.items) { Text($0.name).tag(LibraryAudience.group($0.id)) }
                }
                if store.groups.error != nil {
                    Button("Повторить загрузку групп", systemImage: "arrow.clockwise") { Task { await reload() } }
                }
            }
            if filters != LibraryFilters() {
                Button("Сбросить фильтры", systemImage: "xmark.circle") { store.filters = LibraryFilters() }
            }
        } label: {
            Image(systemName: filters == LibraryFilters() ? "line.3.horizontal.decrease.circle" : "line.3.horizontal.decrease.circle.fill")
        }
        .accessibilityLabel("Фильтры материалов")
    }

    private var filterSummary: some View {
        var labels = [String]()
        if let provider = filters.provider { labels.append(provider.rawValue) }
        if let coach = store.coaches.first(where: { $0.coachId == filters.coachID }) { labels.append(coach.coachName) }
        switch filters.audience {
        case .all: break
        case .wholeTeam: labels.append("Общие для команды")
        case .group(let id): if let group = store.groups.items.first(where: { $0.id == id }) { labels.append(group.name) }
        }
        return Button {
            store.filters = LibraryFilters()
        } label: {
            Label(labels.joined(separator: " · "), systemImage: "xmark.circle.fill")
                .multilineTextAlignment(.leading)
        }
        .buttonStyle(TrainingTextButtonStyle())
        .accessibilityLabel("Сбросить фильтры")
        .accessibilityValue(labels.joined(separator: ", "))
    }
}

extension MaterialCatalog {
    func displayName(for category: String) -> String {
        let path = path(for: category).filter(\.isSelectable).map(\.title)
        return path.isEmpty ? category : path.joined(separator: " › ")
    }
}

enum MaterialAccess {
    case available(TrainingMaterial), unavailable, failure(String), cancelled
}

/// Every route to the external player verifies the athlete's current server-side
/// visibility. Starting a new request or leaving the page cancels the old launch.
struct MaterialPlayback: ViewModifier {
    @Environment(\.scenePhase) private var scenePhase
    @Binding var request: TrainingMaterial?
    let role: Role
    let verify: (String) async -> MaterialAccess
    @State private var video: TrainingMaterial?
    @State private var issue: String?

    func body(content: Content) -> some View {
        content
            .task(id: request?.id) {
                guard let request, scenePhase == .active else { return }
                let result = role == .athlete ? await verify(request.id) : .available(request)
                guard !Task.isCancelled, self.request?.id == request.id, scenePhase == .active else { return }
                switch result {
                case .available(let current):
                    if supportedMaterialURL(current.url) != nil { video = current }
                    else { issue = "Ссылка недоступна." }
                case .unavailable: issue = "У вашего аккаунта больше нет доступа к этому материалу."
                case .failure(let message): issue = message
                case .cancelled: break
                }
                self.request = nil
            }
            .sheet(item: $video) { material in
                if let url = supportedMaterialURL(material.url) { MaterialSafariView(url: url).ignoresSafeArea() }
            }
            .alert("Не удалось открыть видео", isPresented: Binding(
                get: { issue != nil }, set: { if !$0 { issue = nil } }
            )) { Button("Готово", role: .cancel) {} } message: { Text(issue ?? "") }
            .onDisappear { request = nil }
            .onChange(of: scenePhase) { _, phase in
                if phase == .background && role == .athlete { request = nil; video = nil }
            }
    }
}
