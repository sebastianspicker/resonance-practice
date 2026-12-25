import SwiftUI

extension View {
    /// The whole 44-point area reacts, not only the word or symbol in it.
    func touchTarget() -> some View {
        frame(minWidth: AppTheme.minimumTarget, minHeight: AppTheme.minimumTarget).contentShape(Rectangle())
    }
}

// The two button forms of the app: one filled main action per screen, outlined buttons for the rest.

struct ActionButtonStyle: ButtonStyle {
    enum Emphasis { case primary, secondary, destructive }

    let emphasis: Emphasis
    let fillsWidth: Bool
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.body.weight(.semibold))
            .multilineTextAlignment(.center)
            .padding(.horizontal, AppTheme.Spacing.standard)
            .padding(.vertical, AppTheme.Spacing.small)
            .frame(maxWidth: fillsWidth ? .infinity : nil, minHeight: fillsWidth ? 52 : AppTheme.minimumTarget)
            .foregroundStyle(foreground)
            .background(background, in: shape)
            .overlay { shape.stroke(border, lineWidth: 1.5) }
            .contentShape(shape)
            .opacity(isEnabled ? (configuration.isPressed ? 0.7 : 1) : 0.4)
    }

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: AppTheme.Radius.control, style: .continuous)
    }

    private var foreground: Color {
        switch emphasis {
        case .primary: AppTheme.paper
        case .secondary: AppTheme.ink
        case .destructive: AppTheme.alert
        }
    }

    private var background: Color { emphasis == .primary ? AppTheme.ink : .clear }

    private var border: Color {
        switch emphasis {
        case .primary, .secondary: AppTheme.ink
        case .destructive: AppTheme.alert
        }
    }
}

extension ButtonStyle where Self == ActionButtonStyle {
    /// The main action of a screen, full width.
    static var primaryAction: ActionButtonStyle { .init(emphasis: .primary, fillsWidth: true) }
    static var primaryCompact: ActionButtonStyle { .init(emphasis: .primary, fillsWidth: false) }
    static var secondaryAction: ActionButtonStyle { .init(emphasis: .secondary, fillsWidth: true) }
    static var secondaryCompact: ActionButtonStyle { .init(emphasis: .secondary, fillsWidth: false) }
    static var destructiveAction: ActionButtonStyle { .init(emphasis: .destructive, fillsWidth: true) }
}

/// Round play and pause control used wherever a recording can be heard.
struct PlayButton: View {
    let isPlaying: Bool
    let action: () -> Void
    @ScaledMetric(relativeTo: .title3) private var side = 52
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Button(action: action) {
            Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                .font(.title3)
                .foregroundStyle(AppTheme.paper)
                .frame(width: side, height: side)
                .background(AppTheme.ink, in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .opacity(isEnabled ? 1 : 0.4)
        .accessibilityLabel(isPlaying ? Text("Pause") : Text("Play"))
    }
}

private struct OutlinedFieldModifier: ViewModifier {
    func body(content: Content) -> some View {
        content
            .foregroundStyle(AppTheme.ink)
            .padding(.horizontal, 14)
            .padding(.vertical, AppTheme.Spacing.medium)
            .frame(maxWidth: .infinity, minHeight: AppTheme.minimumTarget, alignment: .leading)
            .overlay {
                RoundedRectangle(cornerRadius: AppTheme.Radius.control, style: .continuous)
                    .stroke(AppTheme.edge, lineWidth: 1.5)
            }
    }
}

extension View {
    func outlinedField() -> some View { modifier(OutlinedFieldModifier()) }
}
