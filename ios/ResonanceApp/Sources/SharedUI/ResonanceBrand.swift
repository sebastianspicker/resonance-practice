import SwiftUI

// The Resonance sign: a rehearsal mark with an R. Same geometry as demo/site/brand/mark.svg.

struct ResonanceMark: View {
    var body: some View {
        ResonanceMarkShape()
            .foregroundStyle(AppTheme.ink)
            .aspectRatio(28.0 / 34.0, contentMode: .fit)
            .accessibilityHidden(true)
    }
}

/// Drawn on a 28 by 34 grid; the box is 28 by 28 and the stem continues its left side.
struct ResonanceMarkShape: Shape {
    func path(in rect: CGRect) -> Path {
        let scale = min(rect.width / 28, rect.height / 34)
        func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: rect.minX + x * scale, y: rect.minY + y * scale)
        }
        var box = Path()
        box.move(to: point(1.5, 34))
        box.addLine(to: point(1.5, 1.5))
        box.addLine(to: point(26.5, 1.5))
        box.addLine(to: point(26.5, 26.5))
        box.addLine(to: point(1.5, 26.5))
        var letter = Path()
        letter.move(to: point(9.7, 21.6))
        letter.addLine(to: point(9.7, 6.7))
        letter.addLine(to: point(14.9, 6.7))
        letter.addArc(center: point(14.9, 10.7), radius: 4 * scale, startAngle: .degrees(-90), endAngle: .degrees(90), clockwise: false)
        letter.addLine(to: point(9.7, 14.7))
        letter.move(to: point(14.6, 14.7))
        letter.addLine(to: point(19.2, 21.6))
        var result = box.strokedPath(StrokeStyle(lineWidth: 3 * scale, lineJoin: .miter))
        result.addPath(letter.strokedPath(StrokeStyle(lineWidth: 3.4 * scale, lineJoin: .miter)))
        return result
    }
}

/// Sign and name together. Used where the product introduces itself, not on working screens.
struct ResonanceLockup: View {
    @ScaledMetric(relativeTo: .largeTitle) private var height = 54

    var body: some View {
        HStack(alignment: .top, spacing: height * 0.26) {
            ResonanceMark().frame(height: height)
            Text(verbatim: "Resonance")
                .font(.largeTitle.weight(.bold))
                .foregroundStyle(AppTheme.ink)
                .frame(minHeight: height * 28 / 34)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: "Resonance"))
        .accessibilityAddTraits(.isHeader)
    }
}
