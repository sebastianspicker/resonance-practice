import SwiftUI

/// Says what is still on its way, and nothing at all when everything has arrived.
struct TransferStatusBar: View {
    let isOnline: Bool
    let pendingCount: Int
    let failedCount: Int
    let openQueue: () -> Void

    private var status: LifecycleStatus? {
        if failedCount > 0 { return .failed }
        if !isOnline { return .offline }
        return pendingCount > 0 ? .processing : nil
    }

    private var text: String {
        if failedCount > 0 { return String(localized: "\(failedCount) changes not sent") }
        if isOnline { return String(localized: "\(pendingCount) changes being sent") }
        guard pendingCount > 0 else { return String(localized: "Offline. Your work is saved on this device.") }
        return String(localized: "Offline. \(pendingCount) changes are sent later.")
    }

    var body: some View {
        if let status {
            VStack(spacing: 0) {
                SectionRule()
                Button(action: openQueue) {
                    HStack(spacing: AppTheme.Spacing.small) {
                        Image(systemName: status.symbol).accessibilityHidden(true)
                        Text(verbatim: text).multilineTextAlignment(.leading)
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.forward").font(.footnote.weight(.semibold)).accessibilityHidden(true)
                    }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(status.color)
                    .padding(.horizontal, AppTheme.Spacing.standard)
                    .frame(maxWidth: .infinity, minHeight: AppTheme.minimumTarget, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHint("Opens the transfer status")
            }
            .background(AppTheme.paper)
        }
    }
}
