/** Permanent removal of one person or one course, including the stored recordings. */
import type { Prisma, PrismaClient } from '@prisma/client';
import {
  deleteLockedEntry,
  lockEntryForDeletion,
} from '../modules/entries/application/deletion.js';
import { issuerScopedSsoUserId } from '../modules/identity/application/userId.js';
import { queueEntryMediaRelease } from '../modules/media/application/storageDeletion/entryRelease.js';
import { deleteFeedbackForTargets } from '../modules/reviews/application/feedbackDeletion.js';

export type ErasureTarget = { kind: 'person' | 'course'; id: string };

const ERASE_USAGE = `Usage:
  npm run erase -- person <issuer> <subject> [--confirm <id>]
  npm run erase -- course <courseId> [--confirm <id>]
Without --confirm nothing is deleted. The command lists what would go and prints the ID to confirm.`;

type ErasureRequest =
  | { kind: 'person'; issuer: string; subject: string; confirm: string | undefined }
  | { kind: 'course'; courseId: string; confirm: string | undefined };

/** Anything unexpected is refused, so a mistyped option never counts as a confirmation. */
export function parseErasureArguments(argv: string[]): ErasureRequest {
  const flag = argv.indexOf('--confirm');
  const names = flag === -1 ? argv : argv.slice(0, flag);
  const confirmation = flag === -1 ? [] : argv.slice(flag + 1);
  const isComplete = names.every((name) => name.trim() && !name.startsWith('--'));
  if (!isComplete || (flag !== -1 && (confirmation.length !== 1 || !confirmation[0]))) {
    throw new Error(ERASE_USAGE);
  }
  const [kind, first, second] = names;
  const confirm = confirmation[0];
  if (kind === 'person' && names.length === 3) {
    return { kind, issuer: first!, subject: second!, confirm };
  }
  if (kind === 'course' && names.length === 2) return { kind, courseId: first!, confirm };
  throw new Error(ERASE_USAGE);
}

/** Resolve a request to a stored row. People are named as in the roster file. */
export async function findErasureTarget(
  prisma: PrismaClient,
  request: ErasureRequest
): Promise<(ErasureTarget & { name: string }) | null> {
  if (request.kind === 'course') {
    const course = await prisma.course.findUnique({ where: { id: request.courseId } });
    return course && { kind: 'course', id: course.id, name: course.title };
  }
  const { issuer, subject } = request;
  const identity = await prisma.externalIdentity.findUnique({
    where: { issuer_subject: { issuer, subject } },
  });
  const user = await prisma.user.findUnique({
    where: { id: identity?.userId ?? issuerScopedSsoUserId(issuer, subject) },
  });
  return user && { kind: 'person', id: user.id, name: user.displayName };
}

export async function countErasure(prisma: PrismaClient, target: ErasureTarget) {
  const entry = entriesOf(target);
  const [entries, recordings, feedback] = await Promise.all([
    prisma.practiceEntry.count({ where: entry }),
    prisma.artifact.count({ where: { entry } }),
    prisma.feedback.count({
      where: {
        OR: [{ entry }, ...(target.kind === 'person' ? [{ teacherId: target.id }] : [])],
      },
    }),
  ]);
  return { entries, recordings, feedback };
}

/**
 * Access ends first, so nobody can add work meanwhile. Each entry then goes in its own transaction,
 * and the person or course last. An interrupted run can simply be started again.
 */
export async function erase(prisma: PrismaClient, target: ErasureTarget): Promise<void> {
  await prisma.$transaction(async (tx) => {
    if (target.kind === 'person') {
      await tx.refreshToken.deleteMany({ where: { userId: target.id } });
      await tx.authFlowToken.deleteMany({ where: { userId: target.id } });
    }
    await tx.membership.deleteMany({
      where: target.kind === 'person' ? { userId: target.id } : { courseId: target.id },
    });
  });
  const entries = await prisma.practiceEntry.findMany({
    where: entriesOf(target),
    select: { id: true },
  });
  for (const { id } of entries) await prisma.$transaction((tx) => eraseEntry(tx, id));
  await prisma.$transaction(async (tx) => {
    // The cascade would drop a late entry without queueing its files for removal.
    if ((await tx.practiceEntry.count({ where: entriesOf(target) })) > 0) {
      throw new Error('New entries arrived meanwhile. Run the command again.');
    }
    if (target.kind === 'person') await tx.user.delete({ where: { id: target.id } });
    else await tx.course.delete({ where: { id: target.id } });
  });
}

async function eraseEntry(tx: Prisma.TransactionClient, entryId: string): Promise<void> {
  // Its student may have deleted it a moment ago.
  if (!(await tx.practiceEntry.findUnique({ where: { id: entryId }, select: { id: true } })))
    return;
  await lockEntryForDeletion(tx, entryId);
  const artifactIds = await queueEntryMediaRelease(tx, entryId);
  await deleteFeedbackForTargets(tx, entryId, artifactIds);
  await deleteLockedEntry(tx, entryId);
}

function entriesOf(target: ErasureTarget): Prisma.PracticeEntryWhereInput {
  return target.kind === 'person' ? { studentId: target.id } : { courseId: target.id };
}
