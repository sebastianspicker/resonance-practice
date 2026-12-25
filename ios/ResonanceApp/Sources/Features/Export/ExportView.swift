import SwiftData
import SwiftUI

// Turns the entries of one course and period into a PDF that the student can share.

struct ExportView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var authManager: AuthManager
    @Query(sort: \LocalCourse.title) private var courses: [LocalCourse]
    @State private var selectedCourseID: String?
    @State private var startDate = Calendar.current.date(byAdding: .day, value: -30, to: Date()) ?? Date()
    @State private var endDate = Date()
    @State private var includesDrafts = false
    @State private var exportURL: URL?
    @State private var problem: String?

    init(courseId: String?) {
        _selectedCourseID = State(initialValue: courseId)
    }

    private var studentCourses: [LocalCourse] { courses.filter { $0.roleInCourse == "student" } }

    /// The preselected course, or the first one when a teaching course or none was selected.
    private var course: LocalCourse? {
        studentCourses.first { $0.id == selectedCourseID } ?? studentCourses.first
    }

    var body: some View {
        let found = entriesInRange()
        let drafts = found.filter { $0.status == .draft }.count
        let included = includesDrafts ? found : found.filter { $0.status != .draft }
        NavigationStack {
            FlowPage {
                courseChoice
                periodChoice
                VStack(alignment: .leading, spacing: AppTheme.Spacing.medium) {
                    SectionHeading("In this report")
                    Text("\(included.count) entries").font(.title2.weight(.bold))
                    if !includesDrafts, drafts > 0 {
                        Text("\(drafts) drafts are not included.").foregroundStyle(AppTheme.soft)
                    }
                    Toggle("Include drafts", isOn: $includesDrafts)
                        .tint(AppTheme.reviewed)
                }
                .ruledSection()
                if let problem {
                    Notice(.problem, title: String(localized: "PDF not created"), message: problem)
                }
            } actions: {
                if let exportURL {
                    ShareLink("Share PDF", item: exportURL)
                        .buttonStyle(.primaryAction)
                } else {
                    Button("Create PDF") { generate(included) }
                        .buttonStyle(.primaryAction)
                        .disabled(included.isEmpty)
                }
            }
            .navigationTitle("Export")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
        .onChange(of: course?.id) { discardExport() }
        .onChange(of: startDate) { _, start in
            if endDate < start { endDate = start }
            discardExport()
        }
        .onChange(of: endDate) { discardExport() }
        .onChange(of: includesDrafts) { discardExport() }
        // The report holds private reflections; it does not outlive this sheet.
        .onDisappear(perform: discardExport)
    }

    @ViewBuilder private var courseChoice: some View {
        if studentCourses.isEmpty {
            Text("There is no course to export from.")
        } else {
            VStack(alignment: .leading, spacing: AppTheme.Spacing.small) {
                SectionHeading("Course")
                Picker("Course", selection: Binding(get: { course?.id }, set: { selectedCourseID = $0 })) {
                    ForEach(studentCourses) { Text(verbatim: $0.title).tag(Optional($0.id)) }
                }
                .labelsHidden()
                .frame(minHeight: AppTheme.minimumTarget)
            }
        }
    }

    private var periodChoice: some View {
        VStack(alignment: .leading, spacing: AppTheme.Spacing.medium) {
            SectionHeading("Period")
            DatePicker("From", selection: $startDate, displayedComponents: .date)
            DatePicker("To", selection: $endDate, in: startDate..., displayedComponents: .date)
            Menu {
                Button("Last 7 days") { choosePeriod(.day, -7) }
                Button("Last 30 days") { choosePeriod(.day, -30) }
                Button("Last 6 months") { choosePeriod(.month, -6) }
            } label: {
                Text("Choose a period").font(.body.weight(.semibold)).touchTarget()
            }
        }
        .ruledSection()
    }

    private func choosePeriod(_ component: Calendar.Component, _ value: Int) {
        endDate = Date()
        startDate = Calendar.current.date(byAdding: component, value: value, to: Date()) ?? Date()
    }

    private func entriesInRange() -> [LocalPracticeEntry] {
        // Whole days: the pickers keep a time of day that would cut off entries at either end.
        let calendar = Calendar.current
        let rangeStart = calendar.startOfDay(for: startDate)
        let rangeEnd = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: endDate)) ?? endDate
        // No course means nothing to export; never mix courses.
        guard let courseId = course?.id else { return [] }
        var descriptor = FetchDescriptor<LocalPracticeEntry>(
            predicate: #Predicate {
                $0.courseId == courseId
                    && $0.practiceDate >= rangeStart && $0.practiceDate < rangeEnd && $0.deletedAt == nil
            }
        )
        descriptor.sortBy = [SortDescriptor(\.practiceDate, order: .forward)]
        return (try? modelContext.fetch(descriptor)) ?? []
    }

    private func generate(_ entries: [LocalPracticeEntry]) {
        problem = nil
        guard let course, let session = authManager.session else {
            problem = String(localized: "You are no longer signed in. Sign in again to export.")
            return
        }
        let from = startDate.formatted(date: .long, time: .omitted)
        let to = endDate.formatted(date: .long, time: .omitted)
        let report = PracticeReport(
            studentName: session.displayName,
            courseTitle: course.title,
            period: String(localized: "\(from) to \(to)"),
            entries: entries.map(PracticeReport.Entry.init)
        )
        let directory = FileStore.exportDirectoryURL()
        let day = Date().formatted(.iso8601.year().month().day())
        let url = directory.appendingPathComponent("Practice-report-\(day).pdf")
        do {
            try FileStore.removeAllExports()
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try PDFExporter.export(report, to: url)
            FileStore.setFileProtection(url: url)
            exportURL = url
            AccessibilityNotification.Announcement(String(localized: "PDF ready to share")).post()
        } catch {
            problem = ErrorText.message(for: error)
            AccessibilityNotification.Announcement(ErrorText.message(for: error)).post()
        }
    }

    /// Empties the app's own export folder.
    private func discardExport() {
        try? FileStore.removeAllExports()
        exportURL = nil
    }
}
