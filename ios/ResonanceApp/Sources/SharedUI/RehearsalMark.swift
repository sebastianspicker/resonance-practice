import SwiftUI

// The boxed letter that names a place in a recording, as rehearsal marks do in a printed score.

struct RehearsalMark: View {
    let letter: String
    var isSelected = false
    @ScaledMetric(relativeTo: .footnote) private var side = 26

    var body: some View {
        MarkBox(letter: letter, isSelected: isSelected, side: side)
            .accessibilityHidden(true)
    }
}

/// Drawing shared by the list mark and the marks on a timeline.
struct MarkBox: View {
    let letter: String
    let isSelected: Bool
    let side: CGFloat

    var body: some View {
        Text(verbatim: letter)
            .font(.system(size: side * (letter.count > 1 ? 0.44 : 0.58), weight: .heavy))
            .foregroundStyle(isSelected ? AppTheme.onMark : AppTheme.mark)
            .frame(width: side, height: side)
            .background(isSelected ? AppTheme.mark : AppTheme.paper)
            .overlay { Rectangle().strokeBorder(AppTheme.mark, lineWidth: 2.5) }
    }
}

/// One comment on one place: letter in the margin, time and text beside it. Tapping plays from there.
struct MarkedNote: View {
    let mark: TimelineMark
    var isSelected = false
    var play: (() -> Void)?

    var body: some View {
        if let play {
            Button(action: play) { content }
                .buttonStyle(.plain)
                .accessibilityHint("Plays the recording from here")
        } else {
            content
        }
    }

    private var content: some View {
        HStack(alignment: .top, spacing: 14) {
            RehearsalMark(letter: mark.letter, isSelected: isSelected)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: PlaybackTime.text(mark.timeSeconds))
                    .font(.footnote.monospacedDigit())
                    .foregroundStyle(AppTheme.soft)
                Text(verbatim: mark.note)
                    .font(.body)
                    .foregroundStyle(AppTheme.ink)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, AppTheme.Spacing.medium)
        .frame(minHeight: AppTheme.minimumTarget)
        .background { if isSelected { AppTheme.ground.padding(.horizontal, -AppTheme.Spacing.small) } }
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Mark \(mark.letter) at \(PlaybackTime.text(mark.timeSeconds)): \(mark.note)")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
