import BorcuhaCore
import SwiftUI

enum TrainingStyle {
    static let action = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 1, green: 0.41, blue: 0.39, alpha: 1)
            : UIColor(red: 0.73, green: 0.08, blue: 0.13, alpha: 1)
    })
    static let ink = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0.13, green: 0.14, blue: 0.16, alpha: 1)
            : UIColor(red: 0.08, green: 0.09, blue: 0.11, alpha: 1)
    })
    static let display = Font.system(.largeTitle, design: .default, weight: .black).width(.condensed)
}

struct ProblemRow: View {
    let message: String
    var retry: (() -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(message, systemImage: "exclamationmark.circle")
                .foregroundStyle(.secondary)
                .font(.subheadline)
            if let retry {
                Button("Повторить", action: retry)
                    .frame(minHeight: 44, alignment: .leading)
            }
        }
    }
}

struct EmptyRow: View {
    let title: String
    let description: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.headline)
            Text(description).foregroundStyle(.secondary)
        }
        .padding(.vertical, 8)
    }
}

@MainActor @Observable
final class ActionState {
    var busy = false
    var error: String?

    func run(_ operation: () async throws -> Void) async {
        guard !busy else { return }
        busy = true
        error = nil
        defer { busy = false }
        do { try await operation() }
        catch is CancellationError {}
        catch { self.error = readableError(error) }
    }
}

struct MutationButton: View {
    let title: String
    var state: ActionState
    var disabled = false
    let operation: () async throws -> Void

    var body: some View {
        Button {
            Task { await state.run(operation) }
        } label: {
            HStack {
                Text(title)
                Spacer(minLength: 0)
                if state.busy { ProgressView() }
            }
            .frame(minHeight: 44, alignment: .leading)
            .contentShape(Rectangle())
        }
        .disabled(disabled || state.busy)
    }
}

struct EditSheet<Content: View>: View {
    @Environment(\.dismiss) private var dismiss
    @State private var confirmClose = false
    let title: String
    var action: ActionState? = nil
    var uncertain = false
    @ViewBuilder let content: Content

    var body: some View {
        NavigationStack {
            Form { content }
                .navigationTitle(title)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Закрыть") {
                            if uncertain { confirmClose = true } else { dismiss() }
                        }
                        .disabled(action?.busy == true)
                    }
                }
        }
        .interactiveDismissDisabled(action?.busy == true || uncertain)
        .confirmationDialog("Закрыть форму?", isPresented: $confirmClose, titleVisibility: .visible) {
            Button("Закрыть форму", role: .destructive) { dismiss() }
        } message: {
            Text("Сервер мог сохранить запись. Проверьте раздел «Финансы», прежде чем вводить её заново.")
        }
    }
}

extension String {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
    var optionalValue: String? { trimmed.isEmpty ? nil : trimmed }
}

func trainingDate(_ value: String) -> String {
    let timeZone = TimeZone.current
    guard let date = APIDate.parse(value, timeZone: timeZone) else { return value }
    var format = Date.FormatStyle.dateTime.day().month(.wide).year().locale(Locale(identifier: "ru_RU"))
    format.timeZone = timeZone
    return date.formatted(format)
}

func trainingTime(_ value: String) -> String {
    APIDate.parse(value)?.formatted(.dateTime.hour().minute().locale(Locale(identifier: "ru_RU"))) ?? "—"
}

@MainActor @Observable
final class RemoteList<Item> {
    private(set) var items: [Item] = []
    private(set) var loading = false
    private(set) var loaded = false
    private(set) var error: String?
    private var generation = 0

    func load(_ operation: () async throws -> [Item]) async {
        generation += 1
        let request = generation
        loading = true
        error = nil
        defer { if request == generation { loading = false } }
        do {
            let result = try await operation()
            guard request == generation, !Task.isCancelled else { return }
            items = result
            loaded = true
        } catch is CancellationError {
        } catch {
            guard request == generation, !Task.isCancelled else { return }
            self.error = readableError(error)
        }
    }
}

struct RemoteRows<Item, Content: View>: View {
    let source: RemoteList<Item>
    var emptyTitle: String
    var emptyDescription: String
    let retry: () async -> Void
    @ViewBuilder let content: ([Item]) -> Content

    var body: some View {
        if let error = source.error {
            ProblemRow(message: error) { Task { await retry() } }
        }
        if source.loading && !source.loaded {
            ProgressView("Загрузка…")
        }
        if source.loaded && source.items.isEmpty && source.error == nil {
            EmptyRow(title: emptyTitle, description: emptyDescription)
        }
        if !source.items.isEmpty {
            content(source.items)
        }
    }
}

struct StatusText: View {
    let message: String

    var body: some View {
        Label(message, systemImage: "checkmark.circle")
            .font(.subheadline)
            .foregroundStyle(.secondary)
            .accessibilityAddTraits(.updatesFrequently)
    }
}
