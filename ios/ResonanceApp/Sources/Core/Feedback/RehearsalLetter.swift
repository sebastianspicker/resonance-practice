import Foundation

// Names marks the way a printed score does: A, B, C … Z, AA, AB, in time order.

enum RehearsalLetter {
    /// Letter for the mark at a zero-based position in chronological order.
    static func letter(at index: Int) -> String {
        precondition(index >= 0, "A mark position cannot be negative")
        var remaining = index
        var letters = ""
        repeat {
            letters = String(UnicodeScalar(UInt8(65 + remaining % 26))) + letters
            remaining = remaining / 26 - 1
        } while remaining >= 0
        return letters
    }
}
