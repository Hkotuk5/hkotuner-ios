import SwiftUI

struct LookPage: View {
    @State private var wardrobe = Wardrobe.shared
    @AppStorage("accent") private var accent = "amber"
    @AppStorage("accent.custom") private var custom = "#f0a640"
    @AppStorage("appearance") private var appearance = "dark"

    var body: some View {
        SettingsList(title: "Оформление") {
            Section("Темы") {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: 3), spacing: 14) {
                    ForEach(ReadyLook.all) { look in
                        let on = wardrobe.look?.id == look.id
                        Button { Haptic.select(); wardrobe.wear(look) } label: {
                            VStack(spacing: 6) {
                                LookPicture(look: look)
                                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                                    .overlay {
                                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                                            .strokeBorder(on ? Theme.accent : Theme.ink.opacity(0.12), lineWidth: on ? 3 : 1)
                                    }
                                Text(look.name).font(.caption.weight(on ? .bold : .medium)).lineLimit(1).minimumScaleFactor(0.8)
                            }
                        }
                        .buttonStyle(Press())
                        .accessibilityLabel("Тема «\(look.name)»")
                        .accessibilityAddTraits(on ? .isSelected : [])
                    }
                }
                .padding(.vertical, 8)
            }
            Section("Свои цвета") {
                Picker("Фон", selection: Binding(get: { appearance }, set: { choose(mode: $0) })) {
                    Text("Тёмный").tag("dark")
                    Text("Светлый").tag("light")
                    Text("Как в системе").tag("system")
                }
                HStack(spacing: 0) {
                    ForEach(Theme.accents, id: \.id) { item in
                        Button { Haptic.select(); paint(item.id) } label: {
                            Circle().fill(item.color).frame(width: 28, height: 28)
                                .overlay { if Theme.accentID(accent) == item.id { Circle().strokeBorder(Theme.ink, lineWidth: 2.5).padding(-5) } }
                                .frame(maxWidth: .infinity, minHeight: 44)
                        }
                        .buttonStyle(Press())
                        .accessibilityLabel(item.name)
                        .accessibilityAddTraits(Theme.accentID(accent) == item.id ? .isSelected : [])
                    }
                }
                ColorPicker("Другой цвет", selection: Binding(get: { Theme.color("custom", custom: custom) }, set: {
                    if let hex = Theme.hex($0) { custom = hex; paint("custom") }
                }), supportsOpacity: false)
                Toggle("Цвет по обложке песни", isOn: $wardrobe.fromCover)
            }
            Section("Котик") { CatPicker() }
        }
    }

    private func paint(_ id: String) {
        accent = id
        wardrobe.reload()
    }

    /// a plain ground takes the ready theme off
    private func choose(mode: String) {
        appearance = mode
        UserDefaults.standard.removeObject(forKey: "look")
        wardrobe.reload()
    }
}

/// a small page in the theme's own colours
private struct LookPicture: View {
    let look: ReadyLook

    var body: some View {
        HStack(spacing: 0) {
            if look.mode == "system" {
                page(0x0c0b0a, 0x1b1a17, 0xf3f1ee)
                page(0xf9f6f2, 0xece8e3, 0x191715)
            } else {
                page(look.own?[0] ?? 0x0c0b0a, look.own?[1] ?? 0x1b1a17, look.own?[2] ?? 0xf3f1ee)
            }
        }
        .frame(height: 96)
    }

    private func page(_ ground: UInt32, _ surface: UInt32, _ ink: UInt32) -> some View {
        let accent = Theme.color(look.accent)
        return VStack(alignment: .leading, spacing: 6) {
            Capsule().fill(Theme.color(ink)).frame(width: 26, height: 4)
            RoundedRectangle(cornerRadius: 6).fill(accent.opacity(0.28))
                .overlay(alignment: .bottomTrailing) { Circle().fill(accent).frame(width: 11, height: 11).padding(4) }
            RoundedRectangle(cornerRadius: 4).fill(Theme.color(surface)).frame(height: 14)
            Capsule().fill(accent).frame(height: 3).padding(.trailing, 14)
        }
        .padding(9)
        .background(Theme.color(ground))
    }
}

private struct CatPicker: View {
    @State private var onHome = UIApplication.shared.alternateIconName
    @State private var error: String?

    var body: some View {
        let now = Wardrobe.shared.cat
        let icon = now == "classic" ? nil : "cat-\(now)"
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 5), spacing: 10) {
            ForEach(Cats.names, id: \.id) { cat in
                Button { Haptic.select(); Wardrobe.shared.pick(cat: cat.id) } label: {
                    CatView(cat: cat.id, size: 52, loops: now == cat.id)
                        .padding(3)
                        .overlay {
                            if now == cat.id { RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Theme.accent, lineWidth: 2.5) }
                        }
                }
                .buttonStyle(Press())
                .accessibilityLabel("Котик «\(cat.name)»")
                .accessibilityAddTraits(now == cat.id ? .isSelected : [])
            }
        }
        .padding(.vertical, 8)
        if UIApplication.shared.supportsAlternateIcons {
            Button(onHome == icon ? "Этот котик на экране «Домой»" : "Поставить на экран «Домой»") {
                Task {
                    do { try await UIApplication.shared.setAlternateIconName(icon); error = nil } catch { self.error = error.localizedDescription }
                    onHome = UIApplication.shared.alternateIconName
                }
            }
            .disabled(onHome == icon)
        }
        if let error { Text(error).font(.footnote).foregroundStyle(Theme.muted) }
    }
}
