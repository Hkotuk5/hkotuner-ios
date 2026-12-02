import SwiftUI

struct OnlineAccountView: View {
    private let startScreen: Bool
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObservedObject private var sync = DeviceSync.shared
    @State private var username = ""
    @State private var password = ""
    @State private var confirmation = ""
    @State private var registering = false
    @State private var working = false
    @State private var note: String?
    @State private var discordTask: Task<Void, Never>?
    @State private var discordApproval: DiscordApproval?
    @State private var waitingForDiscord = false

    private struct DiscordApproval {
        let flow: OnlineAccount.DiscordFlow
        let profile: OnlineAccount.DiscordProfile
        let linking: Bool
    }

    init(startScreen: Bool = false) {
        self.startScreen = startScreen
    }

    var body: some View {
        List {
            if let current = sync.onlineUsername {
                Section {
                    HStack(spacing: 12) {
                        ListenerAvatar(profile: sync.profile, fallback: String(current.prefix(1)).uppercased(),
                                       size: 36, discordAvatar: sync.discordAvatar)
                        LabeledContent("Аккаунт", value: current)
                    }
                    if sync.syncing {
                        ProgressView("Синхронизация…")
                    } else if let last = sync.lastSync {
                        LabeledContent("Последний обмен", value: last.formatted(date: .abbreviated, time: .shortened))
                    }
                    Button("Выйти", role: .destructive) { signOut() }
                        .disabled(working)
                }
                if sync.community?.canLinkDiscord == true || sync.community?.discordProfile != nil {
                    discordSection(linking: true)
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
                    Text(registering ? "Пароль от 12 символов. Аккаунт синхронизирует медиатеку через интернет."
                        : "При входе локальная медиатека, профиль и итоги объединятся с данными аккаунта.")
                }
                if !registering { discordSection(linking: false) }
                Section {
                    Button("Продолжить без входа") {
                        sync.continueAsGuest()
                        if !startScreen { dismiss() }
                    }
                        .disabled(working)
                } footer: {
                    Text("Локальная медиатека и синхронизация по Wi-Fi доступны без аккаунта.")
                }
            }
            if let message = note ?? sync.error {
                Text(message).font(.footnote).foregroundStyle(.secondary)
            }
        }
        .navigationTitle(startScreen ? "hkotuner" : "Онлайн-аккаунт")
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.18), value: working)
        .onAppear {
            if let current = sync.onlineUsername { username = current }
        }
        .onDisappear { discordTask?.cancel() }
    }

    private func discordSection(linking: Bool) -> some View {
        Section("Discord") {
            if let approval = discordApproval {
                LabeledContent("Аккаунт Discord", value: approval.profile.caption)
                Button("Подтвердить") { confirmDiscord(approval) }
                Button("Отмена", role: .cancel) { cancelDiscord() }
            } else if waitingForDiscord {
                ProgressView("Подтверди доступ в браузере")
                Button("Отмена", role: .cancel) { cancelDiscord() }
            } else if linking, let profile = sync.community?.discordProfile {
                LabeledContent("Подключён", value: profile.caption)
            } else {
                Button(linking ? "Подключить Discord" : "Войти через Discord") { startDiscord(linking: linking) }
                    .disabled(working)
            }
        }
    }

    private func startDiscord(linking: Bool) {
        guard !working else { return }
        working = true
        waitingForDiscord = true
        note = nil
        discordTask = Task {
            do {
                let flow = try await sync.beginDiscord(linking: linking)
                try Task.checkCancellation()
                let opened = await withCheckedContinuation { continuation in
                    openURL(flow.url) { accepted in continuation.resume(returning: accepted) }
                }
                guard opened else { throw OnlineAccount.Failure.discordUnavailable }
                try await waitForDiscord(flow, linking: linking)
            } catch {
                if !Task.isCancelled {
                    working = false
                    waitingForDiscord = false
                    discordTask = nil
                    note = error.localizedDescription
                }
            }
        }
    }

    private func waitForDiscord(_ flow: OnlineAccount.DiscordFlow, linking: Bool) async throws {
        while true {
            try await Task.sleep(nanoseconds: 2_000_000_000)
            let result: OnlineAccount.DiscordResult
            do {
                result = try await OnlineAccount.finishDiscord(flow, confirm: false)
            } catch OnlineAccount.Failure.server {
                continue
            } catch let error as URLError where [.timedOut, .networkConnectionLost, .notConnectedToInternet].contains(error.code) {
                continue
            }
            try Task.checkCancellation()
            switch result {
            case .pending:
                continue
            case .ready(let profile):
                waitingForDiscord = false
                discordTask = nil
                discordApproval = DiscordApproval(flow: flow, profile: profile, linking: linking)
                return
            case .unlinked:
                throw HKError("Этот Discord ещё не привязан. Войди по логину и паролю и подключи Discord в аккаунте.")
            default:
                throw OnlineAccount.Failure.discordUnavailable
            }
        }
    }

    private func confirmDiscord(_ approval: DiscordApproval) {
        discordApproval = nil
        discordTask = Task {
            do {
                let result = try await OnlineAccount.finishDiscord(approval.flow, confirm: true)
                try Task.checkCancellation()
                switch result {
                case .signedIn(let account) where !approval.linking:
                    discordTask = nil
                    working = false
                    try sync.installOnline(account)
                    await sync.sync()
                case .linked where approval.linking:
                    discordTask = nil
                    working = false
                    await sync.refreshOnlineExtras()
                    note = "Discord подключён."
                default:
                    throw OnlineAccount.Failure.discordUnavailable
                }
            } catch {
                if !Task.isCancelled {
                    discordTask = nil
                    working = false
                    note = error.localizedDescription
                }
            }
        }
    }

    private func cancelDiscord() {
        discordTask?.cancel()
        discordTask = nil
        discordApproval = nil
        waitingForDiscord = false
        working = false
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
        password = ""
        confirmation = ""
        Task {
            defer { working = false }
            do {
                try await sync.authenticateOnline(username: name, password: supplied, registering: creating)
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
