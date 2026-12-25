import Foundation

// Everything a PDF report says, already written out, so that drawing needs no stored objects.

struct PracticeReport {
    struct Mark {
        let letter: String
        let time: String
        let note: String
    }

    struct Feedback {
        let heading: String
        let verdict: String
        let comment: String
        let marks: [Mark]
    }

    struct Entry {
        let date: String
        let goal: String
        /// Status, lengths and tags, one line each.
        let facts: [String]
        let reflection: String?
        /// Marks the student set while filming, one list per video.
        let ownMarks: [[Mark]]
        let feedback: [Feedback]
        /// Says what is missing from this entry.
        let note: String?
    }

    let studentName: String
    let courseTitle: String
    let period: String
    let entries: [Entry]
}
