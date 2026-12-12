import BorcuhaCore
import SwiftUI
import UserNotifications

struct ProfileScreen: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(AppModel.self) private var model
    @AppStorage(TrainingAppearance.key) private var appearance = TrainingAppearance.system
    @State private var edit = false
    @State private var delete = false
    @State private var signOut = false
    @State private var action = ActionState()

    var body: some View {
        NavigationStack {
            List {
                if let account = model.account {
                    Section {
                        HStack(alignment: .top, spacing: 12) {
                            InitialsAvatar(name: account.name, size: 44)
                            VStack(alignment: .leading, spacing: 5) {
                                Text(account.name).font(TrainingStyle.display(.title2))
                                Text(account.email).foregroundStyle(TrainingStyle.secondaryText)
                                if let phone = account.phone?.optionalValue { Text(phone) }
                            }
                        }
                        .padding(.vertical, 8)
                        Button("Изменить профиль") { edit = true }.frame(minHeight: 44)
                    }
                    Section("Режим работы") {
                        roleRow("Спортсмен", symbol: "figure.martial.arts", role: .athlete)
                        if account.isCoach {
                            roleRow("Тренер", symbol: "person.2", role: .coach)
                        } else {
                            MutationButton(title: "Включить режим тренера", state: action) {
                                try await model.updateAccount(AccountUpdate(isCoach: true))
                                model.selectRole(.coach)
                                dismiss()
                            }
                            if let error = action.error { ProblemRow(message: error) }
                        }
                    }
                    Section("Настройки") {
                        Picker("Оформление", selection: $appearance) {
                            ForEach(TrainingAppearance.allCases) { Text($0.title).tag($0) }
                        }
                        .frame(minHeight: 44)
                        NavigationLink("Уведомления", destination: NotificationSettingsScreen())
                            .frame(minHeight: 44)
                        ForEach(ServicePage.allCases, id: \.self) { page in
                            if let url = model.url(for: page) {
                                Link(destination: url) {
                                    HStack {
                                        Text(page.title)
                                        Spacer()
                                        Image(systemName: "arrow.up.right")
                                            .font(.footnote.weight(.semibold))
                                            .accessibilityHidden(true)
                                    }
                                    .frame(minHeight: 44)
                                    .contentShape(Rectangle())
                                }
                            }
                        }
                    }
                    Section {
                        Button("Выйти", role: .destructive) { signOut = true }.frame(minHeight: 44)
                        Button("Удалить аккаунт", role: .destructive) { delete = true }.frame(minHeight: 44)
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(TrainingStyle.canvas)
            .navigationTitle("Профиль")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Готово") { dismiss() } }
            }
            .sheet(isPresented: $edit) {
                if let account = model.account { AccountEditSheet(account: account) }
            }
            .sheet(isPresented: $delete) { AccountDeleteSheet() }
            .confirmationDialog("Выйти из аккаунта?", isPresented: $signOut, titleVisibility: .visible) {
                Button("Выйти", role: .destructive) {
                    Task { await action.run { await model.signOut(); dismiss() } }
                }
            }
            .disabled(action.busy)
        }
    }

    private func roleRow(_ name: String, symbol: String, role: Role) -> some View {
        Button {
            model.selectRole(role)
            dismiss()
        } label: {
            HStack {
                Label(name, systemImage: symbol)
                Spacer()
                if model.role == role { Image(systemName: "checkmark").foregroundStyle(TrainingStyle.action) }
            }
            .foregroundStyle(.primary)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .accessibilityAddTraits(model.role == role ? .isSelected : [])
    }
}

private struct AccountEditSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(AppModel.self) private var model
    @State private var name: String
    @State private var phone: String
    @State private var action = ActionState()

    init(account: Account) {
        _name = State(initialValue: account.name)
        _phone = State(initialValue: account.phone ?? "")
    }

    var body: some View {
        EditSheet(title: "Изменить профиль", action: action) {
            Section {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Имя")
                        .font(.subheadline.weight(.semibold))
                        .accessibilityHidden(true)
                    TextField("Ваше имя", text: $name)
                        .textContentType(.name)
                        .textInputAutocapitalization(.words)
                        .frame(minHeight: 44)
                        .accessibilityLabel("Имя")
                        .accessibilityIdentifier("profile.edit.name")
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text("Телефон (необязательно)")
                        .font(.subheadline.weight(.semibold))
                        .accessibilityHidden(true)
                    TextField("Номер телефона", text: $phone)
                        .textContentType(.telephoneNumber)
                        .keyboardType(.phonePad)
                        .frame(minHeight: 44)
                        .accessibilityLabel("Телефон, необязательно")
                        .accessibilityIdentifier("profile.edit.phone")
                }
            }
            if let error = action.error { ProblemRow(message: error) }
            MutationButton(title: "Сохранить", state: action, disabled: name.trimmed.isEmpty) {
                try await model.updateAccount(AccountUpdate(name: name.trimmed, phone: phone.trimmed))
                dismiss()
            }
        }
    }
}

private struct AccountDeleteSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(AppModel.self) private var model
    @State private var password = ""
    @State private var confirmation = false
    @State private var action = ActionState()

    var body: some View {
        EditSheet(title: "Удалить аккаунт", action: action) {
            Section {
                Text("Вы потеряете доступ к профилю, группам и личной истории. Аккаунт нельзя восстановить.")
                SecureField("Текущий пароль", text: $password).textContentType(.password)
            }
            if let error = action.error { ProblemRow(message: error) }
            Button("Удалить аккаунт", role: .destructive) { confirmation = true }
                .frame(minHeight: 44)
                .disabled(password.isEmpty || action.busy)
        }
        .confirmationDialog("Удалить аккаунт навсегда?", isPresented: $confirmation, titleVisibility: .visible) {
            Button("Удалить", role: .destructive) {
                Task {
                    await action.run {
                        try await model.requireClient().deleteAccount(password: password)
                        await model.signOut(deletingLocalData: true)
                        dismiss()
                    }
                }
            }
        }
    }
}

private struct NotificationSettingsScreen: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openURL) private var openURL
    @State private var action = ActionState()
    @State private var grants: UNAuthorizationStatus = .notDetermined
    @State private var settings: NotificationSettings?
    @State private var announcements = false
    @State private var schedule = false
    @State private var payments = false
    @State private var saved = false

    var body: some View {
        Form {
            Section("Системный доступ") {
                if grants == .denied {
                    Button("Открыть настройки iOS") {
                        if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                    }
                    .frame(minHeight: 44)
                } else if grants == .notDetermined {
                    MutationButton(title: "Разрешить уведомления", state: action) {
                        let center = UNUserNotificationCenter.current()
                        _ = try await center.requestAuthorization(options: [.alert, .sound, .badge])
                        await loadAuthorization()
                    }
                } else {
                    Label("Разрешены на этом устройстве", systemImage: "bell.badge")
                }
                if let error = model.notificationError { ProblemRow(message: error) }
            }
            Section("Что получать") {
                if settings == nil {
                    if action.busy { ProgressView("Загрузка настроек…") }
                    if action.error != nil {
                        Button("Загрузить снова") { Task { await refresh() } }.frame(minHeight: 44)
                    }
                } else {
                    Toggle("Объявления", isOn: $announcements).frame(minHeight: 44)
                    Toggle("Изменения расписания", isOn: $schedule).frame(minHeight: 44)
                    Toggle("Платежи", isOn: $payments).frame(minHeight: 44)
                    MutationButton(title: "Сохранить", state: action) {
                        apply(try await model.requireClient().updateNotificationSettings(
                            NotificationSettingsUpdate(announcements: announcements, schedule: schedule, payments: payments)
                        ))
                        saved = true
                    }
                    if saved { StatusText(message: "Настройки сохранены") }
                }
                if let error = action.error { ProblemRow(message: error) }
            }
        }
        .scrollContentBackground(.hidden)
        .background(TrainingStyle.canvas)
        .navigationTitle("Уведомления")
        .navigationBarTitleDisplayMode(.inline)
        .task { await loadAuthorization(); await refresh() }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
            Task { await loadAuthorization() }
        }
        .onChange(of: announcements) { saved = false }
        .onChange(of: schedule) { saved = false }
        .onChange(of: payments) { saved = false }
    }

    private func refresh() async {
        await action.run { apply(try await model.requireClient().notificationSettings()) }
    }

    private func loadAuthorization() async {
        grants = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
        if grants == .authorized { model.requestPushRegistration() }
    }

    private func apply(_ value: NotificationSettings) {
        settings = value
        announcements = value.announcements
        schedule = value.schedule
        payments = value.payments
    }
}
