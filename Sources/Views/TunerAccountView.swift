import SwiftUI

struct TunerAccountView: View {
    private enum Mode { case login, register, forgot, reset }
    @ObservedObject private var account = TunerAccount.shared
    @State private var mode = Mode.login
    @State private var username = ""
    @State private var email = ""
    @State private var password = ""
    @State private var code = ""
    @State private var busy = false
    @State private var message = ""
    @State private var editingAddress = false

    var body: some View {
        Form {
            if let session = account.session {
                Section("Профиль") { LabeledContent("Логин", value: session.username) }
                if let mail = account.mail {
                    if let verified = mail.verified {
                        Section("Почта для восстановления") { Text(verified) }
                    }
                    if let pending = mail.pending, !editingAddress {
                        Section("Подтверди почту") {
                            Text("Введи код из письма на \(pending). Он действует 15 минут.")
                            codeField
                            Button("Подтвердить") { run {
                                try await account.request("email/verify", ["code": code], signed: true)
                                code = ""
                                try await account.refresh()
                            } }.disabled(code.isEmpty)
                            Button("Отправить новый код") { run {
                                try await account.request("email/resend", [:], signed: true)
                                message = "Запрошено новое письмо"
                            } }
                            Button("Изменить адрес") { editingAddress = true }
                        }
                    } else if mail.verified == nil || editingAddress {
                        Section("Добавить почту") {
                            Text("Подтверди почту, чтобы восстановить доступ, если забудешь пароль.")
                            emailField
                            SecureField("Текущий пароль", text: $password).textContentType(.password)
                            Button("Получить код") { run {
                                try await account.request("email", ["email": email, "password": password], signed: true)
                                password = ""
                                try await account.refresh()
                                editingAddress = false
                            } }.disabled(email.isEmpty || password.isEmpty)
                        }
                    } else { Button("Изменить адрес") { editingAddress = true } }
                } else {
                    Button("Проверить привязку почты") { run { try await account.refresh() } }
                }
                Button("Выйти", role: .destructive) { run {
                    defer { select(.login) }
                    try await account.signOut()
                } }
            } else if mode == .forgot || mode == .reset {
                Section("Восстановление пароля") {
                    emailField
                    if mode == .reset {
                        codeField
                        SecureField("Новый пароль", text: $password).textContentType(.newPassword)
                        Button("Сменить пароль") { run {
                            try await account.request("email/reset", ["email": email, "code": code, "password": password])
                            select(.login)
                            message = "Пароль изменён. Войди с новым паролем."
                        } }.disabled(password.isEmpty || code.isEmpty || email.isEmpty)
                    }
                    Button(mode == .forgot ? "Получить код" : "Запросить новый код") { run {
                        try await account.request("email/forgot", ["email": email])
                        select(.reset)
                        message = "Если почта привязана к аккаунту, на неё придёт код на 15 минут."
                    } }.disabled(email.isEmpty)
                    Button("Вернуться ко входу") { select(.login) }
                }
            } else {
                Section(mode == .register ? "Регистрация" : "Вход") {
                    TextField("Логин", text: $username).textContentType(.username)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                    if mode == .register { emailField }
                    SecureField("Пароль", text: $password).textContentType(mode == .register ? .newPassword : .password)
                    Button(mode == .register ? "Создать аккаунт" : "Войти") { run {
                        try await account.signIn(name: username, password: password, email: mode == .register ? email : nil)
                        password = ""
                    } }.disabled(username.isEmpty || password.isEmpty || (mode == .register && email.isEmpty))
                    Button(mode == .register ? "Уже есть аккаунт" : "Зарегистрироваться") {
                        select(mode == .register ? .login : .register)
                    }
                    Button("Забыл пароль") { select(.forgot) }
                }
            }
            if busy { ProgressView() }
            if !message.isEmpty { Text(message).font(.footnote) }
        }
        .disabled(busy)
        .navigationTitle("Аккаунт hkotuner")
        .task {
            account.reloadSession()
            guard account.session != nil else { return }
            do { try await account.refresh() } catch { message = error.localizedDescription }
        }
    }

    private var emailField: some View {
        TextField("Электронная почта", text: $email).keyboardType(.emailAddress).textContentType(.emailAddress)
            .textInputAutocapitalization(.never).autocorrectionDisabled()
    }
    private var codeField: some View {
        TextField("Код из письма", text: $code).textContentType(.oneTimeCode)
            .textInputAutocapitalization(.characters).autocorrectionDisabled()
    }
    private func select(_ next: Mode) {
        mode = next
        password = ""
        code = ""
        message = ""
        editingAddress = false
    }
    private func run(_ action: @escaping @MainActor () async throws -> Void) {
        guard !busy else { return }
        busy = true
        message = ""
        Task { @MainActor in
            defer { busy = false }
            do { try await action() } catch { message = error.localizedDescription }
        }
    }
}
