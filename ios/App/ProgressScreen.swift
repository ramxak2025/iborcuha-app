import BorcuhaCore
import SwiftUI

struct ProgressScreen: View {
    @Environment(AppModel.self) private var model
    @State private var entries = RemoteList<ProgressEntry>()
    @State private var selected: BorcuhaCore.ProgressKind = .weight
    @State private var add = false

    var body: some View {
        List {
            Section {
                Picker("Вид записей", selection: $selected) {
                    ForEach(BorcuhaCore.ProgressKind.allCases, id: \.self) { kind in Text(kind.title).tag(kind) }
                }
                .pickerStyle(.navigationLink)
                .frame(minHeight: 44)
                Button(selected.newTitle, systemImage: "plus") { add = true }.frame(minHeight: 44)
            }
            Section(selected.title) {
                if let error = entries.error { ProblemRow(message: error) { Task { await load() } } }
                if entries.loading && !entries.loaded { ProgressView("Загрузка прогресса…") }
                let visible = entries.items.filter { $0.kind == selected }
                if entries.loaded && visible.isEmpty && entries.error == nil {
                    EmptyRow(title: "Записей пока нет", description: selected.emptyDescription)
                }
                ForEach(visible, id: \.id) { entry in
                    NavigationLink {
                        ProgressDetailScreen(entry: entry, onDelete: load)
                    } label: { ProgressLabel(entry: entry) }
                }
            }
        }
        .navigationTitle("Прогресс")
        .sheet(isPresented: $add) { ProgressEditSheet(kind: selected, onSave: load) }
        .task { await load() }
        .refreshable { await load() }
    }

    private func load() async { await entries.load { try await model.requireClient().progress() } }
}

private struct ProgressLabel: View {
    let entry: ProgressEntry

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            if entry.kind == .weight {
                Text("\(entry.value.replacingOccurrences(of: ".", with: ",")) кг")
                    .font(.headline)
                    .monospacedDigit()
            } else {
                Text(entry.value).font(.headline)
            }
            if let sport = entry.sport { Text(sport).foregroundStyle(.secondary) }
            Text(trainingDate(entry.occurredOn)).font(.subheadline).foregroundStyle(.secondary)
        }
        .padding(.vertical, 6)
        .frame(minHeight: 44, alignment: .leading)
    }
}

private struct ProgressDetailScreen: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(AppModel.self) private var model
    @State private var delete = false
    @State private var action = ActionState()
    let entry: ProgressEntry
    let onDelete: () async -> Void

    var body: some View {
        List {
            Section {
                ProgressLabel(entry: entry)
                if let note = entry.note.optionalValue { Text(note) }
            }
            Section {
                if let error = action.error { ProblemRow(message: error) }
                Button("Удалить запись", role: .destructive) { delete = true }.frame(minHeight: 44)
            }
        }
        .disabled(action.busy)
        .navigationTitle(entry.kind.title)
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog("Удалить запись?", isPresented: $delete, titleVisibility: .visible) {
            Button("Удалить", role: .destructive) {
                Task {
                    await action.run {
                        try await model.requireClient().deleteProgress(id: entry.id)
                        await onDelete()
                        dismiss()
                    }
                }
            }
        }
    }
}

private struct ProgressEditSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(AppModel.self) private var model
    @State private var value = ""
    @State private var sport = ""
    @State private var date = Date.now
    @State private var note = ""
    @State private var action = ActionState()
    let kind: BorcuhaCore.ProgressKind
    let onSave: () async -> Void

    private var valid: Bool {
        guard !value.trimmed.isEmpty else { return false }
        switch kind {
        case .weight:
            let normalized = value.trimmed.replacingOccurrences(of: ",", with: ".")
            guard normalized.range(of: #"^[0-9]{1,3}(\.[0-9]{1,2})?$"#, options: .regularExpression) != nil,
                  let number = Double(normalized) else { return false }
            return number > 0 && number <= 700
        case .rank: return !sport.trimmed.isEmpty
        case .achievement: return true
        }
    }

    var body: some View {
        EditSheet(title: kind.newTitle, action: action) {
            Section {
                TextField(kind.valueLabel, text: $value)
                    .keyboardType(kind == .weight ? .decimalPad : .default)
                    .frame(minHeight: 44)
                if kind != .weight {
                    TextField("Вид спорта", text: $sport).frame(minHeight: 44)
                }
                DatePicker("Дата", selection: $date, in: ...Date.now, displayedComponents: .date)
                    .environment(\.locale, Locale(identifier: "ru_RU"))
                TextField("Комментарий", text: $note, axis: .vertical).frame(minHeight: 44)
                if kind == .weight && !value.isEmpty && !valid {
                    Text("Укажите вес от 0,01 до 700 кг с точностью до двух знаков.")
                        .foregroundStyle(.secondary)
                }
            }
            if let error = action.error { ProblemRow(message: error) }
            MutationButton(title: "Сохранить запись", state: action, disabled: !valid) {
                _ = try await model.requireClient().createProgress(
                    ProgressCreate(kind: kind, value: value.trimmed, sport: sport.optionalValue,
                                   occurredOn: APIDate.dateOnly(date), note: note.trimmed)
                )
                await onSave()
                dismiss()
            }
        }
    }
}

private extension BorcuhaCore.ProgressKind {
    var title: String {
        switch self {
        case .weight: "Вес"
        case .rank: "Пояса и ранги"
        case .achievement: "Достижения"
        }
    }

    var newTitle: String {
        switch self {
        case .weight: "Записать вес"
        case .rank: "Добавить пояс или ранг"
        case .achievement: "Добавить достижение"
        }
    }

    var valueLabel: String {
        switch self {
        case .weight: "Вес, кг"
        case .rank: "Пояс или ранг"
        case .achievement: "Название достижения"
        }
    }

    var emptyDescription: String {
        switch self {
        case .weight: "Добавьте первое измерение веса."
        case .rank: "Запишите пояс или ранг по виду спорта."
        case .achievement: "Отметьте результат соревнования или личную цель."
        }
    }
}
