import SwiftUI

// A plain time axis for one recording, with the played part, the position and the lettered marks.

struct TimelineMark: Identifiable, Equatable {
    let id: String
    let letter: String
    let timeSeconds: Int
    let note: String
}

extension TimelineMark {
    /// Letters marks in time order. `items` may arrive in any order.
    static func lettered(_ items: [(id: String, timeSeconds: Int, note: String)]) -> [TimelineMark] {
        items
            .sorted { ($0.timeSeconds, $0.id) < ($1.timeSeconds, $1.id) }
            .enumerated()
            .map { index, item in
                TimelineMark(
                    id: item.id,
                    letter: RehearsalLetter.letter(at: index),
                    timeSeconds: item.timeSeconds,
                    note: item.note
                )
            }
    }
}

struct RecordingTimeline: View {
    let currentTime: TimeInterval
    let duration: TimeInterval
    var marks: [TimelineMark] = []
    var selectedMarkID: String?
    var onSeek: ((TimeInterval) -> Void)?
    var onSelectMark: ((TimelineMark) -> Void)?

    @ScaledMetric(relativeTo: .footnote) private var boxSide = 26
    @State private var width: CGFloat = 0
    /// Resets by itself, also when a scroll view takes the gesture over.
    @GestureState private var scrubFraction: Double?

    private static let railHeight: CGFloat = 4
    private static let stem: CGFloat = 14
    private static let touchHeight: CGFloat = 44

    private var fraction: Double {
        if let scrubFraction { return scrubFraction }
        guard duration > 0, currentTime.isFinite else { return 0 }
        return min(max(currentTime / duration, 0), 1)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            GeometryReader { proxy in
                let placements = placements(width: proxy.size.width)
                ZStack(alignment: .topLeading) {
                    axis(width: proxy.size.width, top: axisTop)
                    ForEach(Array(zip(marks, placements)), id: \.0.id) { mark, placement in
                        markPin(mark, placement: placement)
                    }
                }
            }
            .frame(height: axisTop + Self.touchHeight / 2 + Self.railHeight)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
            HStack {
                Text(verbatim: PlaybackTime.text(fraction * max(duration, 0)))
                Spacer()
                Text(verbatim: PlaybackTime.text(duration))
            }
            .font(.footnote.monospacedDigit())
            .foregroundStyle(AppTheme.soft)
            .accessibilityHidden(true)
        }
    }

    /// Space for as many rows of boxes as the marks need above the axis; none without marks.
    private var axisTop: CGFloat {
        guard !marks.isEmpty else { return Self.touchHeight / 2 }
        let rows = (placements(width: width).map(\.row).max() ?? 0) + 1
        return max(CGFloat(rows) * (boxSide + 3) + Self.stem, Self.touchHeight / 2)
    }

    private func placements(width: CGFloat) -> [TimelineMarkLayout.Placement] {
        TimelineMarkLayout.place(
            fractions: marks.map { duration > 0 ? Double($0.timeSeconds) / duration : 0 },
            width: Double(width),
            boxSide: Double(boxSide)
        )
    }

    private func axis(width: CGFloat, top: CGFloat) -> some View {
        ZStack(alignment: .leading) {
            Rectangle().fill(AppTheme.line).frame(height: Self.railHeight)
            Rectangle().fill(AppTheme.ink).frame(width: width * fraction, height: Self.railHeight)
            Rectangle().fill(AppTheme.ink).frame(width: 4, height: 20)
                .offset(x: min(max(width * fraction - 2, 0), max(width - 4, 0)))
        }
        .frame(width: width, height: Self.touchHeight)
        .contentShape(Rectangle())
        .gesture(scrub(width: width), including: onSeek == nil ? .none : .all)
        .offset(y: top - Self.touchHeight / 2)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Position in the recording")
        .accessibilityValue("\(PlaybackTime.text(currentTime)) of \(PlaybackTime.text(duration))")
        .accessibilityAdjustableAction { direction in
            guard let onSeek else { return }
            let step: TimeInterval = direction == .increment ? 5 : -5
            onSeek(min(max(currentTime + step, 0), max(duration, 0)))
        }
    }

    private func scrub(width: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .updating($scrubFraction) { value, fraction, _ in
                fraction = position(at: value.location.x, width: width)
            }
            .onEnded { value in
                if let fraction = position(at: value.location.x, width: width) { onSeek?(fraction * duration) }
            }
    }

    private func position(at x: CGFloat, width: CGFloat) -> Double? {
        width > 0 && duration > 0 ? min(max(x / width, 0), 1) : nil
    }

    private func markPin(_ mark: TimelineMark, placement: TimelineMarkLayout.Placement) -> some View {
        let isSelected = mark.id == selectedMarkID
        let boxTop = axisTop - Self.stem - boxSide - CGFloat(placement.row) * (boxSide + 3)
        return Button { onSelectMark?(mark) } label: {
            ZStack(alignment: placement.opensLeft ? .topTrailing : .topLeading) {
                Rectangle().fill(AppTheme.mark).frame(width: 2.5, height: axisTop - boxTop)
                MarkBox(letter: mark.letter, isSelected: isSelected, side: boxSide)
            }
            .contentShape(Rectangle().inset(by: -9))
        }
        .buttonStyle(.plain)
        .disabled(onSelectMark == nil)
        .offset(x: placement.opensLeft ? placement.stemX - boxSide : placement.stemX, y: boxTop)
        .zIndex(isSelected ? 1 : 0)
        .accessibilityLabel("Mark \(mark.letter) at \(PlaybackTime.text(mark.timeSeconds)): \(mark.note)")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// Real microphone level of the last seconds while recording. Shows nothing invented.
struct MicrophoneLevelMeter: View {
    let level: Double
    let isRecording: Bool
    @State private var history: [Double] = []
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let sampleCount = 72

    var body: some View {
        Canvas { context, size in
            if reduceMotion {
                let width = size.width * (isRecording ? level : 0)
                context.fill(Path(CGRect(x: 0, y: size.height - 16, width: width, height: 12)), with: .color(AppTheme.ink))
            } else {
                let step = size.width / CGFloat(Self.sampleCount)
                for (index, value) in history.enumerated() {
                    let height = max(2, (size.height - 4) * value)
                    let slot = CGFloat(Self.sampleCount - history.count + index)
                    let bar = CGRect(x: slot * step, y: size.height - 4 - height, width: max(1.5, step * 0.55), height: height)
                    context.fill(Path(bar), with: .color(AppTheme.ink))
                }
            }
            context.fill(Path(CGRect(x: 0, y: size.height - 4, width: size.width, height: 4)), with: .color(AppTheme.ink))
        }
        .frame(height: 84)
        .onChange(of: level) { _, newLevel in
            guard isRecording else { return }
            history.append(newLevel)
            if history.count > Self.sampleCount { history.removeFirst(history.count - Self.sampleCount) }
        }
        .onChange(of: isRecording) { _, recording in if recording { history.removeAll() } }
        .accessibilityHidden(true)
    }
}
