import SwiftUI

struct WelcomeAccountView: View {
    @ObservedObject private var sync = DeviceSync.shared

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                Image(systemName: "waveform")
                    .font(.system(size: 48, weight: .semibold)).foregroundStyle(Theme.accent)
                    .accessibilityHidden(true)
                Text("Добро пожаловать в hkotuner")
                    .font(.largeTitle.bold()).accessibilityAddTraits(.isHeader)
                Text("Войди с тем же аккаунтом, что на ПК, чтобы видеть общую статистику и делиться плейлистами.")
                    .foregroundStyle(.secondary)
                VStack(spacing: 12) {
                    NavigationLink { OnlineAccountView(startScreen: true) } label: {
                        Text("Войти").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    NavigationLink { OnlineAccountView(startScreen: true, registering: true) } label: {
                        Text("Создать аккаунт").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    Button("Слушать без аккаунта") { sync.continueAsGuest() }
                }
                .controlSize(.large)
            }
            .padding(28)
            .frame(maxWidth: 520)
            .frame(maxWidth: .infinity)
        }
        .background(ScreenBackground())
    }
}

struct OnlineAccountView: View {
    private let startScreen: Bool
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObservedObject private var sync = DeviceSync.shared
    @State private var username = ""
    @State private var password = ""
    @State private var confirmation = ""
    @State private var registering = false
    @State private var working = false
    @State private var note: String?

    init(startScreen: Bool = false, registering: Bool = false) {
        _registering = State(initialValue: registering)
        self.startScreen = startScreen
    }

    var body: some View {
        List {
            if let current = sync.onlineUsername {
                Section {
                    LabeledContent("Аккаунт", value: current)
                    if sync.syncing {
                        ProgressView("Синхронизация…")
                    } else if let last = sync.lastSync {
                        LabeledContent("Последний обмен", value: last.formatted(date: .abbreviated, time: .shortened))
                    }
                    Button("Синхронизировать статистику") { Task { sync.onlineChanged(); await sync.sync() } }
                        .disabled(sync.syncing)
                    Button("Выйти", role: .destructive) { signOut() }
                        .disabled(working)
                }
            } else {
                Section {
                    TextField("Логин", text: $username)
                        .textContentType(.username)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    SecureField("Пароль", text: $password)
                        .textContentType(registering ? .newPassword : .password)
                        .onSubmit { submit() }
                    if registering {
                        SecureField("Повтори пароль", text: $confirmation)
                            .textContentType(.newPassword)
                            .onSubmit { submit() }
                            .transition(reduceMotion ? .identity : .opacity.combined(with: .offset(y: 6)))
                    }
                    Button(action: submit) {
                        HStack(spacing: 10) {
                            if working { ProgressView().controlSize(.small) }
                            Text(working ? "Подожди…" : (registering ? "Создать аккаунт" : "Войти"))
                        }
                    }
                    .disabled(!canSubmit)
                    Button(registering ? "Уже есть аккаунт" : "Создать аккаунт") { switchForm() }
                        .disabled(working)
                } footer: {
                    Text(registering ? "Логин: 3–24 латинские буквы, цифры или . _ -. Пароль: от 12 символов."
                        : "Статистика и профиль доступны на устройствах аккаунта. Библиотека остаётся на телефоне.")
                }
                Section {
                    Button("Продолжить без входа") {
                        sync.continueAsGuest()
                        if !startScreen { dismiss() }
                    }
                        .disabled(working)
                } footer: {
                    Text("Без входа статистика хранится только на этом iPhone.")
                }
            }
            if let message = note ?? sync.error {
                Text(message).font(.footnote).foregroundStyle(.secondary)
            }
        }
        .navigationTitle(startScreen ? (registering ? "Регистрация" : "Вход в hkotuner") : "Онлайн-аккаунт")
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.18), value: working)
        .onAppear {
            if let current = sync.onlineUsername { username = current }
        }
    }

    private var canSubmit: Bool {
        !working && !username.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !password.isEmpty
            && (!registering || !confirmation.isEmpty)
    }

    private func switchForm() {
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.22)) { registering.toggle() }
        password = ""
        confirmation = ""
        note = nil
    }

    private func submit() {
        guard canSubmit else { return }
        if registering && password != confirmation {
            note = "Пароли не совпадают"
            return
        }
        working = true
        note = nil
        let name = username.trimmingCharacters(in: .whitespacesAndNewlines)
        let supplied = password
        let creating = registering
        Task {
            defer { working = false }
            do {
                try await sync.authenticateOnline(username: name, password: supplied, registering: creating)
                password = ""
                confirmation = ""
                registering = false
                await sync.sync()
            } catch { note = error.localizedDescription }
        }
    }

    private func signOut() {
        working = true
        note = nil
        Task {
            defer { working = false }
            do { try await sync.signOutOnline() }
            catch { note = error.localizedDescription }
        }
    }
}
