import SwiftUI

/// An outlined message inside a screen: what happened, what it means, and what can be done about it.
struct Notice<Actions: View>: View {
    enum Kind { case problem, waiting, information }

    let kind: Kind
    let title: String
    var message: String?
    let actions: Actions

    init(_ kind: Kind, title: String, message: String? = nil, @ViewBuilder actions: () -> Actions) {
        self.kind = kind
        self.title = title
        self.message = message
        self.actions = actions()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: AppTheme.Spacing.small) {
            Label { Text(verbatim: title) } icon: { Image(systemName: symbol) }
                .font(.body.weight(.semibold))
                .foregroundStyle(color)
            if let message {
                Text(verbatim: message)
                    .font(.subheadline)
                    .foregroundStyle(AppTheme.ink)
                    .fixedSize(horizontal: false, vertical: true)
            }
            actions
        }
        .padding(.horizontal, AppTheme.Spacing.standard)
        .padding(.vertical, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay {
            RoundedRectangle(cornerRadius: AppTheme.Radius.control, style: .continuous)
                .strokeBorder(color, lineWidth: 2)
        }
        .accessibilityElement(children: .contain)
    }

    private var symbol: String {
        switch kind {
        case .problem: "exclamationmark.triangle.fill"
        case .waiting: "clock"
        case .information: "info.circle"
        }
    }

    private var color: Color {
        switch kind {
        case .problem: AppTheme.alert
        case .waiting: AppTheme.waiting
        case .information: AppTheme.ink
        }
    }
}

extension Notice where Actions == EmptyView {
    init(_ kind: Kind, title: String, message: String? = nil) {
        self.init(kind, title: title, message: message) { EmptyView() }
    }
}
