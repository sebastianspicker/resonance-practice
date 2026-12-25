import SwiftUI

// Displays the selected course in its student or teacher workflow.

struct CourseDetailView: View {
    let course: LocalCourse

    var body: some View {
        Group {
            if course.roleInCourse == "teacher" {
                TeacherQueueView(courseId: course.id)
            } else {
                EntryListView(courseId: course.id)
            }
        }
        .background(AppTheme.paper)
        .navigationTitle(course.title)
    }
}
