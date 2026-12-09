import SwiftUI

/// Selector de apariencia y de tema de color. Se usa en Ajustes y en la bienvenida.
struct AppearanceControls: View {
    @ObservedObject private var settings = AppSettings.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 8) {
                Text("Apariencia").font(.headline)
                HStack(spacing: 14) {
                    ForEach(AppAppearance.allCases) { mode in
                        appearanceCard(mode)
                    }
                }
            }
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Tema de color").font(.headline)
                    Spacer()
                    Text(settings.theme.title).foregroundStyle(.secondary)
                }
                HStack(spacing: 12) {
                    ForEach(AppTheme.allCases) { theme in
                        swatch(theme)
                    }
                }
            }
        }
    }

    private func appearanceCard(_ mode: AppAppearance) -> some View {
        let selected = settings.appearance == mode
        return Button {
            settings.appearance = mode
        } label: {
            VStack(spacing: 6) {
                ZStack {
                    preview(mode)
                    Image(systemName: mode.symbol)
                        .font(.title2)
                        .foregroundStyle(mode == .dark ? Color.white : (mode == .light ? Color.black.opacity(0.75) : settings.theme.color))
                }
                .frame(width: 92, height: 58)
                .clipShape(RoundedRectangle(cornerRadius: 9))
                .overlay(
                    RoundedRectangle(cornerRadius: 9)
                        .strokeBorder(selected ? settings.theme.color : Color.secondary.opacity(0.35),
                                      lineWidth: selected ? 3 : 1)
                )
                Text(mode.title).font(.caption)
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(mode.title)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    @ViewBuilder
    private func preview(_ mode: AppAppearance) -> some View {
        switch mode {
        case .light:
            Color.white
        case .dark:
            Color(white: 0.16)
        case .auto:
            LinearGradient(stops: [.init(color: .white, location: 0.5), .init(color: Color(white: 0.16), location: 0.5)],
                           startPoint: .leading, endPoint: .trailing)
        }
    }

    private func swatch(_ theme: AppTheme) -> some View {
        let selected = settings.theme == theme
        return Button {
            settings.theme = theme
        } label: {
            Circle()
                .fill(theme.color)
                .frame(width: 28, height: 28)
                .overlay {
                    if selected {
                        Image(systemName: "checkmark").font(.caption.bold()).foregroundStyle(.white)
                    }
                }
                .overlay(Circle().strokeBorder(Color.primary.opacity(selected ? 0.55 : 0.12), lineWidth: selected ? 2 : 1).padding(-3))
        }
        .buttonStyle(.plain)
        .help(theme.title)
        .accessibilityLabel(theme.title)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
