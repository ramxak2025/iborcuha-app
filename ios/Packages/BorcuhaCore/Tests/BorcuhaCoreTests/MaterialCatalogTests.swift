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

    private func material(id: String, category: String, title: String, coach: String = "Анна") -> TrainingMaterial {
        TrainingMaterial(id: id, coachId: "coach", coachName: coach, title: title,
                         url: "https://youtu.be/example", category: category, groupIds: [], createdAt: "")
    }
}
