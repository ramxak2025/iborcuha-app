import BorcuhaCore
import SwiftUI

struct AuthenticationScreen: View {
    private enum Stage { case login, register, verify, forgot }
    private enum Field { case name, email, password }
    @FocusState private var focus: Field?
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(AppModel.self) private var model
    @State private var stage: Stage = .login
    @State private var email = ""
    @State private var password = ""
    @State private var name = ""
    @State private var coach = false
    @State private var status: String?
    @State private var action = ActionState()
    @State private var pending: PendingRegistration?
    @State private var loadedPending = false
    @State private var formWasEdited = false
    @State private var initialLookupSuperseded = false
    @State private var pendingLookupError: String?

    private var emailValid: Bool {
        let parts = email.trimmed.split(separator: "@", omittingEmptySubsequences: false)
        return parts.count == 2 && !parts[0].isEmpty && parts[1].contains(".") && !email.trimmed.contains(where: \.isWhitespace)
    }

    private var matchingAttempt: String? {
        guard let pending, pending.email.caseInsensitiveCompare(email.trimmed) == .orderedSame else { return nil }
        return pending.registrationAttempt
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 26) {
                    if stage == .login {
                        if typeSize.isAccessibilitySize {
                            VStack(alignment: .leading, spacing: 6) {
                                MatoriLaunchMasthead()
                                serviceDescription.padding(.horizontal, 24)
                            }
                        } else {
                            ZStack(alignment: .topLeading) {
                                MatoriLaunchMasthead()
                                serviceDescription
                                    .padding(.leading, 24)
                                    .padding(.trailing, 128)
                                    .padding(.top, 80)
                            }
                        }
                    } else {
                        brand.padding(.horizontal, 24).padding(.top, 24)
                    }
                    if stage == .login && model.roundTimer.isActive { timerButton.padding(.horizontal, 24) }
                    VStack(alignment: .leading, spacing: 13) {
                        Text(title).font(TrainingStyle.display).accessibilityAddTraits(.isHeader)
                        if let status = status ?? model.authNotice { Text(status).foregroundStyle(.secondary) }
                        if let error = action.error {
                            ProblemRow(message: error)
                        } else if let error = model.restoreError {
                            if model.client == nil {
                                ProblemRow(message: error)
                            } else {
                                ProblemRow(message: error) { Task { await model.restore() } }
                            }
                        } else if let error = pendingLookupError {
                            ProblemRow(message: error)
                        }
                        if stage == .verify {
                            Text(matchingAttempt == nil
                                 ? "На этом устройстве нет сохранённой заявки для \(email). Зарегистрируйтесь заново с этим адресом, чтобы получить ссылку."
                                 : "Откройте ссылку из письма на \(email). После подтверждения войдите в аккаунт.")
                                .foregroundStyle(.secondary)
                        }
                        if stage == .register {
                            input("Имя") {
                                TextField("Имя", text: $name)
                                    .textContentType(.name)
                                    .focused($focus, equals: .name)
                                    .submitLabel(.next)
                                    .onSubmit { focus = .email }
                                    .authField(focused: focus == .name)
                            }
                        }
                        if stage != .verify {
                            input("Электронная почта") {
                                TextField("Электронная почта", text: $email,
                                          prompt: Text(verbatim: "name@example.com").foregroundColor(TrainingStyle.secondaryText))
                                    .accessibilityLabel("Электронная почта")
                                    .textContentType(stage == .login ? .username : .emailAddress)
                                    .keyboardType(.emailAddress)
                                    .textInputAutocapitalization(.never)
                                    .autocorrectionDisabled()
                                    .focused($focus, equals: .email)
                                    .submitLabel(stage == .forgot ? .go : .next)
                                    .onSubmit {
                                        if stage == .forgot { submitFromKeyboard() } else { focus = .password }
                                    }
                                    .authField(focused: focus == .email)
                            }
                        }
                        if stage == .login || stage == .register {
                            input("Пароль") {
                                SecureField("Пароль", text: $password,
                                            prompt: Text(verbatim: stage == .register ? "От 10 символов" : "Ваш пароль")
                                                .foregroundColor(TrainingStyle.secondaryText))
                                    .accessibilityLabel("Пароль")
                                    .textContentType(stage == .register ? .newPassword : .password)
                                    .focused($focus, equals: .password)
                                    .submitLabel(.go)
                                    .onSubmit { submitFromKeyboard() }
                                    .authField(focused: focus == .password)
                            }
                        }
                        if stage == .register {
                            Toggle("Включить режим тренера", isOn: $coach)
                                .frame(minHeight: 44)
                        }
                        Button {
                            submitFromKeyboard()
                        } label: {
                            if action.busy {
                                ProgressView()
                            } else {
                                Text(primaryTitle)
                            }
                        }
                        .buttonStyle(SportPrimaryButtonStyle())
                        .disabled(!valid || model.client == nil)
                        .accessibilityLabel(primaryTitle)
                        secondaryActions.buttonStyle(TrainingTextButtonStyle())
                        if stage == .register, let url = model.url(for: .privacy) {
                            Link(ServicePage.privacy.title, destination: url)
                                .buttonStyle(TrainingTextButtonStyle())
                        }
                    }
                    .disabled(action.busy)
                    .padding(.horizontal, 24)
                    if stage == .login && !model.roundTimer.isActive {
                        timerButton.padding(.horizontal, 24)
                    }
                }
                .padding(.bottom, 24)
                .frame(maxWidth: 520)
                .frame(maxWidth: .infinity)
            }
            .scrollDismissesKeyboard(.interactively)
            .background((stage == .login ? Color("LaunchCanvas") : TrainingStyle.canvas).ignoresSafeArea())
            .toolbar(.hidden, for: .navigationBar)
        }
        .task { await loadPendingAtEntry() }
        .onChange(of: email) { markFormEdited() }
        .onChange(of: password) { markFormEdited() }
        .onChange(of: focus) { _, field in if field != nil { markFormEdited() } }
        .sheet(item: Binding(get: { model.authLink }, set: { model.authLink = $0 })) { link in
            AuthLinkSheet(link: link) { message in
                initialLookupSuperseded = true
                change(to: .login)
                status = message
                pending = try? await model.requireClient().pendingRegistration()
            }
        }
    }

    private func loadPendingAtEntry() async {
        guard !loadedPending, !initialLookupSuperseded, let client = model.client else { return }
        do {
            let saved = try await client.pendingRegistration()
            guard !Task.isCancelled, !initialLookupSuperseded else { return }
            loadedPending = true
            pending = saved
            if let saved, !formWasEdited, stage == .login, email.isEmpty, password.isEmpty,
               focus == nil, model.authLink == nil, model.authNotice == nil {
                email = saved.email
                change(to: .verify)
            }
        } catch {
            guard !Task.isCancelled, !initialLookupSuperseded else { return }
            loadedPending = true
            if !formWasEdited { pendingLookupError = readableError(error) }
        }
    }

    private func markFormEdited() {
        formWasEdited = true
        pendingLookupError = nil
    }

    private var brand: some View {
        let firstContact = stage == .login || stage == .register
        return VStack(alignment: .leading, spacing: 8) {
            BrandSignature(large: firstContact)
            if firstContact {
                serviceDescription
            }
        }
        .padding(.vertical, 4)
    }

    private var serviceDescription: some View {
        Text("Сервис для управления клубом и тренировками.")
            .font(.custom("GolosText-Regular", size: 16, relativeTo: .body))
            .foregroundStyle(TrainingStyle.secondaryText)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var timerButton: some View {
        Button {
            focus = nil
            model.roundTimer.requestOpen()
        } label: {
            Label(model.roundTimer.isActive ? "Вернуться к таймеру" : "Таймер без входа", systemImage: "timer")
        }
        .buttonStyle(TrainingTextButtonStyle())
    }

    private func input<Control: View>(_ label: String, @ViewBuilder control: () -> Control) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(label)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(TrainingStyle.secondaryText)
                .accessibilityHidden(true)
            control()
        }
    }

    private func submitFromKeyboard() {
        guard valid, model.client != nil, !action.busy else { return }
        initialLookupSuperseded = true
        markFormEdited()
        focus = nil
        Task { await action.run(submit) }
    }

    private var title: String {
        switch stage {
        case .login: "Вход"
        case .register: "Создать аккаунт"
        case .verify: "Подтвердите почту"
        case .forgot: "Восстановление пароля"
        }
    }

    private var primaryTitle: String {
        switch stage {
        case .login: "Войти"
        case .register: "Зарегистрироваться"
        case .verify: matchingAttempt == nil ? "Зарегистрироваться заново" : "Отправить письмо снова"
        case .forgot: "Получить ссылку"
        }
    }

    private var valid: Bool {
        switch stage {
        case .login: emailValid && !password.isEmpty
        case .register: emailValid && password.count >= 10 && !name.trimmed.isEmpty
        case .verify, .forgot: emailValid
        }
    }

    @ViewBuilder private var secondaryActions: some View {
        if stage == .login {
            Button("Создать аккаунт") { change(to: .register) }.frame(minHeight: 44)
            Button("Забыли пароль?") { change(to: .forgot) }.frame(minHeight: 44)
            if emailValid {
                Button("Подтвердить почту") { change(to: .verify) }.frame(minHeight: 44)
            }
        } else {
            if stage == .verify && matchingAttempt != nil {
                Button("Начать регистрацию заново", action: restartRegistration).frame(minHeight: 44)
            }
            Button("Вернуться ко входу") { change(to: .login) }.frame(minHeight: 44)
        }
    }

    private func restartRegistration() {
        name = ""
        change(to: .register)
    }

    private func change(to next: Stage) {
        markFormEdited()
        stage = next
        focus = nil
        password = ""
        status = nil
        model.authNotice = nil
        action.error = nil
    }

    private func submit() async throws {
        let client = try model.requireClient()
        switch stage {
        case .login:
            do {
                try await model.login(email: email.trimmed, password: password)
            } catch let error as BorcuhaError where error.code == "EMAIL_UNVERIFIED" {
                change(to: .verify)
                pending = try await client.pendingRegistration()
            }
        case .register:
            let result = try await client.register(email: email.trimmed, password: password, name: name.trimmed, isCoach: coach)
            email = result.email
            change(to: .verify)
            pending = try await client.pendingRegistration()
            if matchingAttempt == nil {
                status = "Если вы уже подтвердили почту, вернитесь ко входу."
            }
        case .verify:
            guard let attempt = matchingAttempt else {
                restartRegistration()
                return
            }
            try await client.resendVerification(email: email.trimmed, registrationAttempt: attempt)
            status = "Проверьте входящие и папку «Спам». Если заявка ещё действует, придёт новая ссылка."
        case .forgot:
            try await client.forgotPassword(email: email.trimmed)
            status = "Если аккаунт существует, письмо со ссылкой придёт на указанную почту."
        }
    }
}

struct AuthLinkSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(AppModel.self) private var model
    @State private var action = ActionState()
    @State private var password = ""
    @State private var confirmation = ""
    @State private var started = false
    @State private var requiresRegistrationPassword = false
    let link: AuthLink
    let onComplete: (String) async -> Void

    var body: some View {
        EditSheet(title: link.kind == .verify ? "Подтверждение почты" : "Новый пароль", action: action) {
            if link.kind == .verify {
                if requiresRegistrationPassword {
                    Text("Чтобы подтвердить регистрацию по этой ссылке, введите пароль, который вы указали при создании аккаунта.")
                        .foregroundStyle(.secondary)
                    SecureField("Пароль, указанный при регистрации", text: $password)
                        .textContentType(.password)
                        .frame(minHeight: 44)
                        .disabled(action.busy)
                    MutationButton(title: "Подтвердить почту", state: action, disabled: password.isEmpty, operation: submit)
                    Text("Если пароль не подходит, откройте ссылку из письма к вашей заявке или зарегистрируйтесь заново.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                } else {
                    if action.busy { ProgressView("Подтверждаем почту…") }
                    MutationButton(title: "Подтвердить почту", state: action, operation: submit)
                }
            } else {
                SecureField("Пароль от 10 символов", text: $password)
                    .textContentType(.newPassword)
                SecureField("Повторите пароль", text: $confirmation)
                    .textContentType(.newPassword)
                if !confirmation.isEmpty && password != confirmation {
                    Text("Пароли должны совпадать.").foregroundStyle(.secondary)
                }
                MutationButton(title: "Сохранить пароль", state: action,
                               disabled: password.count < 10 || password != confirmation, operation: submit)
            }
            if let error = action.error { ProblemRow(message: error) }
        }
        .task {
            guard link.kind == .verify, !started else { return }
            started = true
            await action.run(submit)
        }
    }

    private func submit() async throws {
        let client = try model.requireClient()
        switch link.kind {
        case .verify:
            do {
                try await client.verify(token: link.token, password: requiresRegistrationPassword ? password : nil)
            } catch let error as BorcuhaError where error.code == "VERIFICATION_PROOF_REQUIRED"
                || error.code == "VERIFICATION_ATTEMPT_MISMATCH"
                || error.code == "INVALID_VERIFICATION_PASSWORD" {
                requiresRegistrationPassword = true
                if error.code == "INVALID_VERIFICATION_PASSWORD", !password.isEmpty {
                    throw AppIssue.message("Пароль не подошёл. Попробуйте ещё раз.")
                }
                return
            }
            await onComplete("Почта подтверждена. Войдите в аккаунт.")
        case .reset:
            try await client.resetPassword(token: link.token, password: password)
            if model.account != nil { await model.signOut() }
            await onComplete("Пароль изменён. Войдите с новым паролем.")
        }
        dismiss()
    }
}

private extension View {
    func authField(focused: Bool) -> some View {
        padding(.horizontal, 13)
            .padding(.vertical, 10)
            .frame(minHeight: 50)
            .background(TrainingStyle.surface, in: RoundedRectangle(cornerRadius: 10))
            .overlay {
                RoundedRectangle(cornerRadius: 10)
                    .strokeBorder(focused ? TrainingStyle.action : TrainingStyle.divider, lineWidth: 1)
                    .allowsHitTesting(false)
            }
    }
}
