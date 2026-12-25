/** Entry read projections shared by v1 entry and review adapters. */
import type { PracticeEntry, Prisma, PrismaClient } from '@prisma/client';
import { requireCourseRole } from '../../courses/application/authorization.js';
import { requireVisibleCourseEntry } from './authorization.js';
import { ErrorCodes } from '../../../platform/http/errorCodes.js';
import { ApiError } from '../../../platform/http/errors.js';
import { requireEnum } from '../../../platform/http/input.js';
import {
  collectPageWithinByteBudget,
  MAX_NESTED_ROWS_PER_FETCH,
  parsePageLimit,
} from '../../../platform/http/pagination.js';
import { toEntryResponseDto, toEntrySummaryDto } from './dto.js';

/** Marks read in playing order wherever they are shown. */
const CAPTURE_MARKER_ORDER = [
  { timeSeconds: 'asc' },
  { id: 'asc' },
] satisfies Prisma.CaptureMarkerOrderByWithRelationInput[];

type EntryPosition = Pick<PracticeEntry, 'id' | 'practiceDate' | 'createdAt'>;
/** A client cursor for the first batch, the last row read for every later one. */
type EntryAnchor = string | EntryPosition | undefined;

const ENTRY_STATUSES = ['draft', 'submitted', 'reviewed'] as const;

export async function readAccessibleEntry(prisma: PrismaClient, userId: string, entryId: string) {
  const entry = await prisma.practiceEntry.findUnique({
    where: { id: entryId },
    include: { artifacts: true, captureMarkers: { orderBy: CAPTURE_MARKER_ORDER } },
  });
  if (!entry) throw new ApiError(404, ErrorCodes.ENTRY_NOT_FOUND, 'Entry not found');
  await requireVisibleCourseEntry(prisma, userId, entry);
  return entry;
}

/** Authorize related reads without fetching media that the response will not use. */
export async function readAccessibleEntryIdentity(
  prisma: PrismaClient,
  userId: string,
  entryId: string
) {
  const entry = await prisma.practiceEntry.findUnique({
    where: { id: entryId },
    select: { id: true, courseId: true, studentId: true, status: true },
  });
  if (!entry) throw new ApiError(404, ErrorCodes.ENTRY_NOT_FOUND, 'Entry not found');
  await requireVisibleCourseEntry(prisma, userId, entry);
  return entry;
}

/**
 * List course entries visible to the caller: students see their own entries,
 * teachers see submitted or reviewed entries but never drafts. Raw query values
 * are validated after membership so authorization errors keep precedence.
 */
export async function listCourseEntries(
  prisma: PrismaClient,
  userId: string,
  courseId: string,
  query: { status?: string; cursor?: string; limit?: string }
) {
  const role = await requireCourseRole(prisma, userId, courseId);
  const status =
    query.status === undefined ? undefined : requireEnum(query.status, 'status', ENTRY_STATUSES);
  if (role === 'teacher' && status === 'draft') {
    throw new ApiError(
      403,
      ErrorCodes.ENTRY_ACCESS_DENIED,
      'Draft entries are not visible to teachers'
    );
  }
  return readEntryPage(
    prisma,
    {
      courseId,
      ...(role === 'student'
        ? { studentId: userId, ...(status ? { status } : {}) }
        : { status: status ?? 'submitted' }),
    },
    query.cursor,
    parsePageLimit(query.limit)
  );
}

export async function readEntryPage(
  prisma: PrismaClient,
  visibleWhere: Prisma.PracticeEntryWhereInput,
  cursor: string | undefined,
  limit: number
) {
  return collectPageWithinByteBudget(
    cursor,
    limit,
    MAX_NESTED_ROWS_PER_FETCH,
    async (after: EntryAnchor, take: number) =>
      prisma.practiceEntry.findMany({
        ...(await entryBatchQuery(prisma, visibleWhere, after, take)),
        include: { artifacts: true, captureMarkers: { orderBy: CAPTURE_MARKER_ORDER } },
      }),
    toEntryResponseDto
  );
}

/** Review lists need marker counts, while detail reads retain the complete collection. */
export async function readReviewQueuePage(
  prisma: PrismaClient,
  courseId: string,
  cursor: string | undefined,
  limit: number,
  status: 'submitted' | 'reviewed' = 'submitted'
) {
  const visibleWhere = {
    courseId,
    status,
  } satisfies Prisma.PracticeEntryWhereInput;
  return collectPageWithinByteBudget(
    cursor,
    limit,
    MAX_NESTED_ROWS_PER_FETCH,
    async (after: EntryAnchor, take: number) =>
      prisma.practiceEntry.findMany({
        ...(await entryBatchQuery(prisma, visibleWhere, after, take)),
        include: { artifacts: true, _count: { select: { captureMarkers: true } } },
      }),
    (entry) => ({
      ...toEntrySummaryDto(entry),
      studentName: '',
      captureMarkerCount: entry._count.captureMarkers,
    })
  );
}

async function entryBatchQuery(
  prisma: PrismaClient,
  visibleWhere: Prisma.PracticeEntryWhereInput,
  after: EntryAnchor,
  limit: number
) {
  const position =
    typeof after === 'string' ? await findCursorPosition(prisma, visibleWhere, after) : after;
  const cursorFilter = position && rowsAfter(position);
  return {
    where: { ...visibleWhere, ...(cursorFilter ? { OR: cursorFilter } : {}) },
    orderBy: [
      { practiceDate: 'desc' },
      { createdAt: 'desc' },
      { id: 'desc' },
    ] satisfies Prisma.PracticeEntryOrderByWithRelationInput[],
    take: limit,
  };
}

async function findCursorPosition(
  prisma: PrismaClient,
  visibleWhere: Prisma.PracticeEntryWhereInput,
  cursor: string
): Promise<EntryPosition> {
  // The anchor may have left the filtered status (e.g. reviewed after page 1); it still marks the position.
  // Without a studentId scope (teacher lists) the anchor must still never be a hidden draft.
  const { status: _status, ...anchorScope } = visibleWhere;
  const anchorWhere: Prisma.PracticeEntryWhereInput = anchorScope.studentId
    ? anchorScope
    : { ...anchorScope, status: { not: 'draft' } };
  const entry = await prisma.practiceEntry.findFirst({
    where: { ...anchorWhere, id: cursor },
    select: { practiceDate: true, createdAt: true, id: true },
  });
  if (!entry) throw new ApiError(400, ErrorCodes.VALIDATION_ERROR, 'Invalid cursor');
  return entry;
}

function rowsAfter(entry: EntryPosition): Prisma.PracticeEntryWhereInput[] {
  return [
    { practiceDate: { lt: entry.practiceDate } },
    { practiceDate: entry.practiceDate, createdAt: { lt: entry.createdAt } },
    { practiceDate: entry.practiceDate, createdAt: entry.createdAt, id: { lt: entry.id } },
  ];
}
