import SwiftUI

extension Color {
    init(hex: UInt32) {
        self.init(.sRGB,
                  red: Double((hex >> 16) & 0xFF) / 255,
                  green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255,
                  opacity: 1)
    }
    static let monoBg = Color(hex: 0x0F172A)
    static let monoCard = Color(hex: 0x0B1224)
    static let monoBar = Color(hex: 0x1E293B)
    static let monoBorder = Color(hex: 0x334155)
    static let monoMuted = Color(hex: 0x64748B)
    static let monoGreen = Color(hex: 0x22C55E)
    static let monoYellow = Color(hex: 0xFACC15)
    static let monoRed = Color(hex: 0xEF4444)
    static let monoIdle = Color(hex: 0x475569)
    static let monoAccent = Color(hex: 0xFFC107)   // brand yellow
    static let monoOnAccent = Color(hex: 0x0F172A) // dark text on yellow
}
