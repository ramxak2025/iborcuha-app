import Foundation

public struct MaterialCategoryNode: Identifiable, Hashable, Sendable {
    public let id: String
    public let title: String
    public let children: [MaterialCategoryNode]
    public let storageValue: String?
    public let categoryId: String?
    public let coachId: String?
    public let coachName: String?
    public var isSelectable: Bool { storageValue != nil }

    fileprivate init(
        id: String, title: String, children: [Self] = [], storageValue: String? = nil,
        categoryId: String? = nil, coachId: String? = nil, coachName: String? = nil
    ) {
        self.id = id
        self.title = title
        self.children = children
        self.storageValue = storageValue
        self.categoryId = categoryId
        self.coachId = coachId
        self.coachName = coachName
    }

    public static func == (lhs: Self, rhs: Self) -> Bool { lhs.id == rhs.id }

    public func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

public struct MaterialCatalog: Sendable {
    public let roots: [MaterialCategoryNode]

    private let pathsByID: [String: [MaterialCategoryNode]]
    private let legacyIDsByValue: [String: String]
    private let usesStandardCategories: Bool
    private let materialsByID: [String: IndexedMaterial]

    private struct IndexedMaterial: Sendable {
        let categoryIDs: [String]
        let searchText: String
    }

    /// Pass both lists returned for the signed-in account and role.
    public init(materials: [TrainingMaterial], categories: [MaterialCategory]) {
        usesStandardCategories = false
        var records: [String: MaterialCategory] = [:]
        for category in categories where records[category.id] == nil {
            records[category.id] = category
        }
        let grouped = Dictionary(grouping: records.values, by: \.parentId)
        let persistentRoots = grouped[nil, default: []].map { category in
            let children = grouped[category.id, default: []]
                .filter { $0.coachId == category.coachId }
                .sorted(by: Self.categoryPrecedes)
                .map { Self.node(from: $0, storageValue: "\(category.name) / \($0.name)") }
            return Self.node(from: category, children: children, storageValue: category.name)
        }

        let persistentPaths = Self.paths(in: persistentRoots)
        var legacyNodes: [String: MaterialCategoryNode] = [:]
        var categoryByMaterial: [String: String] = [:]
        for material in materials {
            if let id = material.categoryId, persistentPaths[id]?.last?.coachId == material.coachId {
                categoryByMaterial[material.id] = id
                continue
            }
            let label = material.category.trimmingCharacters(in: .whitespacesAndNewlines)
            let title = label.isEmpty ? "Без категории" : label
            let id = "legacy:\(material.coachId.count):\(material.coachId):\(title)"
            legacyNodes[id] = MaterialCategoryNode(
                id: id, title: title, storageValue: material.category, coachId: material.coachId, coachName: material.coachName
            )
            categoryByMaterial[material.id] = id
        }

        roots = (persistentRoots + Array(legacyNodes.values)).sorted { lhs, rhs in
            if lhs.coachId != rhs.coachId {
                let coachOrder = Self.compare(lhs.coachName ?? "", rhs.coachName ?? "")
                if coachOrder != .orderedSame { return coachOrder == .orderedAscending }
                return (lhs.coachId ?? "") < (rhs.coachId ?? "")
            }
            switch (records[lhs.id], records[rhs.id]) {
            case let (left?, right?): return Self.categoryPrecedes(left, right)
            case (_?, nil): return true
            case (nil, _?): return false
            case (nil, nil):
                let titleOrder = Self.compare(lhs.title, rhs.title)
                return titleOrder == .orderedSame ? lhs.id < rhs.id : titleOrder == .orderedAscending
            }
        }
        let paths = Self.paths(in: roots)
        pathsByID = paths
        let legacyByValue = Dictionary(grouping: legacyNodes.values, by: \.storageValue)
        legacyIDsByValue = legacyByValue.reduce(into: [:]) { values, entry in
            if let value = entry.key, entry.value.count == 1 { values[value] = entry.value.first?.id }
        }
        materialsByID = Self.index(materials, paths: paths) { categoryByMaterial[$0.id] }
    }

    public init(materials: [TrainingMaterial]) {
        usesStandardCategories = true
        var categoryIDs: [String: String] = [:]
        var customValues: [String] = []
        for value in Set(materials.map(\.category)) {
            if let id = Self.knownCategoryIDs[Self.normalized(value)] {
                categoryIDs[value] = id
            } else {
                categoryIDs[value] = Self.customID(value)
                customValues.append(value)
            }
        }
        legacyIDsByValue = categoryIDs
        let custom = customValues
            .sorted {
                let comparison = $0.compare($1, options: [.caseInsensitive, .numeric], locale: Self.locale)
                return comparison == .orderedSame ? $0 < $1 : comparison == .orderedAscending
            }
            .map { value in
                let display = value.trimmingCharacters(in: .whitespacesAndNewlines)
                return MaterialCategoryNode(
                    id: Self.customID(value), title: display.isEmpty ? "Без категории" : display,
                    children: [], storageValue: value
                )
            }
        roots = custom.isEmpty ? Self.standardRoots : Self.standardRoots + [
            MaterialCategoryNode(id: "other", title: "Другие категории", children: custom, storageValue: nil),
        ]
        let paths = Self.paths(in: roots)
        pathsByID = paths

        materialsByID = Self.index(materials, paths: paths) { categoryIDs[$0.category] }
    }

    public func path(for category: String) -> [MaterialCategoryNode] {
        let standardID = usesStandardCategories ? Self.knownCategoryIDs[Self.normalized(category)] : nil
        let id = legacyIDsByValue[category] ?? standardID
        return id.flatMap { pathsByID[$0] } ?? []
    }

    public func path(for material: TrainingMaterial) -> [MaterialCategoryNode] {
        guard let id = materialsByID[material.id]?.categoryIDs.last else { return [] }
        return pathsByID[id] ?? []
    }

    public func path(for node: MaterialCategoryNode) -> [MaterialCategoryNode] {
        pathsByID[node.id] ?? []
    }

    public func node(id: String) -> MaterialCategoryNode? { pathsByID[id]?.last }

    public func matches(
        _ material: TrainingMaterial, category: MaterialCategoryNode? = nil, query: String = ""
    ) -> Bool {
        matches(id: material.id, categoryID: category?.id, terms: Self.normalized(query).split(separator: " "))
    }

    public func matching(
        _ materials: [TrainingMaterial], category: MaterialCategoryNode? = nil, query: String = ""
    ) -> [TrainingMaterial] {
        let terms = Self.normalized(query).split(separator: " ")
        return materials.filter { matches(id: $0.id, categoryID: category?.id, terms: terms) }
    }

    public func counts(for materials: [TrainingMaterial]) -> [String: Int] {
        var counts: [String: Int] = [:]
        for id in Set(materials.map(\.id)) {
            guard let indexed = materialsByID[id] else { continue }
            for id in indexed.categoryIDs { counts[id, default: 0] += 1 }
        }
        return counts
    }

    private func matches(id: String, categoryID: String?, terms: [Substring]) -> Bool {
        guard let material = materialsByID[id] else { return false }
        if let categoryID, !material.categoryIDs.contains(categoryID) { return false }
        return terms.allSatisfy { material.searchText.contains($0) }
    }

    private static let locale = Locale(identifier: "ru_RU")

    private static func compare(_ lhs: String, _ rhs: String) -> ComparisonResult {
        lhs.compare(rhs, options: [.caseInsensitive, .numeric], locale: locale)
    }

    private static func categoryPrecedes(_ lhs: MaterialCategory, _ rhs: MaterialCategory) -> Bool {
        if lhs.position != rhs.position { return lhs.position < rhs.position }
        let nameOrder = compare(lhs.name, rhs.name)
        return nameOrder == .orderedSame ? lhs.id < rhs.id : nameOrder == .orderedAscending
    }

    private static func node(
        from category: MaterialCategory, children: [MaterialCategoryNode] = [], storageValue: String
    ) -> MaterialCategoryNode {
        MaterialCategoryNode(id: category.id, title: category.name, children: children, storageValue: storageValue,
                             categoryId: category.id, coachId: category.coachId, coachName: category.coachName)
    }

    private static func index(
        _ materials: [TrainingMaterial], paths: [String: [MaterialCategoryNode]], categoryID: (TrainingMaterial) -> String?
    ) -> [String: IndexedMaterial] {
        var index: [String: IndexedMaterial] = [:]
        for material in materials {
            let path = categoryID(material).flatMap { paths[$0] } ?? []
            let fields = [material.title, material.coachName, material.category] + path.map(\.title)
            index[material.id] = IndexedMaterial(categoryIDs: path.map(\.id),
                                                  searchText: fields.map(Self.normalized).joined(separator: " "))
        }
        return index
    }

    private static func normalized(_ value: String) -> String {
        value.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: locale)
            .split(whereSeparator: { !$0.isLetter && !$0.isNumber })
            .joined(separator: " ")
    }

    private static func customID(_ value: String) -> String { "custom:\(value)" }

    private static func paths(in nodes: [MaterialCategoryNode]) -> [String: [MaterialCategoryNode]] {
        var result: [String: [MaterialCategoryNode]] = [:]
        func visit(_ node: MaterialCategoryNode, parents: [MaterialCategoryNode]) {
            let path = parents + [node]
            result[node.id] = path
            for child in node.children { visit(child, parents: path) }
        }
        for node in nodes { visit(node, parents: []) }
        return result
    }

    private static func root(
        _ id: String, _ title: String, children: [(String, String)] = []
    ) -> MaterialCategoryNode {
        MaterialCategoryNode(id: id, title: title, children: children.map { childID, childTitle in
            MaterialCategoryNode(id: childID, title: childTitle, children: [], storageValue: "\(title) / \(childTitle)")
        }, storageValue: title)
    }

    private static let standardRoots: [MaterialCategoryNode] = [
        root("standing", "Стойка", children: [
            ("throws", "Броски"), ("takedowns", "Проходы в ноги"), ("standing-defense", "Защита в стойке"),
        ]),
        root("guard", "Гард", children: [
            ("guard-passes", "Проходы гарда"), ("bottom-game", "Игра снизу"),
        ]),
        root("positions", "Позиции", children: [
            ("control", "Удержания"), ("escapes", "Выходы из удержаний"), ("transitions", "Переходы"),
        ]),
        root("submissions", "Болевые", children: [
            ("arm-locks", "На руки"), ("leg-locks", "На ноги"),
        ]),
        root("chokes", "Удушающие"),
        root("technique", "Техника"),
        root("conditioning", "Физподготовка"),
        root("analysis", "Разборы"),
    ]

    private static let knownCategoryIDs: [String: String] = {
        let aliases: [String: [String]] = [
            "guard-passes": ["Проход гарда", "Пасс гарда", "Пассы гарда", "Гард / Проходы"],
            "bottom-game": ["Работа снизу", "Гард / Работа снизу"],
            "takedowns": ["Проход в ноги", "Стойка / Проход в ноги"],
            "submissions": ["Болевой", "Болевой приём", "Болевые приёмы"],
            "arm-locks": ["Болевые на руки", "Болевые приёмы на руки"],
            "leg-locks": ["Болевые на ноги", "Болевые приёмы на ноги"],
            "chokes": ["Удушающий", "Удушающий приём", "Удушающие приёмы"],
            "conditioning": ["ОФП", "Физическая подготовка", "Физ. подготовка"],
        ]
        var result: [String: String] = [:]
        for path in paths(in: standardRoots).values {
            guard let node = path.last, let storageValue = node.storageValue else { continue }
            for name in [node.title, storageValue] + aliases[node.id, default: []] {
                result[normalized(name)] = node.id
            }
        }
        return result
    }()
}
