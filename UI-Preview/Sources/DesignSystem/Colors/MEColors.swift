import AppKit
import SwiftUI

/// Semantic warm-neutral color tokens for MeetingEngine UI Preview.
/// Adapts automatically across macOS Light Mode (warm paper editorial) and
/// Dark Mode (warm charcoal precision with hairline borders).
enum MEColors {
    private static func dynamic(light: NSColor, dark: NSColor) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let match = appearance.bestMatch(from: [.darkAqua, .aqua])
            return match == .darkAqua ? dark : light
        })
    }

    private static func hex(_ value: UInt32, alpha: CGFloat = 1.0) -> NSColor {
        let r = CGFloat((value >> 16) & 0xFF) / 255.0
        let g = CGFloat((value >> 8) & 0xFF) / 255.0
        let b = CGFloat(value & 0xFF) / 255.0
        return NSColor(srgbRed: r, green: g, blue: b, alpha: alpha)
    }

    // MARK: - Surfaces
    static let canvas = dynamic(light: hex(0xFAF9F5), dark: hex(0x151513))
    static let sidebar = dynamic(light: hex(0xF3F1EB), dark: hex(0x1B1B18))
    static let panel = dynamic(light: hex(0xF7F5EF), dark: hex(0x191916))
    static let elevated = dynamic(light: hex(0xFFFFFF), dark: hex(0x21211E))
    static let subtleSurface = dynamic(light: hex(0xEEECE4), dark: hex(0x252521))
    static let hover = dynamic(light: hex(0xE9E6DC), dark: hex(0x2C2C27))
    static let selected = dynamic(light: hex(0xE2EAE3), dark: hex(0x223027))

    // MARK: - Typography
    static let textPrimary = dynamic(light: hex(0x1C1B18), dark: hex(0xF2F0E8))
    static let textSecondary = dynamic(light: hex(0x5E5B53), dark: hex(0xA9A59B))
    static let textTertiary = dynamic(light: hex(0x8A867C), dark: hex(0x76726A))

    // MARK: - Hairline Borders
    static let borderSubtle = dynamic(light: hex(0x1C1B18, alpha: 0.08), dark: hex(0xFFFFFA, alpha: 0.08))
    static let borderStrong = dynamic(light: hex(0x1C1B18, alpha: 0.15), dark: hex(0xFFFFFA, alpha: 0.15))

    // MARK: - Brand & Semantic Accents (Restrained Forest-Sage)
    static let accent = dynamic(light: hex(0x2E6B47), dark: hex(0x63AD7F))
    static let accentHover = dynamic(light: hex(0x245638), dark: hex(0x74BD90))
    static let accentSoft = dynamic(light: hex(0x2E6B47, alpha: 0.11), dark: hex(0x63AD7F, alpha: 0.16))
    static let accentOnFill = dynamic(light: hex(0xFFFFFF), dark: hex(0x0E1A12))

    // MARK: - AI Distinction (Calm, verifiable, non-gimmicky)
    static let aiSurface = dynamic(light: hex(0xF2F6F2), dark: hex(0x1B241E))
    static let aiBorder = dynamic(light: hex(0x2E6B47, alpha: 0.22), dark: hex(0x63AD7F, alpha: 0.28))

    // MARK: - Status
    static let recording = dynamic(light: hex(0xC93B32), dark: hex(0xE65C52))
    static let recordingSoft = dynamic(light: hex(0xC93B32, alpha: 0.12), dark: hex(0xE65C52, alpha: 0.18))
    static let warning = dynamic(light: hex(0x9F6413), dark: hex(0xE0A045))
    static let warningSoft = dynamic(light: hex(0x9F6413, alpha: 0.12), dark: hex(0xE0A045, alpha: 0.17))
    static let info = dynamic(light: hex(0x355C8C), dark: hex(0x6E9BD4))
    static let infoSoft = dynamic(light: hex(0x355C8C, alpha: 0.12), dark: hex(0x6E9BD4, alpha: 0.17))
    static let highlightWash = dynamic(light: hex(0xF2DF9F, alpha: 0.45), dark: hex(0xD4B14C, alpha: 0.22))

    // MARK: - Speaker Palette (Restrained Editorial Tones)
    static let speakerPalette: [Color] = [
        dynamic(light: hex(0x2E6B47), dark: hex(0x68B384)), // Forest Sage
        dynamic(light: hex(0x355C8C), dark: hex(0x73A2DA)), // Slate Blue
        dynamic(light: hex(0xA4523A), dark: hex(0xDF856B)), // Terracotta
        dynamic(light: hex(0x6C4B86), dark: hex(0xB38DD1)), // Muted Plum
        dynamic(light: hex(0x946A21), dark: hex(0xD9AD5B)), // Warm Ochre
        dynamic(light: hex(0x2A6E73), dark: hex(0x64B6BC))  // Deep Teal
    ]

    static func speakerColor(index: Int) -> Color {
        guard !speakerPalette.isEmpty else { return accent }
        return speakerPalette[abs(index) % speakerPalette.count]
    }
}
