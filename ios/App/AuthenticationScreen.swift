import BorcuhaCore
import SwiftUI

struct AuthenticationScreen: View {
    private enum Stage { case login, register, verify, forgot }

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
                    brand
                    VStack(alignment: .leading, spacing: 14) {
                        Text(title).font(.title2.bold()).accessibilityAddTraits(.isHeader)
                        if let status = status ?? model.authNotice { Text(status).foregroundStyle(.secondary) }
                        if let error = action.error {
                            ProblemRow(message: error)
                        } else if let error = model.restoreError {
                            if model.client == nil {
                                ProblemRow(message: error)
                            } else {
                                ProblemRow(message: error) { Task { await model.restore() } }
                            }
                        }
                        if stage == .verify {
                            Text(matchingAttempt == nil
                                 ? "На этом устройстве нет сохранённой заявки для \(email). Зарегистрируйтесь заново с этим адресом, чтобы получить ссылку."
                                 : "Откройте ссылку из письма на \(email). После подтверждения войдите в аккаунт.")
                                .foregroundStyle(.secondary)
                        }
                        if stage == .register {
                            TextField("Имя", text: $name)
                                .textContentType(.name)
                                .authField()
                        }
                        if stage != .verify {
                            TextField("Электронная почта", text: $email)
                                .textContentType(.emailAddress)
                                .keyboardType(.emailAddress)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                                .authField()
                        }
                        if stage == .login || stage == .register {
                            SecureField(stage == .register ? "Пароль от 10 символов" : "Пароль", text: $password)
                                .textContentType(stage == .register ? .newPassword : .password)
                                .authField()
                        }
                        if stage == .register {
                            Toggle("Включить режим тренера", isOn: $coach)
                                .frame(minHeight: 44)
                        }
                        MutationButton(title: primaryTitle, state: action, disabled: !valid || model.client == nil, operation: submit)
                            .buttonStyle(.borderedProminent)
                            .controlSize(.large)
                        secondaryActions
                    }
                    .disabled(action.busy)
                }
                .padding(24)
                .frame(maxWidth: 520)
                .frame(maxWidth: .infinity)
            }
            .scrollDismissesKeyboard(.interactively)
            .toolbar(.hidden, for: .navigationBar)
        }
        .task {
            guard !loadedPending, let client = model.client else { return }
            loadedPending = true
            await action.run {
                pending = try await client.pendingRegistration()
                if let pending, stage == .login, email.isEmpty, model.authNotice == nil {
                    email = pending.email
                    change(to: .verify)
                }
            }
        }
        .sheet(item: Binding(get: { model.authLink }, set: { model.authLink = $0 })) { link in
            AuthLinkSheet(link: link) { message in
                change(to: .login)
                status = message
                pending = try? await model.requireClient().pendingRegistration()
            }
        }
    }

    private var brand: some View {
        HStack(spacing: 12) {
            Image("BrandMark")
                .resizable()
                .scaledToFit()
                .frame(width: 38, height: 38)
                .foregroundStyle(.white)
                .accessibilityHidden(true)
            Text("iBorcuha")
                .font(TrainingStyle.display)
                .italic()
                .accessibilityAddTraits(.isHeader)
        }
        .foregroundStyle(.white)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(22)
        .background(TrainingStyle.ink, in: RoundedRectangle(cornerRadius: 16))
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
        stage = next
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
                model.didAuthenticate(try await client.login(email: email.trimmed, password: password))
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
    func authField() -> some View {
        padding(.horizontal, 12)
            .frame(minHeight: 48)
            .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 10))
            .overlay {
                RoundedRectangle(cornerRadius: 10)
                    .strokeBorder(Color(uiColor: .separator), lineWidth: 0.5)
            }
    }
}
