import SwiftUI
import AppKit

// MARK: - Apariencia (claro / oscuro / automático)

enum AppAppearance: String, CaseIterable, Identifiable {
    case auto, light, dark

    var id: String { rawValue }

    var title: String {
        switch self {
        case .auto: return String(localized: "Automático")
        case .light: return String(localized: "Claro")
        case .dark: return String(localized: "Oscuro")
        }
    }

    var symbol: String {
        switch self {
        case .auto: return "circle.lefthalf.filled"
        case .light: return "sun.max"
        case .dark: return "moon"
        }
    }

    var colorScheme: ColorScheme? {
        switch self {
        case .auto: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }

    var nsAppearance: NSAppearance? {
        switch self {
        case .auto: return nil
        case .light: return NSAppearance(named: .aqua)
        case .dark: return NSAppearance(named: .darkAqua)
        }
    }
}

// MARK: - Temas de color

enum AppTheme: String, CaseIterable, Identifiable {
    case turquesa, azul, violeta, rosa, naranja, verde, grafito

    var id: String { rawValue }

    var title: String {
        switch self {
        case .turquesa: return String(localized: "Turquesa")
        case .azul: return String(localized: "Azul")
        case .violeta: return String(localized: "Violeta")
        case .rosa: return String(localized: "Rosa")
        case .naranja: return String(localized: "Naranja")
        case .verde: return String(localized: "Verde")
        case .grafito: return String(localized: "Grafito")
        }
    }

    var color: Color {
        switch self {
        case .turquesa: return Color(hex: 0x0EA0AA)
        case .azul: return Color(hex: 0x2F6FED)
        case .violeta: return Color(hex: 0x7A4DE0)
        case .rosa: return Color(hex: 0xE0457B)
        case .naranja: return Color(hex: 0xF08A24)
        case .verde: return Color(hex: 0x2FA84F)
        case .grafito: return Color(hex: 0x6B7280)
        }
    }
}

extension Color {
    init(hex: UInt32) {
        self.init(.sRGB,
                  red: Double((hex >> 16) & 0xFF) / 255,
                  green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255,
                  opacity: 1)
    }
}
