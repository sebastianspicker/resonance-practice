import Foundation

// Writes stored entries out as the text of a report.

extension PracticeReport.Entry {
    init(_ entry: LocalPracticeEntry) {
        var facts = [entry.status.studentLifecycle(isRemoteBacked: entry.remoteUpdatedAt != nil).label]
        if let seconds = entry.durationSeconds, seconds > 0 {
            let duration = Duration.seconds(seconds).formatted(.units(allowed: [.hours, .minutes], width: .wide))
            facts.append(String(localized: "Duration: \(duration)"))
        }
        let recorded = entry.artifacts.reduce(0) { $0 + $1.durationSeconds }
        if recorded > 0 {
            facts.append(String(localized: "Recording length: \(PlaybackTime.text(recorded))"))
        }
        if !entry.tags.isEmpty {
            facts.append(String(localized: "Tags: \(entry.tags.formatted(.list(type: .and)))"))
        }

        let ownMarks = entry.artifacts.sorted { $0.createdAt < $1.createdAt }.compactMap { artifact in
            let marks = TimelineMark.lettered(
                entry.captureMarkers.filter { $0.artifactId == artifact.id }.map { marker in
                    let note = marker.note.map { ": \($0)" } ?? ""
                    return (id: marker.id, timeSeconds: marker.timeSeconds, note: marker.kind.label + note)
                })
            return marks.isEmpty ? nil : marks.map(PracticeReport.Mark.init)
        }

        let feedback = entry.feedback.sorted { $0.createdAt < $1.createdAt }.map { item in
            let date = item.createdAt.formatted(date: .long, time: .omitted)
            return PracticeReport.Feedback(
                heading: String(localized: "Feedback from \(item.teacherName), \(date)"),
                verdict: item.status.displayLabel,
                comment: item.commentsText,
                marks: item.timelineMarks.map(PracticeReport.Mark.init))
        }

        self.init(
            date: entry.practiceDate.formatted(date: .long, time: .shortened),
            goal: entry.goalText,
            facts: facts,
            reflection: entry.notes.flatMap { $0.isEmpty ? nil : $0 },
            ownMarks: ownMarks,
            feedback: feedback,
            // Feedback is loaded when the entry is opened.
            note: entry.status == .reviewed && feedback.isEmpty
                ? String(localized: "The feedback is not on this device. Open the entry to load it.")
                : nil
        )
    }
}

private extension PracticeReport.Mark {
    init(_ mark: TimelineMark) {
        self.init(letter: mark.letter, time: PlaybackTime.text(mark.timeSeconds), note: mark.note)
    }
}
