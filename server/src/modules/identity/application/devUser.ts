/** The two personas of the local development sign-in, with one course to work in. */
import type { PrismaClient } from '@prisma/client';

export async function upsertDevUser(
  prisma: PrismaClient,
  role: 'student' | 'teacher',
  displayName?: string
) {
  const id = role === 'teacher' ? 'dev-teacher' : 'dev-student';
  const user = await prisma.user.upsert({
    where: { id },
    update: {
      displayName: displayName ?? (role === 'teacher' ? 'Dev Teacher' : 'Dev Student'),
      globalRole: role,
    },
    create: {
      id,
      displayName: displayName ?? (role === 'teacher' ? 'Dev Teacher' : 'Dev Student'),
      globalRole: role,
    },
  });

  const courseId = 'COURSE_101';
  await prisma.course.upsert({
    where: { id: courseId },
    update: { title: 'Piano Technique 101' },
    create: { id: courseId, title: 'Piano Technique 101' },
  });

  await prisma.membership.upsert({
    where: { userId_courseId: { userId: id, courseId } },
    update: { roleInCourse: role },
    create: { userId: id, courseId, roleInCourse: role },
  });

  return user;
}
