import BorcuhaCore
import SwiftUI

enum MaterialCategoryChoice: Equatable {
    case none, category(String), legacy(String)

    init(material: TrainingMaterial) {
        if let id = material.categoryId { self = .category(id) }
        else if material.category.isEmpty || material.category == "Без категории" { self = .none }
        else { self = .legacy(material.category) }
    }

    func title(in categories: [MaterialCategory], fallback: String? = nil) -> String {
        switch self {
        case .none: return "Без категории"
        case .legacy(let label): return label
        case .category(let id):
            guard let item = categories.first(where: { $0.id == id }) else { return fallback ?? "Выбранная категория" }
            if let parent = categories.first(where: { $0.id == item.parentId }) { return "\(parent.name) › \(item.name)" }
            return item.name
        }
    }
}

private func categorySiblings(in categories: [MaterialCategory], parent: String?) -> [MaterialCategory] {
    categories.filter { $0.parentId == parent }.sorted { ($0.position, $0.id) < ($1.position, $1.id) }
}

struct MaterialCategoryPickerView: View {
    @Environment(\.dismiss) private var dismiss
    let source: RemoteList<MaterialCategory>
    let selected: MaterialCategoryChoice
    let reload: () async -> Void
    let choose: (MaterialCategoryChoice) -> Void
    @State private var draft: CategoryNameDraft?
    @State private var createdChoice: MaterialCategoryChoice?

    var body: some View {
        NavigationStack {
            level(parent: nil)
                .navigationDestination(for: String.self) { id in
                    if let category = source.items.first(where: { $0.id == id }) { level(parent: category) }
                }
        }
        .sheet(item: $draft, onDismiss: {
            if let createdChoice { choose(createdChoice); dismiss() }
        }) { item in
            CategoryNameEditor(draft: item) { created in
                await reload()
                createdChoice = .category(created.id)
            }
        }
        .presentationDragIndicator(.visible)
    }

    private func level(parent: MaterialCategory?) -> some View {
        List {
            if parent == nil {
                option("Без категории", .none)
                if case .legacy(let label) = selected { option(label, selected) }
            } else if let parent { option("Выбрать «\(parent.name)»", .category(parent.id)) }
            Section {
                ForEach(categorySiblings(in: source.items, parent: parent?.id)) { item in
                    if source.items.contains(where: { $0.parentId == item.id }) {
                        NavigationLink(value: item.id) { Text(item.name).frame(minHeight: 44) }
                    } else { option(item.name, .category(item.id)) }
                }
                if source.loading { ProgressView("Загрузка категорий…") }
                if let error = source.error { ProblemRow(message: error) { Task { await reload() } } }
            }
            Section {
                Button(parent == nil ? "Новая категория" : "Новая подкатегория", systemImage: "plus") {
                    draft = CategoryNameDraft(category: nil, parentID: parent?.id)
                }
                .frame(minHeight: 44)
            }
        }
        .navigationTitle(parent?.name ?? "Категория материала")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if parent == nil {
                ToolbarItem(placement: .cancellationAction) { Button("Отмена") { dismiss() } }
            }
        }
    }

    private func option(_ title: String, _ value: MaterialCategoryChoice) -> some View {
        Button {
            choose(value)
            dismiss()
        } label: {
            HStack {
                Text(title).foregroundStyle(.primary)
                Spacer(minLength: 8)
                if selected == value { Image(systemName: "checkmark").accessibilityHidden(true) }
            }
            .frame(minHeight: 44).contentShape(Rectangle())
        }
        .accessibilityAddTraits(selected == value ? .isSelected : [])
    }
}

struct MaterialCategoryManager: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var source = RemoteList<MaterialCategory>()
    let didChange: () async -> Void

    var body: some View {
        NavigationStack {
            CategoryManagementLevel(parent: nil, source: source, reload: load, changed: changed)
                .navigationDestination(for: String.self) { id in
                    if let parent = source.items.first(where: { $0.id == id }) {
                        CategoryManagementLevel(parent: parent, source: source, reload: load, changed: changed)
                    } else { ContentUnavailableView("Категория удалена", systemImage: "folder") }
                }
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Закрыть") { dismiss() } }
                }
        }
        .task { await load() }
    }

    private func load() async { await source.load { try await model.requireClient().materialCategories(role: .coach) } }
    private func changed() async {
        async let local: Void = load()
        await didChange()
        await local
    }
}

private struct CategoryManagementLevel: View {
    @Environment(AppModel.self) private var model
    @State private var action = ActionState()
    @State private var draft: CategoryNameDraft?
    @State private var deleting: MaterialCategory?
    @State private var ordering = false
    let parent: MaterialCategory?
    let source: RemoteList<MaterialCategory>
    let reload: () async -> Void
    let changed: () async -> Void
    private var siblings: [MaterialCategory] { categorySiblings(in: source.items, parent: parent?.id) }

    var body: some View {
        List {
            if let error = source.error { ProblemRow(message: error) { Task { await reload() } } }
            if let error = action.error { ProblemRow(message: error) }
            if source.loading && !source.loaded { ProgressView("Загрузка категорий…") }
            Section {
                Button(parent == nil ? "Добавить категорию" : "Добавить подкатегорию", systemImage: "folder.badge.plus") {
                    draft = CategoryNameDraft(category: nil, parentID: parent?.id)
                }
                .frame(minHeight: 44).accessibilityIdentifier("materials.addCategory")
            }
            Section {
                ForEach(siblings) { item in
                    HStack(spacing: 8) {
                        if parent == nil && !ordering {
                            NavigationLink(value: item.id) { rowLabel(item) }
                        } else { rowLabel(item) }
                        if !ordering { actions(for: item) }
                    }
                }
                .onMove { indexes, destination in move(indexes, to: destination) }
            }
        }
        .environment(\.editMode, .constant(ordering ? .active : .inactive))
        .navigationTitle(parent?.name ?? "Настроить категории")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if siblings.count > 1 || ordering {
                ToolbarItem(placement: .primaryAction) {
                    Button(ordering ? "Готово" : "Порядок") { ordering.toggle() }
                }
            }
        }
        .disabled(action.busy)
        .sheet(item: $draft) { item in CategoryNameEditor(draft: item) { _ in await changed() } }
        .confirmationDialog("Удалить категорию?", isPresented: Binding(
            get: { deleting != nil }, set: { if !$0 { deleting = nil } }
        ), titleVisibility: .visible, presenting: deleting) { item in
            Button("Удалить «\(item.name)»", role: .destructive) {
                Task { await action.run {
                    try await model.requireClient().deleteMaterialCategory(id: item.id)
                    await changed()
                } }
            }
            Button("Отмена", role: .cancel) {}
        } message: { _ in
            if let parent {
                Text("Видео из подкатегории перейдут в «\(parent.name)». У групп сохранится доступ.")
            } else {
                Text("Категория и её подкатегории будут удалены. Их видео перейдут в «Без категории» и сохранятся в отработках с прежним доступом.")
            }
        }
    }

    private func rowLabel(_ item: MaterialCategory) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(item.name).font(.body.weight(.medium))
            if parent == nil {
                let names = categorySiblings(in: source.items, parent: item.id).map(\.name)
                Text(names.isEmpty ? "Подкатегории" : names.joined(separator: ", "))
                    .lineLimit(2).font(.subheadline).foregroundStyle(TrainingStyle.secondaryText)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
    }

    private func actions(for item: MaterialCategory) -> some View {
        Menu {
            Button("Переименовать", systemImage: "pencil") { draft = CategoryNameDraft(category: item, parentID: item.parentId) }
            if parent == nil {
                Button("Добавить подкатегорию", systemImage: "folder.badge.plus") { draft = CategoryNameDraft(category: nil, parentID: item.id) }
            }
            if let index = siblings.firstIndex(where: { $0.id == item.id }) {
                if index > 0 { Button("Переместить выше", systemImage: "arrow.up") { move(IndexSet(integer: index), to: index - 1) } }
                if index + 1 < siblings.count { Button("Переместить ниже", systemImage: "arrow.down") { move(IndexSet(integer: index), to: index + 2) } }
            }
            Button("Удалить", systemImage: "trash", role: .destructive) { deleting = item }
        } label: {
            Image(systemName: "ellipsis.circle").frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .accessibilityLabel("Действия с категорией \(item.name)")
    }

    private func move(_ indexes: IndexSet, to destination: Int) {
        var ids = siblings.map(\.id)
        ids.move(fromOffsets: indexes, toOffset: destination)
        Task { await action.run {
            try await model.requireClient().reorderMaterialCategories(.init(parentId: parent?.id, categoryIds: ids))
            await changed()
        } }
    }
}

private struct CategoryNameDraft: Identifiable {
    let id = UUID()
    let category: MaterialCategory?
    let parentID: String?
    var title: String {
        if category != nil { return "Переименовать" }
        return parentID == nil ? "Новая категория" : "Новая подкатегория"
    }
}

private struct CategoryNameEditor: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @FocusState private var focused: Bool
    @State private var name: String
    @State private var action = ActionState()
    let draft: CategoryNameDraft
    let didSave: (MaterialCategory) async -> Void

    init(draft: CategoryNameDraft, didSave: @escaping (MaterialCategory) async -> Void) {
        self.draft = draft
        self.didSave = didSave
        _name = State(initialValue: draft.category?.name ?? "")
    }

    private var valid: Bool { !name.trimmed.isEmpty && name.trimmed.utf16.count <= 160 }

    var body: some View {
        EditSheet(title: draft.title, action: action) {
            Section("Название") {
                TextField("Название категории", text: $name).focused($focused).submitLabel(.done)
                    .frame(minHeight: 44).onSubmit { if valid { Task { await action.run(save) } } }
                if name.trimmed.utf16.count > 160 { Text("До 160 символов.").foregroundStyle(TrainingStyle.secondaryText) }
            }
            if let error = action.error { ProblemRow(message: error) }
            MutationButton(title: "Сохранить", state: action, disabled: !valid, operation: save)
        }
        .onAppear { focused = true }
    }

    private func save() async throws {
        let client = try model.requireClient()
        let result: MaterialCategory
        if let category = draft.category {
            result = try await client.updateMaterialCategory(id: category.id, .init(name: name.trimmed))
        } else {
            result = try await client.createMaterialCategory(.init(name: name.trimmed, parentId: draft.parentID))
        }
        await didSave(result)
        dismiss()
    }
}
