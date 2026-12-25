import SwiftUI

// Design tokens. Surfaces, text and buttons are black, white and grey; colour always means something.
// DESIGN.md explains the rules and lists the contrast ratios.

enum AppTheme {
    // MARK: - Surfaces and text

    static let paper = Color(light: 0xFFFFFF, dark: 0x000000)
    /// Selected rows and quiet areas.
    static let ground = Color(light: 0xF2F2F2, dark: 0x1A1A1A)
    static let ink = Color(light: 0x000000, dark: 0xFFFFFF)
    static let soft = Color(light: 0x565656, dark: 0xABABAB)
    /// Dividers. Never the only sign that something can be tapped.
    static let line = Color(light: 0xCFCFCF, dark: 0x3D3D3D)
    /// Borders of fields and controls (at least 3:1 against paper and ground).
    static let edge = Color(light: 0x767676, dark: 0x8C8C8C)

    // MARK: - Meaning (always next to a word or a letter)

    /// Marks in a recording, and nothing else.
    static let mark = Color(light: 0x0A3FD1, dark: 0x8FB0FF)
    static let onMark = Color(light: 0xFFFFFF, dark: 0x000000)
    /// Recording in progress, failures and destructive actions.
    static let alert = Color(light: 0xC4161C, dark: 0xFF7A73)
    /// The same red on a filled button, whose ground is inverted.
    static let recordDot = Color(light: 0xFF7A73, dark: 0xC4161C)
    static let waiting = Color(light: 0x8A5300, dark: 0xFFB84D)
    static let reviewed = Color(light: 0x0B6B3A, dark: 0x5FD08F)

    enum Spacing {
        static let tight: CGFloat = 4
        static let small: CGFloat = 8
        static let medium: CGFloat = 12
        static let standard: CGFloat = 16
        static let large: CGFloat = 24
        static let xLarge: CGFloat = 32
    }

    enum Radius {
        /// Buttons, fields and notices. Marks keep square corners; sections have no box at all.
        static let control: CGFloat = 8
    }

    /// Smallest comfortable touch target.
    static let minimumTarget: CGFloat = 44
    /// Longest comfortable line of reading text.
    static let readingWidth: CGFloat = 640
    /// From this width a teacher sees queue, recording and feedback side by side.
    static let reviewWorkspaceWidth: CGFloat = 1_100
}

struct SectionRule: View {
    var body: some View {
        Rectangle().fill(AppTheme.line).frame(height: 1).accessibilityHidden(true)
    }
}

struct PaneDivider: View {
    var body: some View {
        Rectangle().fill(AppTheme.line).frame(width: 1).accessibilityHidden(true)
    }
}

/// Heading of a section inside a screen.
struct SectionHeading: View {
    let title: LocalizedStringKey

    init(_ title: LocalizedStringKey) { self.title = title }

    var body: some View {
        Text(title)
            .font(.headline)
            .foregroundStyle(AppTheme.ink)
            .accessibilityAddTraits(.isHeader)
    }
}

private struct RuledSectionModifier: ViewModifier {
    func body(content: Content) -> some View {
        VStack(alignment: .leading, spacing: AppTheme.Spacing.standard) {
            SectionRule()
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

extension View {
    /// Separates a section from the one above with a rule instead of a card.
    func ruledSection() -> some View { modifier(RuledSectionModifier()) }
}

extension Color {
    init(light: UInt32, dark: UInt32) {
        self.init(uiColor: UIColor { traits in
            UIColor(hex: traits.userInterfaceStyle == .dark ? dark : light)
        })
    }
}

private extension UIColor {
    convenience init(hex: UInt32) {
        self.init(
            red: CGFloat((hex >> 16) & 0xFF) / 255,
            green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255,
            alpha: 1
        )
    }
}
