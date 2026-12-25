import SwiftUI

// The page of a guided flow: content that scrolls, and the next step always within reach below it.

enum PracticeStep: Int, CaseIterable {
    case goal = 1, record, submit

    var title: String {
        switch self {
        case .goal: String(localized: "Goal")
        case .record: String(localized: "Recording")
        case .submit: String(localized: "Submission")
        }
    }
}

/// Three ruled columns; the current one is bold, finished ones keep the dark rule.
struct PracticeStepBar: View {
    let current: PracticeStep

    var body: some View {
        HStack(alignment: .top, spacing: 6) {
            ForEach(PracticeStep.allCases, id: \.rawValue) { step in
                VStack(alignment: .leading, spacing: AppTheme.Spacing.small) {
                    Rectangle()
                        .fill(step.rawValue <= current.rawValue ? AppTheme.ink : AppTheme.line)
                        .frame(height: 3)
                    Text(verbatim: step.title)
                        .font(.footnote.weight(step == current ? .semibold : .regular))
                        .foregroundStyle(step == current ? AppTheme.ink : AppTheme.soft)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Step \(current.rawValue) of \(PracticeStep.allCases.count): \(current.title)")
    }
}

struct FlowPage<Content: View, Actions: View>: View {
    /// A new value scrolls back to the top.
    var pageID: String?
    var showsActions = true
    @ViewBuilder let content: () -> Content
    @ViewBuilder let actions: () -> Actions
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    /// At the largest text sizes a fixed bar would leave no room for the content above it.
    private var docksActions: Bool { showsActions && !dynamicTypeSize.isAccessibilitySize }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: AppTheme.Spacing.large) {
                    content()
                    if showsActions, !docksActions { actionStack }
                }
                .frame(maxWidth: AppTheme.readingWidth, alignment: .leading)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 20)
                .padding(.vertical, AppTheme.Spacing.standard)
                .id("top")
            }
            .scrollDismissesKeyboard(.interactively)
            .onChange(of: pageID) { proxy.scrollTo("top", anchor: .top) }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if docksActions {
                VStack(spacing: 0) {
                    SectionRule()
                    actionStack
                        .frame(maxWidth: AppTheme.readingWidth)
                        .padding(.horizontal, 20)
                        .padding(.vertical, 14)
                }
                .background(AppTheme.paper)
            }
        }
        .background(AppTheme.paper.ignoresSafeArea())
        .foregroundStyle(AppTheme.ink)
        .tint(AppTheme.ink)
    }

    private var actionStack: some View {
        VStack(alignment: .leading, spacing: 10) { actions() }
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Small line below an action, such as who can see the entry.
struct FootNote: View {
    let text: LocalizedStringKey

    init(_ text: LocalizedStringKey) { self.text = text }

    var body: some View {
        Text(text)
            .font(.footnote)
            .foregroundStyle(AppTheme.soft)
            .fixedSize(horizontal: false, vertical: true)
    }
}
