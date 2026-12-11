import BorcuhaCore
import SwiftUI

struct AuthenticationScreen: View {
    private enum Stage { case login, register, verify, forgot }
    private enum Field { case name, email, password }

    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.displayScale) private var displayScale
    @FocusState private var focus: Field?
    @AccessibilityFocusState private var headingFocused: Bool
    @State private var stage: Stage = .login
    @State private var email = ""
    @State private var password = ""
    @State private var name = ""
    @State private var coach = false
    @State private var entered = false
    @State private var status: String?
    @State private var action = ActionState()
    @State private var pending: PendingRegistration?
    @State private var pendingLookupError: String?
    @State private var initialLookupSuperseded = false
    @State private var invalidField: Field?
    @State private var requestID = UUID()

    private var emailValid: Bool {
        let address = email.trimmed
        let parts = address.split(separator: "@", omittingEmptySubsequences: false)
        return parts.count == 2 && !parts[0].isEmpty && parts[1].contains(".") && !address.contains(where: \.isWhitespace)
    }

    private var matchingAttempt: String? {
        guard let pending, pending.email.caseInsensitiveCompare(email.trimmed) == .orderedSame else { return nil }
        return pending.registrationAttempt
    }

    private var fieldSurface: Color {
        scheme == .dark
            ? Color(red: 36 / 255, green: 33 / 255, blue: 43 / 255)
            : Color(red: 1, green: 252 / 255, blue: 248 / 255)
    }

    private var rule: Color { TrainingStyle.posterInk.opacity(contrast == .increased ? 0.6 : 0.19) }

    var body: some View {
        NavigationStack {
            GeometryReader { proxy in
                let contentWidth = max(0, min(500, proxy.size.width) - 40)
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        if stage == .login {
                            if proxy.size.height >= 500 {
                                MatoriLaunchMasthead(width: contentWidth, entered: entered)
                                    .padding(.bottom, 25)
                            }
                        } else {
                            Button {
                                change(to: .login)
                            } label: {
                                Label("Ко входу", systemImage: "chevron.backward")
                            }
                            .buttonStyle(TrainingTextButtonStyle())
                            .accessibilityLabel("Вернуться ко входу")
                            .disabled(action.busy)
                            .padding(.bottom, 12)
                        }

                        form
                        Spacer(minLength: 20)
                        if stage == .login { registrationFooter }
                    }
                    .padding(.top, 8)
                    .padding(.bottom, 8)
                    .frame(width: contentWidth)
                    .frame(minHeight: proxy.size.height, alignment: .top)
                    .frame(maxWidth: .infinity)
                }
                .scrollBounceBehavior(.basedOnSize)
                .scrollDismissesKeyboard(.interactively)
            }
            .foregroundStyle(TrainingStyle.posterInk)
            .background(Color("LaunchCanvas").ignoresSafeArea())
            .toolbar(.hidden, for: .navigationBar)
        }
        .onAppear {
            guard !entered else { return }
            withAnimation(reduceMotion ? nil : AuthenticationMotion.entrance) { entered = true }
        }
        .task {
            do {
                let saved = try await model.pendingRegistration()
                guard !Task.isCancelled, !initialLookupSuperseded else { return }
                pending = saved
            } catch {
                guard !Task.isCancelled, !initialLookupSuperseded else { return }
                pendingLookupError = readableError(error)
            }
        }
        .onChange(of: focus) { _, field in
            if field != nil { beginInteraction() }
        }
        .onChange(of: action.error) { _, message in announce(message) }
        .onChange(of: status) { _, message in announce(message) }
        .onChange(of: model.authLink) { _, link in
            if link != nil {
                requestID = UUID()
                action = ActionState()
                focus = nil
            }
        }
        .sheet(item: Binding(get: { model.authLink }, set: { model.authLink = $0 })) { link in
            AuthLinkSheet(link: link) { message in
                initialLookupSuperseded = true
                change(to: .login)
                status = message
                pending = try? await model.pendingRegistration()
            }
        }
    }

    private var form: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title)
                .font(TrainingStyle.display(.title))
                .tracking(-0.65)
                .accessibilityAddTraits(.isHeader)
                .accessibilityFocused($headingFocused)
                .offset(y: entered || reduceMotion ? 0 : 6)
                .padding(.bottom, 17)
            if let message = status ?? model.authNotice {
                notice(message, symbol: "checkmark.circle", color: TrainingStyle.success)
                    .padding(.bottom, 12)
            }
            if let error = model.restoreError {
                VStack(alignment: .leading, spacing: 0) {
                    notice(error, symbol: "exclamationmark.circle", color: TrainingStyle.posterInk)
                    if model.client != nil {
                        Button("Повторить восстановление входа") { Task { await model.restore() } }
                            .buttonStyle(TrainingTextButtonStyle())
                    }
                }
                .padding(.bottom, 12)
            } else if let reason = pendingLookupError {
                notice(reason, symbol: "exclamationmark.circle", color: TrainingStyle.posterInk)
                    .padding(.bottom, 12)
            }

            if stage == .verify {
                Text(matchingAttempt == nil
                     ? "Чтобы получить ссылку для \(email), начните регистрацию заново на этом устройстве."
                     : "Откройте ссылку из письма на \(email), затем войдите в аккаунт.")
                    .foregroundStyle(TrainingStyle.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.bottom, 18)
            } else {
                fields
            }

            if stage == .login {
                HStack {
                    Spacer(minLength: 0)
                    Button("Забыли пароль?") { change(to: .forgot) }
                        .buttonStyle(TrainingTextButtonStyle())
                        .disabled(action.busy)
                }
                .padding(.bottom, 3)
            } else if stage == .register {
                Toggle("Включить режим тренера", isOn: $coach)
                    .frame(minHeight: 52)
                    .disabled(action.busy)
                    .padding(.bottom, 6)
            } else if stage == .forgot {
                Text("Пришлём на эту почту ссылку для смены пароля.")
                    .font(.subheadline)
                    .foregroundStyle(TrainingStyle.secondaryText)
                    .padding(.vertical, 12)
            }

            if let error = action.error {
                notice(error, symbol: "exclamationmark.circle.fill", color: errorColor)
                    .padding(.bottom, 12)
                    .transition(.opacity)
            }

            Button(action: submitFromForm) {
                HStack(spacing: 12) {
                    Text(action.busy ? workingTitle : primaryTitle)
                        .font(TrainingStyle.display(size: 17, relativeTo: .headline))
                        .multilineTextAlignment(.leading)
                    Spacer(minLength: 0)
                    if action.busy {
                        ProgressView().tint(TrainingStyle.onPrimary)
                    } else {
                        Image(systemName: stage == .verify && matchingAttempt != nil ? "paperplane" : "arrow.right")
                            .font(.body.weight(.semibold))
                            .accessibilityHidden(true)
                    }
                }
                .frame(minHeight: 30)
            }
            .buttonStyle(SportPrimaryButtonStyle())
            .accessibilityLabel(action.busy ? workingTitle : primaryTitle)
            .accessibilityIdentifier("auth.submit")
            .animation(reduceMotion ? nil : AuthenticationMotion.feedback, value: action.busy)

            if stage == .login, let pending,
               email.trimmed.isEmpty || matchingAttempt != nil {
                Button {
                    beginInteraction()
                    email = pending.email
                    change(to: .verify)
                } label: {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Продолжить регистрацию")
                        Text(verbatim: pending.email)
                            .font(.footnote)
                            .foregroundStyle(TrainingStyle.secondaryText)
                    }
                }
                .buttonStyle(TrainingTextButtonStyle())
                .disabled(action.busy)
                .padding(.top, 10)
            } else if stage == .verify, matchingAttempt != nil {
                Button("Начать регистрацию заново", action: restartRegistration)
                    .buttonStyle(TrainingTextButtonStyle())
                    .disabled(action.busy)
                    .padding(.top, 8)
            } else if stage == .register, let url = model.url(for: .privacy) {
                Link(ServicePage.privacy.title, destination: url)
                    .buttonStyle(TrainingTextButtonStyle())
                    .padding(.top, 8)
            }
        }
    }

    private var fields: some View {
        VStack(spacing: 0) {
            if stage == .register {
                field(.name, title: "Имя", symbol: "person") {
                    TextField("Имя", text: binding($name, field: .name), prompt: prompt("Ваше имя"))
                        .textContentType(.name)
                        .submitLabel(.next)
                        .onSubmit { focus = .email }
                }
                fieldDivider
            }
            field(.email, title: "Электронная почта", symbol: "envelope") {
                TextField("Электронная почта", text: binding($email, field: .email), prompt: prompt("name@example.com"))
                    .textContentType(stage == .login ? .username : .emailAddress)
                    .keyboardType(.emailAddress)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(stage == .forgot ? .go : .next)
                    .onSubmit {
                        if stage == .forgot { submitFromForm() } else { focus = .password }
                    }
            }
            if stage != .forgot {
                fieldDivider
                field(.password, title: "Пароль", symbol: "lock") {
                    SecureField("Пароль", text: binding($password, field: .password),
                                prompt: prompt(stage == .register ? "От 10 символов" : "Введите пароль"))
                        .textContentType(stage == .register ? .newPassword : .password)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .submitLabel(.go)
                        .onSubmit(submitFromForm)
                }
            }
        }
        .background(fieldSurface, in: RoundedRectangle(cornerRadius: 14))
        .overlay {
            RoundedRectangle(cornerRadius: 14)
                .strokeBorder(focus == nil ? rule : TrainingStyle.action, lineWidth: focus == nil ? 1 : 1.5)
                .allowsHitTesting(false)
        }
        .animation(reduceMotion ? nil : AuthenticationMotion.feedback, value: focus)
        .disabled(action.busy)
    }

    private func field<Control: View>(_ id: Field, title: String, symbol: String,
                                      @ViewBuilder control: () -> Control) -> some View {
        HStack(spacing: 13) {
            Image(systemName: symbol)
                .font(.body.weight(.medium))
                .foregroundStyle(focus == id ? TrainingStyle.action : TrainingStyle.secondaryText)
                .frame(width: 21)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(focus == id ? TrainingStyle.action : TrainingStyle.secondaryText)
                    .accessibilityHidden(true)
                control()
                    .font(.body)
                    .focused($focus, equals: id)
                    .accessibilityLabel(title)
                    .accessibilityIdentifier("auth.\(id)")
                if invalidField == id {
                    Text(validationMessage(for: id))
                        .font(.footnote)
                        .foregroundStyle(errorColor)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 11)
        .frame(minHeight: 65, alignment: .leading)
        .contentShape(Rectangle())
        .simultaneousGesture(TapGesture().onEnded {
            beginInteraction()
            focus = id
        })
        .overlay(alignment: .leading) {
            Capsule()
                .fill(TrainingStyle.action)
                .frame(width: 3, height: 24)
                .opacity(focus == id ? 1 : 0)
                .accessibilityHidden(true)
                .allowsHitTesting(false)
        }
    }

    private var fieldDivider: some View {
        Rectangle().fill(rule).frame(height: 1 / displayScale)
            .padding(.leading, 50)
            .accessibilityHidden(true)
    }

    private func prompt(_ string: String) -> Text {
        Text(verbatim: string).foregroundColor(TrainingStyle.secondaryText)
    }

    private var registrationFooter: some View {
        VStack(spacing: 5) {
            Rectangle().fill(rule).frame(height: 1 / displayScale)
            Button {
                change(to: .register)
            } label: {
                let layout = typeSize.isAccessibilitySize
                    ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
                    : AnyLayout(HStackLayout(spacing: 8))
                layout {
                    Text("Нет аккаунта?")
                        .font(.subheadline)
                        .foregroundStyle(TrainingStyle.secondaryText)
                    if !typeSize.isAccessibilitySize { Spacer(minLength: 0) }
                    HStack(spacing: 5) {
                        Text("Создать аккаунт")
                        Image(systemName: "chevron.forward")
                            .font(.caption.weight(.semibold))
                            .accessibilityHidden(true)
                    }
                }
                .frame(maxWidth: .infinity, minHeight: 46, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(TrainingTextButtonStyle())
            .accessibilityLabel("Создать аккаунт")
            .accessibilityIdentifier("auth.register")
            .disabled(action.busy)
        }
    }

    private var errorColor: Color { scheme == .dark ? Color(red: 1, green: 138 / 255, blue: 168 / 255)
        : Color(red: 158 / 255, green: 32 / 255, blue: 63 / 255) }

    private func notice(_ message: String, symbol: String, color: Color) -> some View {
        Label {
            Text(message).foregroundStyle(TrainingStyle.posterInk)
        } icon: {
            Image(systemName: symbol).foregroundStyle(color)
        }
        .font(.subheadline)
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .combine)
    }

    private func binding<Value>(_ source: Binding<Value>, field: Field) -> Binding<Value> {
        Binding(get: { source.wrappedValue }, set: { value in
            beginInteraction()
            source.wrappedValue = value
            action.error = nil
            if invalidField == field, firstInvalidField != field { invalidField = nil }
        })
    }

    private func beginInteraction() {
        model.beginAuthenticationInteraction()
        pendingLookupError = nil
    }

    private func announce(_ message: String?) {
        if let message, UIAccessibility.isVoiceOverRunning {
            AccessibilityNotification.Announcement(message).post()
        }
    }

    private var title: String {
        switch stage {
        case .login: "Вход в аккаунт"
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

    private var workingTitle: String {
        switch stage {
        case .login: "Входим…"
        case .register: "Регистрируем…"
        case .verify, .forgot: "Отправляем…"
        }
    }

    private var firstInvalidField: Field? {
        if stage == .register && name.trimmed.isEmpty { return .name }
        if !emailValid { return .email }
        if stage == .login && password.isEmpty || stage == .register && password.count < 10 { return .password }
        return nil
    }

    private func validationMessage(for field: Field) -> String {
        switch field {
        case .name: "Введите имя."
        case .email: email.trimmed.isEmpty ? "Введите электронную почту." : "Проверьте адрес почты."
        case .password: stage == .register ? "Нужно не меньше 10 символов." : "Введите пароль."
        }
    }

    private func submitFromForm() {
        guard !action.busy else { return }
        beginInteraction()
        action.error = nil
        if let field = firstInvalidField {
            invalidField = field
            focus = field
            announce(validationMessage(for: field))
            return
        }
        guard model.client != nil else { return }
        focus = nil
        let id = UUID()
        requestID = id
        let submission = action
        Task {
            guard requestID == id, model.authLink == nil else { return }
            await submission.run {
                do {
                    try await submit(id: id)
                } catch is CancellationError {
                } catch {
                    guard requestID == id, model.authLink == nil else { return }
                    throw error
                }
            }
        }
    }

    private func restartRegistration() {
        name = ""
        change(to: .register)
    }

    private func change(to next: Stage, request: UUID = UUID()) {
        beginInteraction()
        requestID = request
        focus = nil
        password = ""
        invalidField = nil
        status = nil
        model.authNotice = nil
        action.error = nil
        stage = next
        headingFocused = true
    }

    private func submit(id: UUID) async throws {
        let client = try model.requireClient()
        switch stage {
        case .login:
            do {
                try await model.login(email: email.trimmed, password: password)
            } catch let error as BorcuhaError where error.code == "EMAIL_UNVERIFIED" {
                guard requestID == id else { return }
                change(to: .verify, request: id)
                pending = try await model.pendingRegistration()
            }
        case .register:
            let result = try await client.register(email: email.trimmed, password: password, name: name.trimmed, isCoach: coach)
            guard requestID == id else { return }
            initialLookupSuperseded = true
            email = result.email
            change(to: .verify, request: id)
            pending = try await model.pendingRegistration()
            if matchingAttempt == nil {
                status = "Если почта уже подтверждена, вернитесь ко входу."
            }
        case .verify:
            guard let attempt = matchingAttempt else {
                restartRegistration()
                return
            }
            try await client.resendVerification(email: email.trimmed, registrationAttempt: attempt)
            guard requestID == id else { return }
            status = "Проверьте входящие и папку «Спам». Если заявка ещё действует, придёт новая ссылка."
        case .forgot:
            try await client.forgotPassword(email: email.trimmed)
            guard requestID == id else { return }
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
