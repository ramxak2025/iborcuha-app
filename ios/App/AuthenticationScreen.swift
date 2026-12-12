import BorcuhaCore
import SwiftUI

struct AuthenticationScreen: View {
    private enum Stage: Hashable { case login, register, verify, forgot, resetSent }
    private enum Field: Hashable { case role, name, email, password }
    private struct InputFocus: Hashable {
        let stage: Stage
        let field: Field
    }
    private enum ReadingFocus: Hashable { case heading(Stage), role }

    @Environment(AppModel.self) private var model
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.colorScheme) private var scheme
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @FocusState private var focus: InputFocus?
    @AccessibilityFocusState private var readingFocus: ReadingFocus?
    @State private var path: [Stage] = []
    @State private var email = ""
    @State private var password = ""
    @State private var passwordVisible = false
    @State private var name = ""
    @State private var selectedRole: Role?
    @State private var status: String?
    @State private var action = ActionState()
    @State private var pending: PendingRegistration?
    @State private var pendingLookupError: String?
    @State private var initialLookupSuperseded = false
    @State private var invalidField: Field?
    @State private var requestID = UUID()

    private var stage: Stage { path.last ?? .login }

    var body: some View {
        NavigationStack(path: Binding(get: { path }, set: { newPath in
            if newPath.isEmpty && !path.isEmpty { change(to: .login) }
            else { path = newPath }
        })) {
            loginPage
                .navigationTitle("Вход")
                .toolbar(.hidden, for: .navigationBar)
                .navigationDestination(for: Stage.self) { screen in
                    detailPage(screen)
                        .navigationTitle("")
                        .navigationBarTitleDisplayMode(.inline)
                        .navigationBarBackButtonHidden(action.busy)
                        .toolbarBackground(Color("LaunchCanvas"), for: .navigationBar)
                        .toolbar { brandToolbar }
                }
        }
        .foregroundStyle(TrainingStyle.posterInk)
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
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { passwordVisible = false }
        }
        .onChange(of: action.error) { _, message in announce(message) }
        .onChange(of: status) { _, message in announce(message) }
        .onChange(of: model.authLink) { _, link in
            if link != nil {
                requestID = UUID()
                action = ActionState()
                focus = nil
                passwordVisible = false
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

    @ToolbarContentBuilder private var brandToolbar: some ToolbarContent {
        let mark = ToolbarItem(placement: .topBarTrailing) { BrandLogo(size: 48) }
        if #available(iOS 26.0, *) {
            mark.sharedBackgroundVisibility(.hidden)
        } else {
            mark
        }
    }

    private var loginPage: some View {
        GeometryReader { area in
            let top = area.safeAreaInsets.top
            let available = area.size.height
            let hasRoom = focus?.stage != .login && available >= 480 && !typeSize.isAccessibilitySize
            let reserved: CGFloat = typeSize >= .xxLarge ? 575 : 465
            let visible = hasRoom ? max(0, min(available * 0.34, available - reserved)) : 0
            let curve: CGFloat = visible > 0 ? 30 : 0
            let shape = UnevenRoundedRectangle(topLeadingRadius: curve, topTrailingRadius: curve)
            ScrollView {
                VStack(spacing: 0) {
                    Color.clear.frame(height: top + visible).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 0) {
                        HStack(alignment: .center, spacing: 8) {
                            heading("Вход в аккаунт", screen: .login)
                            if visible == 0 && !typeSize.isAccessibilitySize {
                                Spacer(minLength: 0)
                                BrandLogo(size: 47)
                            }
                        }
                        notices
                        inputs(on: .login)
                            .padding(.top, 21)
                        Button("Забыли пароль?") { change(to: .forgot) }
                            .buttonStyle(AuthTextActionStyle())
                            .disabled(action.busy)
                            .accessibilityIdentifier("auth.forgot")
                            .frame(maxWidth: .infinity, alignment: .trailing)
                        errorMessage
                        Spacer(minLength: 21)
                        AuthPrimaryAction(title: "Войти", busy: stage == .login && action.busy,
                                          workingTitle: "Входим…", action: submitFromForm)
                        Button("Создать аккаунт") { change(to: .register) }
                            .buttonStyle(AuthSecondaryButtonStyle())
                            .disabled(action.busy)
                            .accessibilityIdentifier("auth.register")
                            .padding(.top, 10)
                        resumeRegistration
                    }
                    .padding(.horizontal, 24)
                    .padding(.top, visible > 0 ? 27 : 10)
                    .padding(.bottom, 16)
                    .frame(maxWidth: 520, minHeight: max(0, available - visible), alignment: .topLeading)
                    .frame(maxWidth: .infinity)
                    .background(Color("LaunchCanvas"), in: shape)
                }
                .background(alignment: .top) {
                    if visible > 0 {
                        MatoriOpeningView(width: area.size.width, height: top + visible + curve,
                                          statusInset: top, playbackAllowed: stage == .login && model.authLink == nil)
                    }
                }
            }
            .scrollIndicators(.hidden)
            .scrollBounceBehavior(.basedOnSize)
            .scrollDismissesKeyboard(.interactively)
            .ignoresSafeArea(.container, edges: .top)
        }
        .background(Color("LaunchCanvas").ignoresSafeArea())
        .onAppear { readingFocus = .heading(.login) }
    }

    private func detailPage(_ screen: Stage) -> some View {
        GeometryReader { area in
            ScrollViewReader { reader in
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        heading(title(for: screen), screen: screen)
                        notices
                        switch screen {
                        case .register:
                            roleControl(narrow: area.size.width < 350)
                                .padding(.top, 20)
                                .id(Field.role)
                            inputs(on: screen)
                                .padding(.top, 18)
                            errorMessage
                            Text("Пришлём на вашу почту ссылку для подтверждения.")
                                .font(.subheadline)
                                .foregroundStyle(TrainingStyle.secondaryText)
                                .fixedSize(horizontal: false, vertical: true)
                                .padding(.top, 18)
                            AuthPrimaryAction(title: "Создать аккаунт", busy: action.busy,
                                              workingTitle: "Создаём аккаунт…", action: submitFromForm)
                                .padding(.top, 13)
                            if let url = model.url(for: .privacy) {
                                Link(ServicePage.privacy.title, destination: url)
                                    .buttonStyle(AuthTextActionStyle())
                                    .frame(maxWidth: .infinity)
                                    .padding(.top, 3)
                            }
                        case .forgot:
                            Text("Введите почту от аккаунта Matori. Пришлём ссылку для смены пароля.")
                                .font(.body)
                                .foregroundStyle(TrainingStyle.secondaryText)
                                .fixedSize(horizontal: false, vertical: true)
                                .padding(.vertical, 19)
                            inputs(on: screen)
                            errorMessage
                            AuthPrimaryAction(title: "Получить ссылку", busy: action.busy,
                                              workingTitle: "Отправляем…", action: submitFromForm)
                                .padding(.top, 24)
                        case .verify, .resetSent:
                            confirmation(on: screen)
                        case .login: EmptyView()
                        }
                    }
                    .padding(.horizontal, 24)
                    .padding(.top, 10)
                    .padding(.bottom, 18)
                    .frame(maxWidth: 520)
                    .frame(maxWidth: .infinity, alignment: .top)
                }
                .scrollBounceBehavior(.basedOnSize)
                .scrollDismissesKeyboard(.interactively)
                .onChange(of: invalidField) { _, field in
                    if field == .role && screen == .register { reader.scrollTo(Field.role, anchor: .top) }
                }
            }
        }
        .background(Color("LaunchCanvas").ignoresSafeArea())
        .onAppear { readingFocus = .heading(screen) }
    }

    private func heading(_ title: String, screen: Stage) -> some View {
        Text(title)
            .font(TrainingStyle.display(size: 32, relativeTo: .title))
            .tracking(-0.75)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityAddTraits(.isHeader)
            .accessibilityFocused($readingFocus, equals: .heading(screen))
            .accessibilityIdentifier("auth.heading")
    }

    private func title(for screen: Stage) -> String {
        switch screen {
        case .register: "Регистрация"
        case .verify, .resetSent: "Проверьте почту"
        case .forgot: "Восстановить пароль"
        case .login: "Вход в аккаунт"
        }
    }

    private func roleControl(narrow: Bool) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Text("Ваша роль")
                .font(.subheadline.weight(.semibold))
                .accessibilityFocused($readingFocus, equals: .role)
            AuthRoleChoices(selection: selectedRole, narrow: narrow) { role in
                beginInteraction()
                selectedRole = role
                if invalidField == .role { invalidField = nil }
                action.error = nil
            }
            .disabled(action.busy)
            if invalidField == .role {
                AuthFieldError(message: validationMessage(for: .role), color: errorColor)
            }
        }
    }

    @ViewBuilder private func inputs(on screen: Stage) -> some View {
        VStack(spacing: screen == .login ? 14 : 12) {
            if screen == .register {
                input(.name, label: "Имя", on: screen) {
                    TextField("Имя", text: binding($name, field: .name), prompt: prompt("Ваше имя"))
                        .textContentType(.name)
                        .textInputAutocapitalization(.words)
                        .submitLabel(.next)
                        .onSubmit { focus = InputFocus(stage: screen, field: .email) }
                }
            }
            input(.email, label: "Электронная почта", on: screen) {
                TextField("Электронная почта", text: binding($email, field: .email), prompt: prompt("name@example.com"))
                    .textContentType(screen == .login ? .username : .emailAddress)
                    .keyboardType(.emailAddress)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(screen == .forgot ? .go : .next)
                    .onSubmit {
                        if screen == .forgot { submitFromForm() }
                        else { focus = InputFocus(stage: screen, field: .password) }
                    }
            }
            if screen != .forgot {
                input(.password, label: "Пароль", hint: screen == .register ? "от 10 символов" : nil, on: screen) {
                    let placeholder = prompt(screen == .register ? "Придумайте пароль" : "Введите пароль")
                    Group {
                        if passwordVisible {
                            TextField("Пароль", text: binding($password, field: .password), prompt: placeholder)
                        } else {
                            SecureField("Пароль", text: binding($password, field: .password), prompt: placeholder)
                        }
                    }
                    .textContentType(screen == .register ? .newPassword : .password)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.go)
                    .onSubmit(submitFromForm)
                }
            }
        }
        .disabled(action.busy)
    }

    private func input<Control: View>(_ field: Field, label: String, hint: String? = nil, on screen: Stage,
                                      @ViewBuilder control: () -> Control) -> some View {
        let target = InputFocus(stage: screen, field: field)
        let error = stage == screen && invalidField == field ? validationMessage(for: field) : nil
        return AuthInput(label: label, hint: hint, focused: focus == target, error: error, errorColor: errorColor) {
            HStack(spacing: 0) {
                control()
                    .padding(.leading, 14)
                    .padding(.trailing, field == .password ? 0 : 14)
                    .padding(.vertical, 5)
                    .frame(maxWidth: .infinity, minHeight: 50, alignment: .leading)
                    .contentShape(Rectangle())
                    .focused($focus, equals: target)
                    .accessibilityLabel(label)
                    .accessibilityHint([hint, error].compactMap { $0 }.joined(separator: ". "))
                    .accessibilityIdentifier("auth.\(field)")
                if field == .password {
                    Button {
                        beginInteraction()
                        let wasEditing = focus == target
                        passwordVisible.toggle()
                        if wasEditing {
                            Task { @MainActor in
                                guard stage == screen, model.authLink == nil else { return }
                                focus = target
                            }
                        }
                    } label: {
                        Image(systemName: passwordVisible ? "eye.slash" : "eye")
                            .font(.body)
                            .foregroundStyle(TrainingStyle.secondaryText)
                            .frame(width: 48, height: 48)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(passwordVisible ? "Скрыть пароль" : "Показать пароль")
                    .accessibilityIdentifier("auth.showPassword")
                }
            }
        }
    }

    private func prompt(_ string: String) -> Text { Text(verbatim: string).foregroundColor(TrainingStyle.secondaryText) }

    @ViewBuilder private var notices: some View {
        if let message = status ?? model.authNotice { messageText(message).padding(.top, 12) }
        if let error = model.restoreError {
            messageText(error).padding(.top, 12)
            if model.client != nil {
                Button("Повторить восстановление входа") { Task { await model.restore() } }
                    .buttonStyle(AuthTextActionStyle())
            }
        } else if let reason = pendingLookupError {
            messageText(reason).padding(.top, 12)
        }
    }

    @ViewBuilder private var errorMessage: some View {
        if let error = action.error {
            messageText(error)
                .foregroundStyle(errorColor)
                .padding(.top, 10)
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
                VStack(spacing: 2) {
                    Text("Продолжить регистрацию")
                    Text(verbatim: pending.email).font(.footnote).foregroundStyle(TrainingStyle.secondaryText)
                }
                .fixedSize(horizontal: false, vertical: true)
            }
            .buttonStyle(AuthTextActionStyle())
            .frame(maxWidth: .infinity)
            .disabled(action.busy)
            .accessibilityIdentifier("auth.resumeRegistration")
            .padding(.top, 8)
        }
    }

    private func confirmation(on screen: Stage) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(verbatim: email)
                .font(TrainingStyle.display(size: 22, relativeTo: .title2))
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("auth.confirmationEmail")
                .padding(.top, 18)
            Text(confirmationDetail(on: screen))
                .font(.body)
                .foregroundStyle(TrainingStyle.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 12)
            errorMessage
            AuthPrimaryAction(title: "Перейти ко входу", identifier: "auth.back", action: { change(to: .login) })
                .disabled(action.busy)
                .padding(.top, 25)
            if screen == .resetSent || matchingAttempt != nil {
                Button(action.busy ? "Отправляем…" : "Отправить письмо снова", action: submitFromForm)
                    .buttonStyle(AuthTextActionStyle())
                    .disabled(action.busy)
                    .accessibilityIdentifier("auth.resend")
                    .padding(.top, 6)
            }
            if screen == .verify {
                Button("Начать регистрацию заново") { change(to: .register) }
                    .buttonStyle(AuthTextActionStyle())
                    .disabled(action.busy)
            }
        }
    }

    private func confirmationDetail(on screen: Stage) -> String {
        if screen == .resetSent {
            return "Если на этот адрес зарегистрирован аккаунт, в письме будет ссылка для смены пароля."
        }
        if matchingAttempt == nil {
            return "Если почта уже подтверждена, можно войти. Чтобы получить новую ссылку, начните регистрацию на этом устройстве."
        }
        return "Откройте письмо от Matori и перейдите по ссылке, чтобы подтвердить адрес. Затем войдите с вашим паролем."
    }

    private var matchingAttempt: String? {
        guard let pending, pending.email.caseInsensitiveCompare(email.trimmed) == .orderedSame else { return nil }
        return pending.registrationAttempt
    }

    private var firstInvalidField: Field? {
        guard stage == .login || stage == .register || stage == .forgot else { return nil }
        if stage == .register && selectedRole == nil { return .role }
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
        case .role: "Выберите роль."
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
        passwordVisible = false
        password = ""
        name = ""
        selectedRole = nil
        requestID = request
        focus = nil
        invalidField = nil
        status = nil
        model.authNotice = nil
        action.error = nil
        withAnimation(reduceMotion ? nil : .default) { path = next == .login ? [] : [next] }
    }

    private func submitFromForm() {
        guard !action.busy else { return }
        beginInteraction()
        action.error = nil
        if let field = firstInvalidField {
            invalidField = field
            focus = field == .role ? nil : InputFocus(stage: stage, field: field)
            if field == .role { readingFocus = .role }
            announce(validationMessage(for: field))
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
        }
    }
}
