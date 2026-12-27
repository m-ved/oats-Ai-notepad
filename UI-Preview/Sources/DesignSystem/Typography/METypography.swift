import SwiftUI

/// Restrained native macOS SF Pro typography scale tailored for long-form meeting notes.
enum METypography {
    // Editorial headings (SF Pro Display via .system)
    static let meetingTitle = Font.system(size: 30, weight: .semibold, design: .default)
    static let pageTitle = Font.system(size: 26, weight: .semibold, design: .default)
    static let sectionHeading = Font.system(size: 19, weight: .semibold, design: .default)
    static let subheading = Font.system(size: 15, weight: .semibold, design: .default)

    // Reading & note editor (SF Pro Text)
    static let editorBody = Font.system(size: 15.5, weight: .regular, design: .default)
    static let editorBodyBold = Font.system(size: 15.5, weight: .semibold, design: .default)
    static let transcriptBody = Font.system(size: 14, weight: .regular, design: .default)

    // Interface chrome
    static let sidebarItem = Font.system(size: 13.5, weight: .regular, design: .default)
    static let sidebarItemSelected = Font.system(size: 13.5, weight: .medium, design: .default)
    static let sidebarSection = Font.system(size: 11, weight: .semibold, design: .default)
    static let rowTitle = Font.system(size: 14.5, weight: .medium, design: .default)
    static let rowPreview = Font.system(size: 13, weight: .regular, design: .default)
    static let controlLabel = Font.system(size: 13, weight: .medium, design: .default)

    // Metadata & monospace technical accents
    static let metadata = Font.system(size: 12, weight: .regular, design: .default)
    static let metadataMedium = Font.system(size: 12, weight: .medium, design: .default)
    static let micro = Font.system(size: 11, weight: .medium, design: .default)
    static let monoTimestamp = Font.system(size: 11.5, weight: .medium, design: .monospaced)
    static let monoTimer = Font.system(size: 13, weight: .medium, design: .monospaced)
    static let monoShortcut = Font.system(size: 11, weight: .medium, design: .monospaced)
}
