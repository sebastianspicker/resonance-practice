/** Entry visibility and ownership authorization. */
import type { CourseRole, Prisma, PrismaClient } from '@prisma/client';
import { findCourseRole, requireCourseRole } from '../../courses/application/authorization.js';
import { ErrorCodes } from '../../../platform/http/errorCodes.js';
import { ApiError } from '../../../platform/http/errors.js';

export async function requireVisibleCourseEntry(
  prisma: PrismaClient,
  userId: string,
  entry: { courseId: string; studentId: string; status: string }
) {
  const roleInCourse = await requireCourseRole(prisma, userId, entry.courseId);
  if (roleInCourse === 'student' && entry.studentId !== userId) {
    throw new ApiError(403, ErrorCodes.ENTRY_ACCESS_DENIED, 'Entry does not belong to student');
  }
  if (roleInCourse === 'teacher' && entry.status === 'draft') {
    throw new ApiError(
      403,
      ErrorCodes.ENTRY_ACCESS_DENIED,
      'Draft entries are not visible to teachers'
    );
  }
  return roleInCourse;
}

/** Only the entry's student, while still a course student, may perform the action. */
export async function requireStudentOwner(
  tx: Prisma.TransactionClient,
  userId: string,
  entry: { courseId: string; studentId: string },
  action: string
): Promise<void> {
  const roleInCourse = await findCourseRole(tx, userId, entry.courseId);
  if (roleInCourse !== 'student' || entry.studentId !== userId) {
    throw new ApiError(403, ErrorCodes.STUDENT_ONLY, `Only the student owner can ${action}`);
  }
}

/**
 * Who may delete an entry: its student while it is a draft, a teacher of its
 * course once it is submitted or reviewed. Returns the caller's course role.
 */
export async function requireEntryDeletion(
  tx: Prisma.TransactionClient,
  userId: string,
  entry: { courseId: string; studentId: string; status: string }
): Promise<CourseRole> {
  const roleInCourse = await findCourseRole(tx, userId, entry.courseId);
  if (roleInCourse === 'teacher') {
    if (entry.status === 'draft') {
      throw new ApiError(
        403,
        ErrorCodes.ENTRY_ACCESS_DENIED,
        'Draft entries are not visible to teachers'
      );
    }
    return roleInCourse;
  }
  if (roleInCourse !== 'student' || entry.studentId !== userId) {
    throw new ApiError(
      403,
      ErrorCodes.STUDENT_ONLY,
      'Only the student owner or a course teacher can delete an entry'
    );
  }
  if (entry.status !== 'draft') {
    throw new ApiError(
      409,
      ErrorCodes.ENTRY_LOCKED,
      'Submitted entries can only be deleted by a course teacher'
    );
  }
  return roleInCourse;
}
