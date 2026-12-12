import BorcuhaCore
import Testing

@Suite
struct MaterialCatalogTests {
    @Test
    func resolvesLegacyStringsAndRoundTripsReadableParentAndChildValues() throws {
        let catalog = MaterialCatalog(materials: [])
        let legacy = catalog.path(for: "  БОЛЕВЫЕ   ПРИЁМЫ на руки ")
        #expect(legacy.map(\.title) == ["Болевые", "На руки"])
        let parent = try #require(legacy.first)
        let child = try #require(legacy.last)
        #expect(parent.isSelectable)
        #expect(parent.storageValue == "Болевые")
        #expect(child.storageValue == "Болевые / На руки")
        #expect(catalog.path(for: "болевые — на руки") == legacy)
        #expect(catalog.path(for: try #require(child.storageValue)) == legacy)
        #expect(catalog.path(for: parent) == [parent])
        #expect(catalog.path(for: "Болевые / На ноги").map(\.title) == ["Болевые", "На ноги"])
        #expect(catalog.path(for: "Проход гарда").map(\.title) == ["Гард", "Проходы гарда"])
        #expect(catalog.path(for: "Техника").map(\.title) == ["Техника"])
        #expect(!catalog.roots.contains { $0.title == "Другие категории" })
    }

    @Test
    func filtersDescendantsAndSearchesMultipleNormalizedFields() throws {
        let direct = material(id: "1", category: "Болевые", title: "Основы")
        let child = material(id: "2", category: "Болевые на руки", title: "Контроль приёма", coach: "Пётр Соловьёв")
        let sibling = material(id: "3", category: "Болевые / На ноги", title: "Практика")
        let guardPass = material(id: "4", category: "Гард / Проходы гарда", title: "Тренировка")
        let catalog = MaterialCatalog(materials: [direct, child, sibling, guardPass])
        let parent = try #require(catalog.path(for: direct.category).last)
        let arms = try #require(catalog.path(for: child.category).last)
        #expect(catalog.matches(direct, category: parent))
        #expect(catalog.matches(child, category: parent))
        #expect(catalog.matches(sibling, category: parent))
        #expect(!catalog.matches(guardPass, category: parent))
        #expect(!catalog.matches(direct, category: arms))
        #expect(!catalog.matches(sibling, category: arms))
        #expect(catalog.matches(child, category: arms, query: "СОЛОВЬЕВ контроль БОЛЕВЫЕ руки"))
        #expect(!catalog.matches(child, query: "контроль неизвестно"))
        #expect(catalog.matches(guardPass, query: "проходы гарда"))
        let filtered = [guardPass, child, sibling, direct]
        #expect(catalog.matching(filtered, category: parent).map(\.id) == ["2", "3", "1"])
        #expect(catalog.matching(filtered, category: parent, query: "соловьев руки") == [child])
    }

    @Test
    func keepsArbitraryCategoriesOnlyForMaterialsInAuthorizedInput() throws {
        let visible = material(id: "1", category: "Вечерняя группа", title: "Подборка")
        let sameGroup = material(id: "2", category: visible.category, title: "Другой материал")
        let another = material(id: "3", category: "Группа / сборы", title: "Сборы")
        let restricted = material(id: "4", category: "Скрытая группа", title: "Скрытая подборка")
        let restrictedKnown = material(id: "5", category: "Гард", title: "Скрытый материал")
        let catalog = MaterialCatalog(materials: [visible, sameGroup, another])
        let other = try #require(catalog.roots.last)

        #expect(other.title == "Другие категории")
        #expect(!other.isSelectable)
        #expect(other.children.map(\.title) == ["Вечерняя группа", "Группа / сборы"])
        #expect(catalog.path(for: visible.category).last?.storageValue == visible.category)
        #expect(catalog.matches(visible, category: other))
        #expect(catalog.matches(sameGroup, category: other))
        #expect(catalog.matches(another, query: "сборы"))
        #expect(catalog.path(for: restricted.category).isEmpty)
        #expect(!catalog.matches(restricted))
        #expect(!catalog.matches(restrictedKnown, query: "гард"))
        let counts = catalog.counts(for: [visible, sameGroup, another, restricted, restrictedKnown])
        #expect(counts[other.id] == 3)
        #expect(counts[try #require(catalog.path(for: visible.category).last?.id)] == 2)
        #expect(counts[try #require(catalog.path(for: restrictedKnown.category).last?.id)] == nil)
    }

    @Test
    func keepsTrainerCategoriesDistinctAndOrdersSiblingsByPosition() throws {
        let primary = MaterialCategory(id: "guard", coachId: "anna", coachName: "Анна", name: "Гард", position: 0)
        let secondary = MaterialCategory(id: "standing", coachId: "anna", coachName: "Анна", name: "Стойка", position: 1)
        let passes = MaterialCategory(id: "passes", coachId: "anna", coachName: "Анна", name: "Проходы", parentId: "guard", position: 1)
        let sweeps = MaterialCategory(id: "sweeps", coachId: "anna", coachName: "Анна", name: "Свитпы", parentId: "guard", position: 0)
        let other = MaterialCategory(id: "other", coachId: "petr", coachName: "Пётр", name: "Гард", position: 0)
        let wrongParent = MaterialCategory(id: "wrong", coachId: "petr", coachName: "Пётр", name: "Скрытая", parentId: "guard", position: 2)
        let visible = material(id: "1", category: "Прошлое название", title: "Проход", coachId: "anna", categoryId: "passes")
        let another = material(id: "2", category: "Гард", title: "Подборка", coach: "Пётр", coachId: "petr", categoryId: "other")
        let restricted = material(id: "3", category: "Гард", title: "Проверка", coachId: "anna", categoryId: "guard")
        let catalog = MaterialCatalog(materials: [visible, another], categories: [wrongParent, other, secondary, passes, primary, sweeps])
        let root = try #require(catalog.node(id: "guard"))

        #expect(catalog.roots.map(\.id) == ["guard", "standing", "other"])
        #expect(root.children.map(\.id) == ["sweeps", "passes"])
        #expect(catalog.path(for: visible).map(\.id) == ["guard", "passes"])
        #expect(catalog.path(for: another).map(\.id) == ["other"])
        #expect(catalog.matching([visible, another, restricted], category: root) == [visible])
        #expect(catalog.matches(visible, query: "Анна Гард проходы"))
        #expect(catalog.counts(for: [visible, visible, restricted]) == ["guard": 1, "passes": 1])
        #expect(catalog.node(id: "wrong") == nil)
    }

    @Test
    func scopesLegacyLabelsAndDoesNotUseForeignCategoryIDs() throws {
        let primary = MaterialCategory(id: "annas-guard", coachId: "anna", coachName: "Анна", name: "Гард", position: 0)
        let legacy = material(id: "1", category: "Гард", title: "Урок", coachId: "anna")
        let another = material(id: "2", category: "Гард", title: "Урок", coach: "Пётр", coachId: "petr", categoryId: primary.id)
        let catalog = MaterialCatalog(materials: [legacy, another], categories: [primary])
        let first = try #require(catalog.path(for: legacy).last)
        let second = try #require(catalog.path(for: another).last)

        #expect(first.id != second.id)
        #expect(first.coachId == "anna")
        #expect(second.coachId == "petr")
        #expect(first.categoryId == nil)
        #expect(second.categoryId == nil)
        #expect(catalog.path(for: "Гард").isEmpty)
        #expect(catalog.counts(for: [legacy, another])[primary.id] == nil)
    }

    private func material(
        id: String, category: String, title: String, coach: String = "Анна", coachId: String = "coach", categoryId: String? = nil
    ) -> TrainingMaterial {
        TrainingMaterial(id: id, coachId: coachId, coachName: coach, title: title,
                         url: "https://youtu.be/M7lc1UVf-VE", category: category, categoryId: categoryId, groupIds: [], createdAt: "")
    }
}
