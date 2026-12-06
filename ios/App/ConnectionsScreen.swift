import BorcuhaCore
import SwiftUI

struct ConnectionsScreen: View {
    @Environment(AppModel.self) private var model
    @State private var connections = RemoteList<CoachConnection>()
    @State private var action = ActionState()
    @State private var join = false
    @State private var disconnect: CoachConnection?

    var body: some View {
        List {
            if let error = action.error { ProblemRow(message: error) }
            RemoteRows(source: connections, emptyTitle: "Тренеры пока не подключены",
                       emptyDescription: "Введите код, который прислал тренер.", retry: load) { items in
                ForEach(items, id: \.id) { coach in
                    VStack(alignment: .leading, spacing: 5) {
                        Text(coach.coachName).font(.headline)
                        if let club = coach.clubName?.optionalValue {
                            Text(club).foregroundStyle(.secondary)
                        }
                        Button("Отключить тренера", role: .destructive) { disconnect = coach }
                            .buttonStyle(.borderless)
                            .font(.subheadline)
                            .frame(minHeight: 44, alignment: .leading)
                    }
                }
            }
            Button("Подключить тренера", systemImage: "person.badge.plus") { join = true }.frame(minHeight: 44)
        }
        .navigationTitle("Мои тренеры")
        .navigationBarTitleDisplayMode(.inline)
        .disabled(action.busy)
        .sheet(isPresented: $join) { JoinCoachSheet(onJoin: load) }
        .confirmationDialog("Отключить тренера?", isPresented: Binding(
            get: { disconnect != nil }, set: { if !$0 { disconnect = nil } }
        ), titleVisibility: .visible, presenting: disconnect) { coach in
            Button("Отключить", role: .destructive) {
                Task {
                    await action.run {
                        try await model.requireClient().disconnect(coachId: coach.coachId)
                        await load()
                    }
                }
            }
        } message: { coach in
            Text("Вы потеряете доступ к группам тренера \(coach.coachName). Личная история сохранится.")
        }
        .task { await load() }
        .refreshable { await load() }
    }

    private func load() async { await connections.load { try await model.requireClient().connections() } }
}

struct JoinCoachSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(AppModel.self) private var model
    @State private var code: String
    @State private var action = ActionState()
    @State private var connected: String?
    let onJoin: () async -> Void

    init(initialCode: String = "", onJoin: @escaping () async -> Void) {
        _code = State(initialValue: initialCode)
        self.onJoin = onJoin
    }

    var body: some View {
        EditSheet(title: "Подключить тренера", action: action) {
            if let connected {
                StatusText(message: "Тренер \(connected) подключён.")
                Button("Готово") { dismiss() }.frame(minHeight: 44)
            } else {
                Section {
                    TextField("Код приглашения", text: $code)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .frame(minHeight: 44)
                } footer: {
                    Text("Попросите у тренера код приглашения в группу или команду.")
                }
                if let error = action.error { ProblemRow(message: error) }
                MutationButton(title: "Подключить", state: action, disabled: code.trimmed.isEmpty) {
                    let result = try await model.requireClient().join(code: code.trimmed)
                    connected = result.coachName
                    await onJoin()
                }
            }
        }
    }
}
