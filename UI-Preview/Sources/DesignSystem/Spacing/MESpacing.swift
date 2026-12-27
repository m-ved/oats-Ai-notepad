import CoreGraphics

/// Consistent spacing scale (4, 8, 12, 16, 20, 24, 32, 40, 48) and layout geometry constants.
enum MESpacing {
    static let xxs: CGFloat = 4
    static let xs: CGFloat = 8
    static let sm: CGFloat = 12
    static let md: CGFloat = 16
    static let lg: CGFloat = 20
    static let xl: CGFloat = 24
    static let xxl: CGFloat = 32
    static let xxxl: CGFloat = 40
    static let huge: CGFloat = 48
}

enum MERadius {
    static let xs: CGFloat = 5
    static let sm: CGFloat = 8
    static let md: CGFloat = 10
    static let lg: CGFloat = 14
    static let xl: CGFloat = 18
    static let pill: CGFloat = 999
}

enum MELayout {
    static let sidebarMinWidth: CGFloat = 224
    static let sidebarIdealWidth: CGFloat = 244
    static let sidebarMaxWidth: CGFloat = 276

    static let inspectorMinWidth: CGFloat = 310
    static let inspectorIdealWidth: CGFloat = 352
    static let inspectorMaxWidth: CGFloat = 420

    static let editorReadableMaxWidth: CGFloat = 740
    static let homeReadableMaxWidth: CGFloat = 860

    static let minimumWindowWidth: CGFloat = 980
    static let minimumWindowHeight: CGFloat = 640
}
