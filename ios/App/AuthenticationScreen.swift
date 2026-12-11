import BorcuhaCore
import SwiftUI

struct AuthenticationScreen: View {
    private enum Stage { case login, roles, register, verify, forgot, resetSent }
    private enum Field { case name, email, password }

    @Environment(AppModel.self) private var model
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.colorScheme) private var scheme
    @FocusState private var focus: Field?
    @AccessibilityFocusState private var headingFocused: Bool
    @State private var stage: Stage = .login
    @State private var email = ""
    @State private var password = ""
    @State private var name = ""
    @State private var selectedRole: Role?
    @State private var status: String?
    @State private var action = ActionState()
    @State private var pending: PendingRegistration?
    @State private var pendingLookupError: String?
    @State private var initialLookupSuperseded = false
    @State private var invalidField: Field?
    @State private var requestID = UUID()

    var body: some View {
        NavigationStack {
            GeometryReader { viewport in
                let height = filmHeight(in: viewport)
                let top = viewport.safeAreaInsets.top
                ScrollViewReader { reader in
                    ScrollView {
                        VStack(spacing: 0) {
                            Color.clear.frame(height: 0).id("auth.top")
                            MatoriOpeningView(width: viewport.size.width, height: height, statusInset: top,
                                              showsDescription: stage == .login,
                                              playbackAllowed: height > 0 && stage == .login && model.authLink == nil)
                                .accessibilityHidden(height == 0)
                            if height == 0 { Color.clear.frame(height: top) }
                            form(hasFilm: height > 0)
                                .padding(.horizontal, 24)
                                .padding(.bottom, 16)
                                .frame(maxWidth: 500)
                                .frame(maxWidth: .infinity)
                        }
                    }
                    .scrollIndicators(.hidden)
                    .scrollBounceBehavior(.basedOnSize)
                    .scrollDismissesKeyboard(.interactively)
                    .ignoresSafeArea(.container, edges: .top)
                    .onChange(of: stage) { _, _ in reader.scrollTo("auth.top", anchor: .top) }
                }
            }
            .foregroundStyle(TrainingStyle.posterInk)
            .background(Color("LaunchCanvas").ignoresSafeArea())
            .toolbar(.hidden, for: .navigationBar)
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
        .onChange(of: focus) { _, field in if field != nil { beginInteraction() } }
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
                let id = requestID
                let saved = try? await model.pendingRegistration()
                if id == requestID { pending = saved }
            }
        }
    }

    private func filmHeight(in viewport: GeometryProxy) -> CGFloat {
        guard focus == nil, !typeSize.isAccessibilitySize, viewport.size.height >= 485 else { return 0 }
        let fraction: CGFloat
        switch stage {
        case .login: fraction = typeSize >= .xxLarge ? 0.30 : 0.50
        case .roles: fraction = typeSize >= .xxLarge ? 0.20 : 0.30
        default: return 0
        }
        return viewport.safeAreaInsets.top + floor(viewport.size.height * fraction)
    }

    private func form(hasFilm: Bool) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if stage != .login { navigationLine(showsMark: !hasFilm) }
            heading
                .padding(.top, stage == .login ? (hasFilm ? 23 : 8) : 11)
                .padding(.bottom, 12)
            notices
            switch stage {
            case .roles:
                AuthRoleChoices { role in
                    selectedRole = role
                    change(to: .register)
                }
                .padding(.top, 4)
            case .login, .register, .forgot:
                if stage == .register, let selectedRole { roleControl(selectedRole) }
                if stage == .forgot {
                    Text("Введите почту от аккаунта Matori. Пришлём ссылку для смены пароля.")
                        .font(.body)
                        .foregroundStyle(TrainingStyle.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.bottom, 20)
                }
                inputs
                errorMessage
                AuthPrimaryAction(title: primaryTitle, busy: action.busy, workingTitle: workingTitle,
                                  action: submitFromForm)
                    .padding(.top, 22)
                if stage == .login { resumeRegistration }
                if stage == .register, let url = model.url(for: .privacy) {
                    Link(ServicePage.privacy.title, destination: url)
                        .buttonStyle(AuthTextActionStyle())
                        .padding(.top, 5)
                }
            case .verify, .resetSent:
                confirmation
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var heading: some View {
        let arrangement = typeSize >= .xxLarge
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 1))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 12))
        return arrangement {
            Text(title)
                .font(TrainingStyle.display(size: stage == .login ? 49 : 38, relativeTo: .largeTitle))
                .tracking(stage == .login ? -1.6 : -1.1)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
                .accessibilityFocused($headingFocused)
                .accessibilityIdentifier("auth.heading")
            if stage == .login {
                if typeSize < .xxLarge { Spacer(minLength: 0) }
                Button("Создать аккаунт") { change(to: .roles) }
                    .buttonStyle(AuthTextActionStyle())
                    .disabled(action.busy)
                    .accessibilityIdentifier("auth.register")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func navigationLine(showsMark: Bool) -> some View {
        HStack {
            Button { change(to: .login) } label: {
                HStack(spacing: 8) {
                    AuthArrow(backward: true)
                    Text("Ко входу")
                }
            }
            .buttonStyle(AuthTextActionStyle())
            .disabled(action.busy)
            .accessibilityLabel("Вернуться ко входу")
            .accessibilityIdentifier("auth.back")
            Spacer()
            if showsMark { BrandLogo(size: 53) }
        }
        .padding(.top, showsMark ? 8 : 5)
    }

    private func roleControl(_ role: Role) -> some View {
        Menu {
            Picker("Роль", selection: Binding(get: { selectedRole ?? role }, set: { choice in
                beginInteraction()
                selectedRole = choice
            })) {
                ForEach(Role.allCases, id: \.self) { choice in
                    Text(choice.registrationTitle)
                        .accessibilityIdentifier("auth.editRole.\(choice.rawValue)")
                        .tag(choice)
                }
            }
            .pickerStyle(.inline)
        } label: {
            HStack(spacing: 12) {
                Text(role.registrationTitle)
                    .font(TrainingStyle.display(size: 18, relativeTo: .headline))
                    .foregroundStyle(TrainingStyle.posterInk)
                Spacer(minLength: 4)
                Text("Изменить роль")
            }
        }
        .buttonStyle(AuthTextActionStyle())
        .disabled(action.busy)
        .accessibilityLabel("Изменить роль")
        .accessibilityValue(role.registrationTitle)
        .accessibilityIdentifier("auth.changeRole")
        .padding(.bottom, 10)
    }

    @ViewBuilder private var inputs: some View {
        VStack(spacing: 0) {
            AuthRule()
            if stage == .register {
                input(.name, label: "Имя") {
                    TextField("Имя", text: binding($name, field: .name), prompt: prompt("Ваше имя"))
                        .textContentType(.name)
                        .textInputAutocapitalization(.words)
                        .submitLabel(.next)
                        .onSubmit { focus = .email }
                }
            }
            input(.email, label: "Почта") {
                TextField("Электронная почта", text: binding($email, field: .email), prompt: prompt("name@example.com"))
                    .textContentType(stage == .login ? .username : .emailAddress)
                    .keyboardType(.emailAddress)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(stage == .forgot ? .go : .next)
                    .onSubmit {
                        if stage == .forgot { submitFromForm() }
                        else { focus = .password }
                    }
            }
            if stage != .forgot {
                input(.password, label: "Пароль", recovery: stage == .login ? { change(to: .forgot) } : nil) {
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
        .disabled(action.busy)
    }

    private func input<Control: View>(_ field: Field, label: String, recovery: (() -> Void)? = nil,
                                      @ViewBuilder control: () -> Control) -> some View {
        AuthInputLine(label: label, focused: focus == field,
                      error: invalidField == field ? validationMessage(for: field) : nil,
                      errorColor: errorColor, recovery: recovery, activate: { focus = field }) {
            control()
                .focused($focus, equals: field)
                .accessibilityLabel(field == .email ? "Электронная почта" : label)
                .accessibilityIdentifier("auth.\(field)")
        }
    }

    private func prompt(_ string: String) -> Text { Text(verbatim: string).foregroundColor(TrainingStyle.secondaryText) }

    @ViewBuilder private var notices: some View {
        if let message = status ?? model.authNotice { messageText(message).padding(.bottom, 12) }
        if let error = model.restoreError {
            messageText(error).padding(.bottom, 6)
            if model.client != nil {
                Button("Повторить восстановление входа") { Task { await model.restore() } }
                    .buttonStyle(AuthTextActionStyle())
            }
        } else if let reason = pendingLookupError {
            messageText(reason).padding(.bottom, 12)
        }
    }

    @ViewBuilder private var errorMessage: some View {
        if let error = action.error {
            messageText(error)
                .foregroundStyle(errorColor)
                .padding(.top, 12)
        }
    }

    private func messageText(_ message: String) -> some View {
        Text(message)
            .font(.subheadline)
            .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private var resumeRegistration: some View {
        if let pending, email.trimmed.isEmpty || matchingAttempt != nil {
            Button {
                email = pending.email
                change(to: .verify)
            } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Продолжить регистрацию")
                    Text(verbatim: pending.email)
                        .font(.footnote)
                        .foregroundStyle(TrainingStyle.secondaryText)
                }
            }
            .buttonStyle(AuthTextActionStyle())
            .disabled(action.busy)
            .padding(.top, 9)
        }
    }

    private var confirmation: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(verbatim: email)
                .font(TrainingStyle.display(size: 23, relativeTo: .title2))
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("auth.confirmationEmail")
            Text(confirmationDetail)
                .font(.body)
                .foregroundStyle(TrainingStyle.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 12)
            errorMessage
            AuthPrimaryAction(title: "Перейти ко входу", action: { change(to: .login) })
                .disabled(action.busy)
                .padding(.top, 27)
            if stage == .resetSent || matchingAttempt != nil {
                Button(action.busy ? "Отправляем…" : "Отправить письмо снова", action: submitFromForm)
                    .buttonStyle(AuthTextActionStyle())
                    .disabled(action.busy)
                    .accessibilityIdentifier("auth.resend")
                    .padding(.top, 6)
            }
            if stage == .verify {
                Button("Начать регистрацию заново") { change(to: .roles) }
                    .buttonStyle(AuthTextActionStyle())
                    .disabled(action.busy)
            }
        }
    }

    private var confirmationDetail: String {
        if stage == .resetSent {
            return "Если на этот адрес зарегистрирован аккаунт, в письме будет ссылка для смены пароля."
        }
        if matchingAttempt == nil {
            return "Если почта уже подтверждена, можно войти. Чтобы получить новую ссылку, начните регистрацию на этом устройстве."
        }
        return "Откройте письмо от Matori и перейдите по ссылке, чтобы подтвердить адрес. Затем войдите с вашим паролем."
    }

    private var title: String {
        switch stage {
        case .login: "Вход"
        case .roles: "Выберите роль"
        case .register: "Создать аккаунт"
        case .verify, .resetSent: "Проверьте почту"
        case .forgot: "Забыли пароль?"
        }
    }

    private var primaryTitle: String {
        switch stage {
        case .register: "Зарегистрироваться"
        case .forgot: "Получить ссылку"
        default: "Войти"
        }
    }

    private var workingTitle: String {
        switch stage {
        case .register: "Регистрируем…"
        case .forgot: "Отправляем…"
        default: "Входим…"
        }
    }

    private var matchingAttempt: String? {
        guard let pending, pending.email.caseInsensitiveCompare(email.trimmed) == .orderedSame else { return nil }
        return pending.registrationAttempt
    }

    private var firstInvalidField: Field? {
        guard stage == .login || stage == .register || stage == .forgot else { return nil }
        if stage == .register && name.trimmed.isEmpty { return .name }
        let address = email.trimmed
        let parts = address.split(separator: "@", omittingEmptySubsequences: false)
        if parts.count != 2 || parts[0].isEmpty || !parts[1].contains(".") || address.contains(where: \.isWhitespace) {
            return .email
        }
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

    private var errorColor: Color {
        scheme == .dark ? Color(red: 1, green: 138 / 255, blue: 168 / 255) : Color(red: 158 / 255, green: 32 / 255, blue: 63 / 255)
    }

    private func binding(_ source: Binding<String>, field: Field) -> Binding<String> {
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
        if let message, UIAccessibility.isVoiceOverRunning { AccessibilityNotification.Announcement(message).post() }
    }

    private func change(to next: Stage, request: UUID = UUID()) {
        beginInteraction()
        if stage != .roles || next != .register {
            password = ""
            name = ""
            selectedRole = nil
        }
        requestID = request
        focus = nil
        invalidField = nil
        status = nil
        model.authNotice = nil
        action.error = nil
        stage = next
        headingFocused = true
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
        if stage == .register && selectedRole == nil {
            change(to: .roles)
            return
        }
        guard model.client != nil else { return }
        focus = nil
        let id = UUID()
        requestID = id
        let submission = action
        Task {
            guard isCurrent(id) else { return }
            await submission.run {
                do { try await submit(id: id) }
                catch is CancellationError {}
                catch {
                    guard isCurrent(id) else { return }
                    throw error
                }
            }
        }
    }

    private func isCurrent(_ id: UUID) -> Bool { requestID == id && model.authLink == nil }

    private func submit(id: UUID) async throws {
        let client = try model.requireClient()
        switch stage {
        case .login:
            do {
                try await model.login(email: email.trimmed, password: password)
            } catch let error as BorcuhaError where error.code == "EMAIL_UNVERIFIED" {
                let saved = try await model.pendingRegistration()
                guard isCurrent(id) else { return }
                initialLookupSuperseded = true
                pending = saved
                change(to: .verify, request: id)
            }
        case .register:
            guard let selectedRole else { return }
            let result = try await client.register(email: email.trimmed, password: password, name: name.trimmed,
                                                   isCoach: selectedRole == .coach)
            guard isCurrent(id) else { return }
            initialLookupSuperseded = true
            email = result.email
            if let attempt = result.registrationAttempt, !attempt.isEmpty {
                pending = PendingRegistration(email: result.email, registrationAttempt: attempt)
            } else {
                let saved = try await model.pendingRegistration()
                guard isCurrent(id) else { return }
                pending = saved
            }
            change(to: .verify, request: id)
        case .verify:
            guard let attempt = matchingAttempt else { return }
            try await client.resendVerification(email: email.trimmed, registrationAttempt: attempt)
            guard isCurrent(id) else { return }
            status = "Если заявка ещё действует, придёт новая ссылка. Проверьте также папку «Спам»."
        case .forgot, .resetSent:
            let resending = stage == .resetSent
            try await client.forgotPassword(email: email.trimmed)
            guard isCurrent(id) else { return }
            if resending { status = "Запрос отправлен. Проверьте также папку «Спам»." }
            else { change(to: .resetSent, request: id) }
        case .roles: break
        }
    }
}
