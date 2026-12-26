import SwiftUI

struct TunerAccountView: View {
    @Environment(\.dress) private var dress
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

    @Environment(\.scenePhase) private var scenePhase
    @State private var showPassword = false

    var body: some View {
        Form {
            Group {
            if let session = account.session {
                Section("Профиль") { LabeledContent("Логин", value: session.username) }
                if let mail = account.mail {
                    if let verified = mail.verified {
                        Section("Почта для восстановления") { PrivateAddress(address: verified) }
                    }
                    if let pending = mail.pending, !editingAddress {
                        Section("Подтверди почту") {
                            PrivateAddress(address: pending)
                            Text("Введи код из письма. Он действует 15 минут.")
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
                            passwordField("Текущий пароль", type: .password)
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
                        passwordField("Новый пароль", type: .newPassword)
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
                    passwordField("Пароль", type: mode == .register ? .newPassword : .password)
                    Button(mode == .register ? "Создать аккаунт" : "Войти") { run {
                        try await account.signIn(name: username, password: password, email: mode == .register ? email : nil)
                        password = ""
                        showPassword = false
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
            .themedRows()
        }
        .screenBackground()
        .onChange(of: scenePhase) { if $0 != .active { showPassword = false } }
        .onDisappear { showPassword = false }
        .disabled(busy)
        .navigationTitle("Аккаунт hkotuner")
        .task {
            account.reloadSession()
            guard account.session != nil else { return }
            do { try await account.refresh() } catch { message = error.localizedDescription }
        }
    }

    private func passwordField(_ title: String, type: UITextContentType) -> some View {
        HStack {
            Group {
                if showPassword { TextField(title, text: $password) }
                else { SecureField(title, text: $password) }
            }
            .textContentType(type).textInputAutocapitalization(.never).autocorrectionDisabled()
            VisibilityButton(visible: $showPassword, subject: "пароль")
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
        showPassword = false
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

private struct PrivateAddress: View {
    let address: String
    @State private var visible = false
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        HStack {
            Text(visible ? address : "••••••••").accessibilityLabel(visible ? address : "Почта скрыта")
            Spacer()
            VisibilityButton(visible: $visible, subject: "почту")
        }
        .onChange(of: scenePhase) { if $0 != .active { visible = false } }
        .onChange(of: address) { _ in visible = false }
        .onDisappear { visible = false }
    }
}

private struct VisibilityButton: View {
    @Binding var visible: Bool
    let subject: String

    var body: some View {
        Button { visible.toggle() } label: {
            Image(systemName: visible ? "eye.slash" : "eye").frame(minWidth: 44, minHeight: 44)
        }
        .buttonStyle(.borderless)
        .accessibilityLabel((visible ? "Скрыть " : "Показать ") + subject)
    }
}
