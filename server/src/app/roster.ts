/** Course enrolment from a roster file: people, courses and roles, before or after first sign-in. */
import type { CourseRole, PrismaClient } from '@prisma/client';
import { issuerScopedSsoUserId } from '../modules/identity/application/userId.js';

const COLUMNS = ['issuer', 'subject', 'displayName', 'courseId', 'courseTitle', 'role'] as const;

export type RosterRow = Record<Exclude<(typeof COLUMNS)[number], 'role'>, string> & {
  role: CourseRole;
};

/** Spreadsheets also save CSV in older encodings, which would store broken names without a word. */
export function decodeRoster(file: Uint8Array): string {
  try {
    return new TextDecoder('utf-8', { fatal: true }).decode(file);
  } catch {
    throw new Error('Roster is not UTF-8. Save it again as "CSV UTF-8".');
  }
}

/** Parse a CSV with a header line. Commas and semicolons both work, as spreadsheets differ. */
export function parseRoster(csv: string): RosterRow[] {
  const lines = csv
    .replace(/^\uFEFF/, '')
    .split(/\r?\n/)
    .filter((line) => line.trim());
  const header = lines[0] ?? '';
  const separator = header.includes(';') ? ';' : ',';
  const names = splitLine(header, separator);
  const missing = COLUMNS.filter((column) => !names.includes(column));
  if (missing.length > 0) throw new Error(`Roster is missing columns: ${missing.join(', ')}`);

  const rows = lines.slice(1).map((line, index) => {
    const cells = splitLine(line, separator);
    const row = Object.fromEntries(
      COLUMNS.map((column) => [column, cells[names.indexOf(column)] ?? ''])
    );
    const empty = COLUMNS.find((column) => !row[column]);
    if (empty) throw new Error(`Roster line ${index + 2}: ${empty} is empty`);
    if (row.role !== 'student' && row.role !== 'teacher') {
      throw new Error(`Roster line ${index + 2}: role must be student or teacher`);
    }
    if (!/^[A-Za-z0-9_-]{1,128}$/.test(row.courseId!)) {
      throw new Error(`Roster line ${index + 2}: courseId may use letters, digits, - and _ only`);
    }
    return row as RosterRow;
  });
  requireOneValue(
    rows,
    'role',
    (row) => `${row.subject} in ${row.courseId}`,
    (row) => JSON.stringify([row.issuer, row.subject, row.courseId])
  );
  requireOneValue(
    rows,
    'courseTitle',
    (row) => row.courseId,
    (row) => row.courseId
  );
  return rows;
}

/** Of two contradicting lines the later one would win, and a teacher could become a student. */
function requireOneValue(
  rows: RosterRow[],
  column: 'role' | 'courseTitle',
  name: (row: RosterRow) => string,
  key: (row: RosterRow) => string
) {
  const seen = new Map<string, string>();
  rows.forEach((row, index) => {
    const known = seen.get(key(row));
    if (known !== undefined && known !== row[column]) {
      throw new Error(`Roster line ${index + 2}: ${name(row)} already has another ${column}`);
    }
    seen.set(key(row), row[column]);
  });
}

function splitLine(line: string, separator: string): string[] {
  const cells: string[] = [];
  let cell = '';
  let quoted = false;
  for (let index = 0; index < line.length; index += 1) {
    const char = line.charAt(index);
    if (quoted && char === '"' && line.charAt(index + 1) === '"') {
      cell += '"';
      index += 1;
    } else if (char === '"') {
      quoted = !quoted;
    } else if (char === separator && !quoted) {
      cells.push(cell.trim());
      cell = '';
    } else {
      cell += char;
    }
  }
  if (quoted) throw new Error('Roster has a cell with an unclosed quote');
  return [...cells, cell.trim()];
}

/** Add or update everything in the roster. Nobody is removed, and running it twice changes nothing. */
export async function applyRoster(prisma: PrismaClient, rows: RosterRow[]): Promise<void> {
  for (const row of rows) {
    await prisma.$transaction(async (tx) => {
      const identity = { issuer: row.issuer, subject: row.subject };
      const known = await tx.externalIdentity.findUnique({ where: { issuer_subject: identity } });
      const userId = known?.userId ?? issuerScopedSsoUserId(row.issuer, row.subject);
      await tx.user.upsert({
        where: { id: userId },
        update: {},
        create: { id: userId, displayName: row.displayName, globalRole: row.role },
      });
      await tx.externalIdentity.upsert({
        where: { issuer_subject: identity },
        update: {},
        create: { ...identity, userId },
      });
      await tx.course.upsert({
        where: { id: row.courseId },
        update: { title: row.courseTitle },
        create: { id: row.courseId, title: row.courseTitle },
      });
      await tx.membership.upsert({
        where: { userId_courseId: { userId, courseId: row.courseId } },
        update: { roleInCourse: row.role },
        create: { userId, courseId: row.courseId, roleInCourse: row.role },
      });
    });
  }
}
