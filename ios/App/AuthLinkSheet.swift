import BorcuhaCore
import SwiftUI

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
