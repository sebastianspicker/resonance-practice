import Foundation

// Places boxed letters above a time axis so that neighbouring marks stay readable.

enum TimelineMarkLayout {
    struct Placement: Equatable {
        /// Horizontal position of the stem, which stands on the exact time.
        let stemX: Double
        /// Row above the axis, 0 being the lowest.
        let row: Int
        /// The box hangs to the left of its stem when it would leave the axis on the right.
        let opensLeft: Bool
    }

    static let maxRows = 3
    static let gap = 3.0

    /// `fractions` must be in ascending order. Marks beyond the last free row share the emptiest one.
    static func place(fractions: [Double], width: Double, boxSide: Double) -> [Placement] {
        var rowEnds = Array(repeating: -Double.infinity, count: maxRows)
        return fractions.map { fraction in
            let stemX = min(max(fraction, 0), 1) * max(width, 0)
            let opensLeft = stemX + boxSide > width
            let start = opensLeft ? stemX - boxSide : stemX
            let row = rowEnds.firstIndex { $0 + gap <= start }
                ?? rowEnds.indices.min { rowEnds[$0] < rowEnds[$1] } ?? 0
            rowEnds[row] = max(rowEnds[row], start + boxSide)
            return Placement(stemX: stemX, row: row, opensLeft: opensLeft)
        }
    }
}
