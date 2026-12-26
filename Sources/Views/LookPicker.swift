import SwiftUI
import UIKit

/// the ready-made themes as small pages in their own colours
struct ReadyLooks: View {
    @Environment(\.dress) private var dress

    var body: some View {
        let now = ReadyLook.current()?.id
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: 3), spacing: 14) {
            ForEach(ReadyLook.all) { look in
                let on = now == look.id
                Button { look.wear() } label: {
                    VStack(spacing: 6) {
                        LookMiniature(look: look)
                            .frame(height: 84)
                            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                            .overlay {
                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .strokeBorder(on ? Theme.accent : Theme.ink.opacity(0.12), lineWidth: on ? 2.5 : 1)
                            }
                        Text(look.name)
                            .font(.caption.weight(on ? .bold : .medium))
                            .foregroundStyle(on ? Theme.accent : Theme.muted)
                            .lineLimit(1).minimumScaleFactor(0.8)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Тема «\(look.name)»")
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(.vertical, 6)
    }
}

private struct LookMiniature: View {
    let look: ReadyLook

    var body: some View {
        if look.mode == "system" {
            HStack(spacing: 0) {
                page(0x0c0b0a, 0x1b1a17, 0xf3f1ee)
                page(0xf9f6f2, 0xece8e3, 0x191715)
            }
        } else {
            page(look.own?[0] ?? 0x0c0b0a, look.own?[1] ?? 0x1b1a17, look.own?[2] ?? 0xf3f1ee)
        }
    }

    private func page(_ ground: UInt32, _ surface: UInt32, _ ink: UInt32) -> some View {
        let accent = Theme.color(look.accent)
        return VStack(alignment: .leading, spacing: 6) {
            Capsule().fill(Theme.color(ink)).frame(width: 26, height: 4)
            RoundedRectangle(cornerRadius: 6).fill(accent.opacity(0.28))
                .overlay(alignment: .bottomTrailing) { Circle().fill(accent).frame(width: 11, height: 11).padding(4) }
            HStack(spacing: 5) {
                ForEach(0..<2, id: \.self) { _ in RoundedRectangle(cornerRadius: 4).fill(Theme.color(surface)).frame(height: 14) }
            }
            Capsule().fill(accent).frame(height: 3).padding(.trailing, 14)
        }
        .padding(9)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.color(ground))
    }
}

/// the cats; the picked one plays its motion over and over
struct CatPicker: View {
    @Environment(\.dress) private var dress
    @State private var onHome = UIApplication.shared.alternateIconName
    @State private var error: String?

    var body: some View {
        let now = ReadyLook.cat()
        let icon = now == "classic" ? nil : "cat-\(now)"
        VStack(alignment: .leading, spacing: 14) {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 5), spacing: 10) {
                ForEach(Cats.names, id: \.id) { cat in
                    Button { ReadyLook.pick(cat: cat.id) } label: {
                        CatView(cat: cat.id, size: 52, loops: now == cat.id)
                            .padding(3)
                            .overlay {
                                RoundedRectangle(cornerRadius: 15, style: .continuous)
                                    .strokeBorder(now == cat.id ? Theme.accent : .clear, lineWidth: 2.5)
                            }
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Котик «\(cat.name)»")
                    .accessibilityAddTraits(now == cat.id ? .isSelected : [])
                }
            }
            if UIApplication.shared.supportsAlternateIcons {
                Button(onHome == icon ? "Этот котик на экране «Домой»" : "Поставить на экран «Домой»") {
                    Task { @MainActor in
                        do {
                            try await UIApplication.shared.setAlternateIconName(icon)
                            error = nil
                        } catch { self.error = "iPhone не сменил значок: \(error.localizedDescription)" }
                        onHome = UIApplication.shared.alternateIconName
                    }
                }
                .buttonStyle(.borderless)
                .disabled(onHome == icon)
            }
            if let error { Text(error).font(.footnote).foregroundStyle(Theme.muted) }
        }
        .padding(.vertical, 6)
    }
}
