import Foundation
import UIKit

// Draws a practice report in black on white, on as many pages as the text needs.

enum PDFExporter {
    static func export(_ report: PracticeReport, to url: URL) throws {
        // Letter where paper is measured in inches, A4 elsewhere.
        let size = Locale.current.measurementSystem == .us
            ? CGSize(width: 612, height: 792)
            : CGSize(width: 595, height: 842)
        let renderer = UIGraphicsPDFRenderer(bounds: CGRect(origin: .zero, size: size))
        try renderer.writePDF(to: url) { context in
            var page = PageWriter(context: context, size: size)
            page.write(String(localized: "Practice report"), style: .title)
            page.write(report.studentName, style: .heading, spaceBefore: 6)
            page.write(report.courseTitle, style: .body)
            page.write(report.period, style: .meta)
            page.write(String(localized: "\(report.entries.count) entries"), style: .meta)
            for entry in report.entries {
                draw(entry, on: &page)
            }
        }
    }

    private static func draw(_ entry: PracticeReport.Entry, on page: inout PageWriter) {
        // A date must not stay alone at the foot of a page.
        page.keep(110)
        page.rule()
        page.write(entry.date, style: .heading)
        page.write(entry.goal, style: .body, spaceBefore: 4)
        for fact in entry.facts {
            page.write(fact, style: .meta, spaceBefore: 2)
        }
        if let reflection = entry.reflection {
            page.keep(48)
            page.write(String(localized: "Reflection"), style: .label, spaceBefore: 10)
            page.write(reflection, style: .body, spaceBefore: 2)
        }
        for marks in entry.ownMarks {
            page.keep(48)
            page.write(String(localized: "Your marks"), style: .label, spaceBefore: 10)
            marks.forEach { page.write($0) }
        }
        for feedback in entry.feedback {
            page.keep(64)
            page.write(feedback.heading, style: .label, spaceBefore: 10)
            page.write(feedback.verdict, style: .meta, spaceBefore: 2)
            page.write(feedback.comment, style: .body, spaceBefore: 2)
            feedback.marks.forEach { page.write($0) }
        }
        if let note = entry.note {
            page.write(note, style: .meta, spaceBefore: 10)
        }
    }

    /// Keeps line breaks and the joining characters inside emoji; other control characters become spaces.
    static func sanitizeForPDF(_ input: String) -> String {
        let unified = input
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        var result = String.UnicodeScalarView()
        for scalar in unified.unicodeScalars {
            result.append(scalar.properties.generalCategory == .control && scalar != "\n" ? " " : scalar)
        }
        return String(result)
    }
}

private struct PageWriter {
    enum Style {
        case title, heading, label, body, meta

        var attributes: [NSAttributedString.Key: Any] {
            let font: UIFont = switch self {
            case .title: .boldSystemFont(ofSize: 22)
            case .heading: .boldSystemFont(ofSize: 13)
            case .label: .boldSystemFont(ofSize: 11)
            case .body: .systemFont(ofSize: 11)
            case .meta: .systemFont(ofSize: 10)
            }
            let color = self == .meta ? UIColor(white: 0.34, alpha: 1) : UIColor.black
            return [.font: font, .foregroundColor: color]
        }
    }

    private static let margin: CGFloat = 48
    private static let markSide: CGFloat = 14
    private static let markIndent: CGFloat = 22

    private let context: UIGraphicsPDFRendererContext
    private let size: CGSize
    private var pageNumber = 0
    private var y: CGFloat = 0

    private var contentWidth: CGFloat { size.width - 2 * Self.margin }
    /// The page number stands below this line.
    private var bottom: CGFloat { size.height - Self.margin - 20 }

    init(context: UIGraphicsPDFRendererContext, size: CGSize) {
        self.context = context
        self.size = size
        newPage()
    }

    private mutating func newPage() {
        context.beginPage()
        pageNumber += 1
        y = Self.margin
        let footer = String(localized: "Page \(pageNumber)") as NSString
        let attributes = Style.meta.attributes
        let width = footer.size(withAttributes: attributes).width
        footer.draw(at: CGPoint(x: (size.width - width) / 2, y: size.height - Self.margin), withAttributes: attributes)
    }

    /// Starts a new page unless this much height is left.
    mutating func keep(_ height: CGFloat) {
        if bottom - y < height, y > Self.margin { newPage() }
    }

    mutating func rule() {
        y += 14
        context.cgContext.setFillColor(UIColor(white: 0.75, alpha: 1).cgColor)
        context.cgContext.fill(CGRect(x: Self.margin, y: y, width: contentWidth, height: 0.75))
        y += 12
    }

    mutating func write(_ mark: PracticeReport.Mark) {
        keep(30)
        y += 5
        let box = CGRect(x: Self.margin, y: y, width: Self.markSide, height: Self.markSide)
        context.cgContext.setStrokeColor(UIColor.black.cgColor)
        context.cgContext.stroke(box.insetBy(dx: 0.75, dy: 0.75), width: 1.5)
        let letter = mark.letter as NSString
        let attributes: [NSAttributedString.Key: Any] = [
            .font: UIFont.boldSystemFont(ofSize: mark.letter.count > 1 ? 7 : 9), .foregroundColor: UIColor.black
        ]
        let letterSize = letter.size(withAttributes: attributes)
        letter.draw(
            at: CGPoint(x: box.midX - letterSize.width / 2, y: box.midY - letterSize.height / 2),
            withAttributes: attributes)
        write("\(mark.time)  \(mark.note)", style: .body, indent: Self.markIndent)
    }

    /// Draws wrapped text, continuing on new pages line by line when it is taller than the space left.
    mutating func write(_ text: String, style: Style, spaceBefore: CGFloat = 0, indent: CGFloat = 0) {
        let attributes = style.attributes
        let storage = NSTextStorage(string: PDFExporter.sanitizeForPDF(text), attributes: attributes)
        guard storage.length > 0 else { return }
        let layout = NSLayoutManager()
        storage.addLayoutManager(layout)
        let lineHeight = ((attributes[.font] as? UIFont)?.lineHeight ?? 16).rounded(.up)
        y += spaceBefore
        var location = 0
        while location < storage.length {
            if bottom - y < lineHeight { newPage() }
            // Each container takes the whole lines that fit its page; the layout manager continues in the next one.
            let container = NSTextContainer(size: CGSize(width: contentWidth - indent, height: bottom - y))
            container.lineFragmentPadding = 0
            layout.addTextContainer(container)
            let glyphs = layout.glyphRange(for: container)
            guard glyphs.length > 0 else {
                // Nothing fit in the rest of this page: continue on a fresh one, stop only if even that fails.
                if y == Self.margin { return }
                newPage()
                continue
            }
            layout.drawGlyphs(forGlyphRange: glyphs, at: CGPoint(x: Self.margin + indent, y: y))
            y += ceil(layout.usedRect(for: container).height)
            location = NSMaxRange(layout.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil))
        }
    }
}
