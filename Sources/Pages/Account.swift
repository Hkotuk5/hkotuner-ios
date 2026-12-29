import PhotosUI
import SwiftUI
import WebKit

struct AccountPage: View {
    var body: some View {
        // the first screen has no player under it
        SettingsList(title: "Аккаунт", mini: !DeviceSync.shared.needsAccount) {
            if DeviceSync.shared.onlineUsername == nil { EntryForm() } else { SignedInForm() }
            if !DeviceSync.shared.needsAccount {
                ProfileSection()
                YouTubeSection()
            }
        }
        .task {
            TunerAccount.shared.reloadSession()
            // offline the page still opens; the mail section offers to check again
            if TunerAccount.shared.session != nil { try? await TunerAccount.shared.refresh() }
        }
    }
}

/// one request at a time, and what came of it
@MainActor
@Observable
private final class Errand {
    private(set) var busy = false
    var note = ""

    func run(_ work: @escaping @MainActor () async throws -> Void) {
        guard !busy else { return }
        busy = true
        note = ""
        Task {
            defer { busy = false }
            do { try await work() } catch { note = error.localizedDescription }
        }
    }
}

private struct ErrandNote: View {
    let errand: Errand

    var body: some View {
        if errand.busy { ProgressView() }
        if !errand.note.isEmpty { Text(errand.note).font(.footnote).foregroundStyle(Theme.accent) }
    }
}

private struct Secret: View {
    let title: String
    @Binding var text: String
    var new = false
    @State private var shown = false
    @Environment(\.scenePhase) private var phase

    var body: some View {
        HStack {
            Group { if shown { TextField(title, text: $text) } else { SecureField(title, text: $text) } }
                .textContentType(new ? .newPassword : .password).textInputAutocapitalization(.never).autocorrectionDisabled()
            Button { shown.toggle() } label: { Image(systemName: shown ? "eye.slash" : "eye").frame(minWidth: 44, minHeight: 44) }
                .buttonStyle(.borderless).accessibilityLabel(shown ? "Скрыть пароль" : "Показать пароль")
        }
        .onChange(of: phase) { if phase != .active { shown = false } }
    }
}

private struct MailField: View {
    @Binding var text: String

    var body: some View {
        TextField("Электронная почта", text: $text).keyboardType(.emailAddress).textContentType(.emailAddress)
            .textInputAutocapitalization(.never).autocorrectionDisabled()
    }
}

private struct CodeField: View {
    @Binding var text: String

    var body: some View {
        TextField("Код из письма", text: $text).textContentType(.oneTimeCode)
            .textInputAutocapitalization(.characters).autocorrectionDisabled()
    }
}

/// signing in, a new account, a forgotten password
private struct EntryForm: View {
    private enum Step { case enter, create, forgot, reset }

    @State private var step = Step.enter
    @State private var login = ""
    @State private var mail = ""
    @State private var password = ""
    @State private var code = ""
    @State private var errand = Errand()

    var body: some View {
        let account = TunerAccount.shared
        Section {
            switch step {
            case .enter, .create:
                TextField("Логин", text: $login).textContentType(.username).textInputAutocapitalization(.never).autocorrectionDisabled()
                if step == .create { MailField(text: $mail) }
                Secret(title: "Пароль", text: $password, new: step == .create)
                Button(step == .create ? "Создать аккаунт" : "Войти") {
                    errand.run { try await account.signIn(name: login, password: password, email: step == .create ? mail : nil) }
                }
                .font(.headline)
                .disabled(login.isEmpty || password.isEmpty || (step == .create && mail.isEmpty))
            case .forgot:
                MailField(text: $mail)
                Button("Получить код") { sendCode() }.font(.headline).disabled(mail.isEmpty)
            case .reset:
                CodeField(text: $code)
                Secret(title: "Новый пароль", text: $password, new: true)
                Button("Сменить пароль") {
                    errand.run {
                        _ = try await account.request("email/reset", ["email": mail, "code": code, "password": password])
                        go(.enter)
                        errand.note = "Пароль изменён, теперь войди с новым."
                    }
                }
                .font(.headline)
                .disabled(code.isEmpty || password.isEmpty)
                Button("Прислать новый код") { sendCode() }
            }
            ErrandNote(errand: errand)
        } header: {
            Text(["Вход", "Новый аккаунт", "Восстановление", "Восстановление"][step == .enter ? 0 : step == .create ? 1 : 2])
        } footer: {
            if step == .enter { Text("С аккаунтом медиатека одна на телефоне и компьютере.") }
        }
        .disabled(errand.busy)
        Section {
            if step == .enter {
                Button("Создать аккаунт") { go(.create) }
                Button("Забыл пароль") { go(.forgot) }
            } else {
                Button("Вернуться ко входу") { go(.enter) }
            }
        }
        .disabled(errand.busy)
    }

    private func sendCode() {
        errand.run {
            _ = try await TunerAccount.shared.request("email/forgot", ["email": mail])
            go(.reset)
            errand.note = "Если почта привязана к аккаунту, на неё придёт код. Он действует 15 минут."
        }
    }

    private func go(_ next: Step) {
        step = next
        password = ""
        code = ""
        errand.note = ""
    }
}

private struct SignedInForm: View {
    @State private var mail = ""
    @State private var password = ""
    @State private var code = ""
    @State private var changing = false
    @State private var leaving = false
    @State private var errand = Errand()

    var body: some View {
        let sync = DeviceSync.shared, account = TunerAccount.shared
        Section {
            LabeledContent("Логин", value: sync.onlineUsername ?? "")
            if sync.syncing {
                LabeledContent("Обмен") { ProgressView() }
            } else {
                Button { Task { await sync.sync() } } label: {
                    LabeledContent("Обновить медиатеку", value: sync.lastSync?.formatted(date: .abbreviated, time: .shortened) ?? "")
                }
            }
            if let error = sync.error { Text(error).font(.footnote).foregroundStyle(Theme.muted) }
            Button("Выйти", role: .destructive) { leaving = true }
                .confirmationDialog("Выйти из аккаунта?", isPresented: $leaving, titleVisibility: .visible) {
                    Button("Выйти", role: .destructive) { errand.run { try await account.signOut() } }
                }
        }
        .disabled(errand.busy)
        Section("Почта для восстановления") {
            if let status = account.mail {
                if let verified = status.verified { HiddenMail(mail: verified) }
                if let pending = status.pending, !changing {
                    HiddenMail(mail: pending)
                    CodeField(text: $code)
                    Button("Подтвердить") {
                        errand.run {
                            _ = try await account.request("email/verify", ["code": code], signed: true)
                            code = ""
                            try await account.refresh()
                        }
                    }
                    .disabled(code.isEmpty)
                    Button("Прислать новый код") {
                        errand.run {
                            _ = try await account.request("email/resend", [:], signed: true)
                            errand.note = "Письмо отправлено. Код действует 15 минут."
                        }
                    }
                    Button("Другой адрес") { changing = true }
                } else if status.verified == nil || changing {
                    MailField(text: $mail)
                    Secret(title: "Пароль от аккаунта", text: $password)
                    Button("Получить код") {
                        errand.run {
                            _ = try await account.request("email", ["email": mail, "password": password], signed: true)
                            password = ""
                            changing = false
                            try await account.refresh()
                        }
                    }
                    .disabled(mail.isEmpty || password.isEmpty)
                } else {
                    Button("Изменить адрес") { changing = true }
                }
            } else {
                Button("Проверить почту") { errand.run { try await account.refresh() } }
            }
            ErrandNote(errand: errand)
        }
        .disabled(errand.busy)
    }
}

/// an address stays hidden until it is asked for
private struct HiddenMail: View {
    let mail: String
    @State private var shown = false
    @Environment(\.scenePhase) private var phase

    var body: some View {
        HStack {
            Text(shown ? mail : "••••••••").accessibilityLabel(shown ? mail : "Почта скрыта")
            Spacer()
            Button { shown.toggle() } label: { Image(systemName: shown ? "eye.slash" : "eye").frame(minWidth: 44, minHeight: 44) }
                .buttonStyle(.borderless).accessibilityLabel(shown ? "Скрыть почту" : "Показать почту")
        }
        .onChange(of: phase) { if phase != .active { shown = false } }
    }
}

private struct ProfileSection: View {
    @State private var name = ""
    @State private var photo: PhotosPickerItem?
    @State private var note: String?

    var body: some View {
        let profile = DeviceSync.shared.profile
        Section("Профиль") {
            HStack(spacing: 14) {
                PhotosPicker(selection: $photo, matching: .images) { Avatar(size: 56) }
                    .buttonStyle(.borderless).accessibilityLabel("Выбрать фото")
                TextField("Имя", text: $name).submitLabel(.done).onSubmit { save(avatar: profile?.avatar) }
                if !name.isEmpty, name != profile?.name { Button("Сохранить") { save(avatar: profile?.avatar) }.buttonStyle(.borderless) }
            }
            .onChange(of: profile?.name, initial: true) { name = profile?.name ?? "" }
            .task(id: photo) {
                guard let photo else { return }
                if let data = try? await photo.loadTransferable(type: Data.self), let jpeg = squareJPEG(data, side: 256) {
                    save(avatar: "data:image/jpeg;base64," + jpeg.base64EncodedString())
                } else {
                    note = "Фото не открылось"
                }
                self.photo = nil
            }
            if profile?.avatar != nil { Button("Убрать фото", role: .destructive) { save(avatar: nil) } }
            if let note { Text(note).font(.footnote).foregroundStyle(Theme.accent) }
        }
    }

    private func save(avatar: String?) {
        let typed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            try DeviceSync.shared.saveProfile(name: typed.isEmpty ? DeviceSync.shared.profile?.name ?? "Слушатель" : typed, avatar: avatar)
            note = nil
        } catch { note = error.localizedDescription }
    }
}

private struct YouTubeSection: View {
    @State private var leaving = false

    var body: some View {
        let account = YTAccount.shared
        Section {
            if account.isSignedIn {
                LabeledContent("Аккаунт", value: account.name ?? "YouTube Music")
                Button { Task { await account.importLibrary(into: LibraryStore.shared) } } label: {
                    if let step = account.importing { HStack { ProgressView(); Text(step).lineLimit(1) } } else { Text("Перенести лайки и плейлисты") }
                }
                .disabled(account.importing != nil)
                Button("Выйти", role: .destructive) { leaving = true }
                    .confirmationDialog("Выйти из YouTube Music?", isPresented: $leaving, titleVisibility: .visible) {
                        Button("Выйти", role: .destructive) { account.signOut() }
                    } message: { Text("Перенесённое останется в медиатеке.") }
            } else {
                Button("Войти в YouTube Music") { Router.shared.sheet = .googleSignIn }
            }
            if let note = account.note { Text(note).font(.footnote).foregroundStyle(Theme.accent) }
        } header: { Text("YouTube Music") } footer: {
            Text("Необязательно. Со входом на главной будут твои подборки, а лайки можно перенести сюда.")
        }
    }
}

/// Google's own page: the password is typed there, the app keeps only the
/// cookies youtube.com leaves (YTAuth, in the Keychain)
struct GoogleSignIn: View {
    @State private var loading = true
    @State private var finishing = false
    @State private var attempt = 0
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            GooglePage(loading: $loading, onSignedIn: finish)
                .id(attempt)
                .overlay { if finishing { ProgressView("Вхожу…").padding(24).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18)) } }
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    Text("Пароль вводится на странице Google, приложение его не видит.")
                        .font(.footnote).padding(12).frame(maxWidth: .infinity).background(.bar)
                }
                .navigationTitle("Вход в YouTube Music")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Отмена") { dismiss() } }
                    ToolbarItem(placement: .primaryAction) {
                        if loading { ProgressView() } else {
                            Button { attempt += 1 } label: { Image(systemName: "arrow.clockwise") }.accessibilityLabel("Начать заново")
                        }
                    }
                }
        }
    }

    private func finish(_ header: String) {
        guard !finishing else { return }
        finishing = true
        Task {
            let ok = await YTAccount.shared.signedIn(with: header)
            finishing = false
            guard ok else { attempt += 1; return }
            dismiss()
            await HomeFeed.shared.load(force: true)
        }
    }
}

private struct GooglePage: UIViewRepresentable {
    /// the sign-in YouTube Music itself starts, ending on music.youtube.com
    static let start: URL = {
        var next = URLComponents(string: "https://www.youtube.com/signin")!
        next.queryItems = [URLQueryItem(name: "action_handle_signin", value: "true"), URLQueryItem(name: "app", value: "desktop"),
                           URLQueryItem(name: "next", value: "https://music.youtube.com/")]
        var login = URLComponents(string: "https://accounts.google.com/ServiceLogin")!
        login.queryItems = [URLQueryItem(name: "service", value: "youtube"), URLQueryItem(name: "passive", value: "true"),
                            URLQueryItem(name: "continue", value: next.url!.absoluteString)]
        return login.url!
    }()

    @Binding var loading: Bool
    let onSignedIn: (String) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        let web = WKWebView(frame: .zero, configuration: config)
        web.navigationDelegate = context.coordinator
        web.allowsBackForwardNavigationGestures = true
        web.load(URLRequest(url: Self.start))
        return web
    }

    func updateUIView(_ view: WKWebView, context: Context) { context.coordinator.page = self }

    @MainActor
    final class Coordinator: NSObject, WKNavigationDelegate {
        var page: GooglePage
        private var done = false

        init(_ page: GooglePage) { self.page = page }

        func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) { page.loading = true }
        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { page.loading = false }
        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { page.loading = false }

        /// signed in once youtube.com has the account's cookies
        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            page.loading = false
            guard !done, let host = webView.url?.host?.lowercased(), host == "youtube.com" || host.hasSuffix(".youtube.com") else { return }
            webView.configuration.websiteDataStore.httpCookieStore.getAllCookies { [weak self] cookies in
                guard let self, !self.done, let header = YTAuth.header(from: cookies) else { return }
                self.done = true
                self.page.onSignedIn(header)
            }
        }
    }
}
