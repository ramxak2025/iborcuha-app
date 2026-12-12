import BorcuhaCore
import SwiftUI

private struct LibraryFilters: Equatable {
    enum Source: String, CaseIterable { case all = "Все источники", youtube = "YouTube", vk = "VK Видео" }
    enum Order: String, CaseIterable { case newest = "Сначала новые", oldest = "Сначала ранние", name = "По названию" }
    enum Audience: Hashable { case all, wholeTeam, group(String) }
    var source = Source.all
    var order = Order.newest
    var coachID: String?
    var audience = Audience.all
    var hasFilters: Bool { source != .all || coachID != nil || audience != .all }

    mutating func clearFilters() {
        self = LibraryFilters(order: order)
    }

    func includes(_ item: TrainingMaterial, groups: [TrainingGroup]) -> Bool {
        if let coachID, coachID != item.coachId { return false }
        if source != .all {
            guard let provider = MaterialVideoLink(item.url)?.provider,
                  (source == .youtube && provider == .youtube) || (source == .vk && provider == .vk) else { return false }
        }
        switch audience {
        case .all: return true
        case .wholeTeam: return item.groupIds.isEmpty
        case .group(let id):
            return groups.contains { $0.id == id && $0.coachId == item.coachId } && (item.groupIds.isEmpty || item.groupIds.contains(id))
        }
    }
}

@MainActor @Observable
private final class MaterialLibraryData {
    private(set) var records: [TrainingMaterial] = []
    private(set) var catalog = MaterialCatalog(materials: [], categories: [])
    private(set) var ready = false
    private(set) var error: String?
    let groups = RemoteList<TrainingGroup>()
    private var revision = UUID()

    func reset() {
        revision = UUID()
        records = []
        catalog = MaterialCatalog(materials: [], categories: [])
        ready = false
        error = nil
    }

    func load(model: AppModel, role: Role) async {
        guard role == model.role, let owner = model.account?.id else { reset(); return }
        let token = UUID()
        revision = token
        error = nil
        async let groupWork = groups.load { try await model.requireClient().groups(role: role) }
        do {
            let client = try model.requireClient()
            async let videoWork = client.materials(role: role)
            async let categoryWork = client.materialCategories(role: role)
            let (videos, categories) = try await (videoWork, categoryWork)
            guard !Task.isCancelled, revision == token, owner == model.account?.id, role == model.role else { return }
            records = videos
            catalog = MaterialCatalog(materials: videos, categories: categories)
            ready = true
        } catch {
            guard !Task.isCancelled, revision == token, owner == model.account?.id, role == model.role else { return }
            reset()
            self.error = readableError(error)
        }
        _ = await groupWork
    }
}

struct MaterialsScreen: View {
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var data = MaterialLibraryData()
    @State private var filters = LibraryFilters()
    @State private var categoryID: String?
    @State private var query = ""
    @State private var drawer = false
    @State private var adding = false
    @State private var editing: TrainingMaterial?
    @State private var deleting: TrainingMaterial?
    @State private var action = ActionState()
    @FocusState private var searching: Bool
    @AccessibilityFocusState private var menuFocused: Bool
    let role: Role

    private var category: MaterialCategoryNode? { categoryID.flatMap { data.catalog.node(id: $0) } }
    private var candidates: [TrainingMaterial] {
        data.records.filter { filters.includes($0, groups: data.groups.items) }
    }
    private var results: [TrainingMaterial] {
        let items = data.catalog.matching(candidates, category: category, query: query)
        switch filters.order {
        case .newest: return items
        case .oldest: return Array(items.reversed())
        case .name: return items.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        }
    }
    private var selectedGroupID: String? {
        if case .group(let id) = filters.audience { return id }
        return nil
    }
    private var initialCategory: MaterialCategoryChoice {
        if let id = category?.categoryId { return .category(id) }
        if let label = category?.storageValue, label != "Без категории" { return .legacy(label) }
        return .none
    }

    var body: some View {
        SportPage {
            let controls = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .trailing, spacing: 2)) : AnyLayout(HStackLayout(spacing: 10))
            controls {
                searchField
                categoriesButton
            }
            if let error = action.error { ProblemRow(message: error) }
            if let error = data.error { ProblemRow(message: error) { Task { await load() } } }
            else if !data.ready { ProgressView("Загрузка материалов…") }
            else { videoList }
        }
        .navigationTitle("Материалы").navigationBarTitleDisplayMode(.inline)
        .toolbar(.hidden, for: .navigationBar)
        .scrollDismissesKeyboard(.interactively)
        .fullScreenCover(isPresented: $drawer, onDismiss: { menuFocused = true }) {
            MaterialCategoryDrawer(role: role, data: data, selection: $categoryID, filters: $filters, reload: load) {
                var transaction = Transaction(); transaction.disablesAnimations = true
                withTransaction(transaction) { drawer = false }
            }
            .presentationBackground(.clear)
        }
        .sheet(isPresented: $adding) {
            MaterialEditSheet(initialCategory: initialCategory, initialGroupID: selectedGroupID) { _ in await load() }
        }
        .sheet(item: $editing) { item in MaterialEditSheet(material: item) { _ in await load() } }
        .confirmationDialog("Удалить материал?", isPresented: Binding(
            get: { deleting != nil }, set: { if !$0 { deleting = nil } }
        ), titleVisibility: .visible, presenting: deleting) { item in
            Button("Удалить", role: .destructive) {
                Task { await action.run {
                    try await model.requireClient().deleteMaterial(id: item.id)
                    await load()
                } }
            }
            Button("Отмена", role: .cancel) {}
        } message: { item in Text(item.title) }
        .task(id: scenePhase) {
            if scenePhase == .active { await load() }
            if scenePhase == .background { data.reset() }
        }
        .refreshable { await load() }
    }

    private var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(TrainingStyle.secondaryText).accessibilityHidden(true)
            TextField("Поиск видео", text: $query).focused($searching).submitLabel(.search)
                .textInputAutocapitalization(.never).autocorrectionDisabled().accessibilityIdentifier("materials.search")
            if !query.isEmpty {
                Button { query = "" } label: { Image(systemName: "xmark.circle.fill").frame(minWidth: 44, minHeight: 44) }
                    .foregroundStyle(TrainingStyle.secondaryText).accessibilityLabel("Очистить поиск")
            }
        }
        .padding(.leading, 12).padding(.trailing, query.isEmpty ? 12 : 0)
        .frame(maxWidth: .infinity, minHeight: 46).background(TrainingStyle.surface, in: RoundedRectangle(cornerRadius: 12))
    }

    private var categoriesButton: some View {
        Button {
            searching = false
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) { drawer = true }
        } label: { Label("Категории", systemImage: "sidebar.right") }
        .buttonStyle(TrainingTextButtonStyle()).fixedSize(horizontal: !typeSize.isAccessibilitySize, vertical: false)
        .accessibilityIdentifier("materials.categories").accessibilityFocused($menuFocused)
    }

    private var addButton: some View {
        Button { adding = true } label: {
            Image(systemName: "plus").font(.body.weight(.semibold)).frame(width: 44, height: 44)
                .foregroundStyle(TrainingStyle.onPrimary).background(TrainingStyle.action, in: RoundedRectangle(cornerRadius: 12))
        }
        .buttonStyle(.plain).accessibilityLabel("Добавить материал").accessibilityIdentifier("material.add")
    }

    @ViewBuilder private var videoList: some View {
        let items = results
        VStack(alignment: .leading, spacing: 7) {
            if !data.records.isEmpty {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    SportSectionHeader(category?.title ?? (query.trimmed.isEmpty ? "Все видео" : "Результаты поиска"))
                    Text(String(items.count)).font(.subheadline.monospacedDigit()).foregroundStyle(TrainingStyle.secondaryText)
                        .accessibilityLabel("\(items.count) видео")
                    Spacer(minLength: 4)
                    if role == .coach { addButton }
                }
            }
            if category != nil || filters.hasFilters {
                Button("Сбросить фильтры", systemImage: "xmark.circle") { categoryID = nil; filters.clearFilters() }
                    .buttonStyle(TrainingTextButtonStyle())
            }
            if items.isEmpty {
                if data.records.isEmpty {
                    EmptyRow(title: "Пока нет материалов", description: role == .coach ? "Добавьте ссылку на YouTube или VK Видео и выберите группы с доступом." : "Здесь появятся видео от ваших тренеров.")
                    if role == .coach {
                        Button("Добавить материал", systemImage: "plus") { adding = true }
                            .buttonStyle(TrainingTextButtonStyle()).accessibilityIdentifier("material.add")
                    }
                } else if !query.trimmed.isEmpty {
                    EmptyRow(title: "Ничего не найдено", description: "Попробуйте другое название, категорию или имя тренера.")
                } else {
                    EmptyRow(title: "Здесь пока нет видео", description: role == .coach ? "Добавьте материал или выберите другую категорию." : "Посмотрите другие категории или измените фильтры.")
                }
            } else {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(items) { item in
                        videoRow(item)
                        if item.id != items.last?.id { Divider() }
                    }
                }
            }
        }
    }

    private func videoRow(_ item: TrainingMaterial) -> some View {
        let vertical = typeSize.isAccessibilitySize
        let layout = vertical ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout(spacing: 12))
        return layout {
            NavigationLink { MaterialPlayerScreen(materialID: item.id, role: role) } label: {
                MaterialVideoCover(url: supportedMaterialURL(item.url), compact: !vertical)
                    .frame(width: vertical ? nil : 96, alignment: .leading)
            }
            .buttonStyle(.plain).accessibilityLabel("Смотреть видео \(item.title)")
            .accessibilityIdentifier("material.play.\(item.id)")
            NavigationLink {
                MaterialDetailScreen(materialID: item.id, role: role, catalog: data.catalog, didChange: load)
            } label: {
                HStack(spacing: 6) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(item.title).font(.headline)
                        MaterialByline(item: item, catalog: data.catalog)
                    }
                    Spacer(minLength: 2)
                    Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(TrainingStyle.secondaryText).accessibilityHidden(true)
                }
                .frame(minHeight: 44).contentShape(Rectangle())
            }
            .buttonStyle(.plain).accessibilityIdentifier("material.detail.\(item.id)")
        }
        .padding(.vertical, 11)
        .contextMenu {
            if role == .coach {
                Button("Изменить материал", systemImage: "pencil") { editing = item }
                Button("Удалить материал", systemImage: "trash", role: .destructive) { deleting = item }
            }
        }
    }

    private func load() async {
        await data.load(model: model, role: role)
        guard data.ready else { return }
        if let categoryID, data.catalog.node(id: categoryID) == nil { self.categoryID = nil }
        if let coachID = filters.coachID, !data.records.contains(where: { $0.coachId == coachID }) { filters.coachID = nil }
        if case .group(let id) = filters.audience, data.groups.loaded, data.groups.error == nil,
           !data.groups.items.contains(where: { $0.id == id }) { filters.audience = .all }
    }
}

private struct MaterialCategoryDrawer: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dynamicTypeSize) private var typeSize
    @AccessibilityFocusState private var closeFocused: Bool
    @State private var visible = false
    @State private var closing = false
    @GestureState private var dragged: CGFloat = 0
    @State private var managing = false
    @State private var collapsed: Set<String> = []
    let role: Role
    let data: MaterialLibraryData
    @Binding var selection: String?
    @Binding var filters: LibraryFilters
    let reload: () async -> Void
    let dismiss: () -> Void

    private var motion: Animation { reduceMotion ? .easeOut(duration: 0.13) : .spring(response: 0.31, dampingFraction: 1) }
    private var filtered: [TrainingMaterial] { data.records.filter { filters.includes($0, groups: data.groups.items) } }
    private var coaches: [TrainingMaterial] {
        Dictionary(grouping: data.records, by: \.coachId).compactMap { $0.value.first }
            .sorted { ($0.coachName, $0.coachId) < ($1.coachName, $1.coachId) }
    }

    var body: some View {
        GeometryReader { proxy in
            let width = min(typeSize.isAccessibilitySize ? 450 : 365, max(260, proxy.size.width - (typeSize.isAccessibilitySize ? 16 : 30)))
            ZStack(alignment: .trailing) {
                Color.black.opacity(visible ? 0.31 * (1 - min(dragged / width, 1)) : 0)
                    .ignoresSafeArea().contentShape(Rectangle()).onTapGesture { close() }.accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 8) {
                        Text("Категории").font(TrainingStyle.display(.title)).accessibilityAddTraits(.isHeader)
                        Spacer(minLength: 2)
                        Button { close() } label: { Image(systemName: "xmark").font(.body.weight(.semibold)).frame(width: 44, height: 44).contentShape(Rectangle()) }
                            .accessibilityLabel("Закрыть категории").accessibilityIdentifier("materials.closeCategories")
                            .accessibilityFocused($closeFocused).keyboardShortcut(.cancelAction)
                    }
                    .padding(.horizontal, 16).padding(.top, 4)
                    ScrollView {
                        VStack(alignment: .leading, spacing: 18) {
                            categoryTree
                            Divider()
                            filterControls
                            if let error = data.error { ProblemRow(message: error) { Task { await reload() } } }
                            if let error = data.groups.error { ProblemRow(message: error) { Task { await reload() } } }
                        }
                        .padding(.horizontal, 16).padding(.vertical, 12)
                    }
                    if role == .coach {
                        Divider()
                        Button("Настроить категории", systemImage: "slider.horizontal.3") { managing = true }
                            .buttonStyle(TrainingTextButtonStyle()).padding(.horizontal, 16).padding(.vertical, 5)
                            .accessibilityIdentifier("materials.manageCategories")
                    }
                }
                .frame(width: width).frame(maxHeight: .infinity)
                .background(TrainingStyle.surface.ignoresSafeArea(edges: [.top, .bottom, .trailing]))
                .shadow(color: .black.opacity(0.13), radius: 12, x: -3)
                .offset(x: reduceMotion ? 0 : (visible ? dragged : width + 15))
                .opacity(reduceMotion && !visible ? 0 : 1)
                .simultaneousGesture(dismissGesture(width: width))
                .accessibilityElement(children: .contain).accessibilityAddTraits(.isModal)
                .accessibilityIdentifier("materials.categoryDrawer")
                .accessibilityAction(.escape) { close() }
            }
        }
        .task {
            await Task.yield()
            withAnimation(motion) { visible = true }
            closeFocused = true
        }
        .task(id: scenePhase) {
            if scenePhase == .active { await reload() }
            if scenePhase == .background { data.reset() }
        }
        .sheet(isPresented: $managing) { MaterialCategoryManager(didChange: reload) }
    }

    private var categoryTree: some View {
        let counts = data.catalog.counts(for: filtered)
        let roots = data.catalog.roots.filter { node in
            (filters.coachID == nil || node.coachId == filters.coachID) && ((counts[node.id] ?? 0) > 0 || (role == .coach && node.categoryId != nil))
        }
        let owners = roots.reduce(into: [String?]()) { if !$0.contains($1.coachId) { $0.append($1.coachId) } }
        return VStack(alignment: .leading, spacing: 4) {
            categoryButton(title: "Все видео", id: nil, count: filtered.count, symbol: "play.rectangle.on.rectangle")
            ForEach(owners, id: \.self) { owner in
                let owned = roots.filter { $0.coachId == owner }
                if coaches.count > 1, let name = owned.first?.coachName {
                    Text(name).font(.caption.weight(.semibold)).foregroundStyle(TrainingStyle.secondaryText)
                        .padding(.top, 12).accessibilityAddTraits(.isHeader)
                }
                ForEach(owned) { root in
                    let children = root.children.filter { (counts[$0.id] ?? 0) > 0 || (role == .coach && $0.categoryId != nil) }
                    HStack(spacing: 1) {
                        categoryButton(title: root.title, id: root.id, count: counts[root.id] ?? 0, symbol: "folder")
                        if !children.isEmpty {
                            Button {
                                if collapsed.contains(root.id) { collapsed.remove(root.id) } else { collapsed.insert(root.id) }
                            } label: {
                                Image(systemName: collapsed.contains(root.id) ? "chevron.down" : "chevron.up")
                                    .font(.caption.weight(.semibold)).frame(width: 44, height: 44).contentShape(Rectangle())
                            }
                            .accessibilityLabel("\(collapsed.contains(root.id) ? "Показать" : "Скрыть") подкатегории \(root.title)")
                        }
                    }
                    if !collapsed.contains(root.id) {
                        ForEach(children) { child in
                            categoryButton(title: child.title, id: child.id, count: counts[child.id] ?? 0, symbol: nil)
                                .padding(.leading, 22)
                        }
                    }
                }
            }
        }
    }

    private func categoryButton(title: String, id: String?, count: Int, symbol: String?) -> some View {
        let selected = selection == id
        return Button {
            selection = id
            close()
        } label: {
            HStack(spacing: 8) {
                if let symbol { Image(systemName: symbol).frame(width: 22).accessibilityHidden(true) }
                Text(title).multilineTextAlignment(.leading).font(.body.weight(selected ? .semibold : .regular))
                Spacer(minLength: 2)
                Text(String(count)).font(.subheadline.monospacedDigit()).foregroundStyle(TrainingStyle.secondaryText)
                if selected { Image(systemName: "checkmark").font(.footnote.weight(.semibold)).accessibilityHidden(true) }
            }
            .padding(.horizontal, 8).padding(.vertical, 4).frame(minHeight: 44).contentShape(Rectangle())
            .background(selected ? TrainingStyle.action.opacity(0.10) : .clear, in: RoundedRectangle(cornerRadius: 10))
        }
        .buttonStyle(.plain).foregroundStyle(selected ? TrainingStyle.action : .primary)
        .accessibilityLabel(title).accessibilityValue("\(count) видео").accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("materials.category.\(id ?? "all")")
    }

    private var filterControls: some View {
        VStack(alignment: .leading, spacing: 2) {
            if role == .athlete, coaches.count > 1 {
                Picker("Тренер", selection: $filters.coachID) {
                    Text("Все тренеры").tag(String?.none)
                    ForEach(coaches) { Text($0.coachName).tag(Optional($0.coachId)) }
                }
            }
            if !data.groups.items.isEmpty || role == .coach {
                Picker("Группа", selection: $filters.audience) {
                    Text("Все группы").tag(LibraryFilters.Audience.all)
                    Text("Общие для команды").tag(LibraryFilters.Audience.wholeTeam)
                    ForEach(data.groups.items.filter { filters.coachID == nil || $0.coachId == filters.coachID }) { group in
                        let name = coaches.count > 1 ? coaches.first { $0.coachId == group.coachId }?.coachName : nil
                        Text([group.name, name].compactMap { $0 }.joined(separator: " · ")).tag(LibraryFilters.Audience.group(group.id))
                    }
                }
            }
            Picker("Источник", selection: $filters.source) {
                ForEach(LibraryFilters.Source.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            Picker("Порядок", selection: $filters.order) {
                ForEach(LibraryFilters.Order.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            if filters.hasFilters {
                Button("Сбросить фильтры") { filters.clearFilters() }.buttonStyle(TrainingTextButtonStyle())
            }
        }
        .pickerStyle(.menu).controlSize(.large)
        .onChange(of: filters.coachID) { selection = nil; filters.audience = .all }
        .onChange(of: filters.audience) { selection = nil }
        .onChange(of: filters.source) { selection = nil }
    }

    private func dismissGesture(width: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 14, coordinateSpace: .global)
            .updating($dragged) { value, offset, _ in
                if value.translation.width > abs(value.translation.height) * 1.3 { offset = min(width, value.translation.width) }
            }
            .onEnded { value in
                if value.translation.width > abs(value.translation.height) * 1.3,
                   value.translation.width > width / 3 || value.predictedEndTranslation.width > width * 0.55 { close() }
            }
    }

    private func close() {
        guard !closing else { return }
        closing = true
        withAnimation(motion, completionCriteria: .logicallyComplete) { visible = false } completion: { dismiss() }
    }
}
