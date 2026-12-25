import SwiftUI
import UIKit

/// SwiftUI can block a swipe that would close a sheet, but not say that one was tried. UIKit can.
struct SwipeDismissGuard: UIViewControllerRepresentable {
    let isActive: Bool
    let onAttempt: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIViewController(context: Context) -> UIViewController { UIViewController() }

    func updateUIViewController(_ controller: UIViewController, context: Context) {
        let coordinator = context.coordinator
        coordinator.onAttempt = onAttempt
        let isActive = isActive
        // The sheet's controller is only reachable once this one is in the hierarchy.
        Task { @MainActor in
            var root = controller
            while let parent = root.parent { root = parent }
            guard root.presentingViewController != nil, let sheet = root.presentationController else { return }
            coordinator.attach(to: sheet, isActive: isActive)
        }
    }

    @MainActor
    final class Coordinator: NSObject, UIAdaptivePresentationControllerDelegate {
        var onAttempt: () -> Void = {}
        private weak var original: (any UIAdaptivePresentationControllerDelegate)?

        /// SwiftUI's own delegate is put back as soon as there is nothing to lose.
        func attach(to sheet: UIPresentationController, isActive: Bool) {
            if isActive, sheet.delegate !== self {
                original = sheet.delegate
                sheet.delegate = self
            } else if !isActive, sheet.delegate === self {
                sheet.delegate = original
            }
        }

        func presentationControllerShouldDismiss(_ presentationController: UIPresentationController) -> Bool { false }

        func presentationControllerDidAttemptToDismiss(_ presentationController: UIPresentationController) {
            onAttempt()
        }
    }
}
