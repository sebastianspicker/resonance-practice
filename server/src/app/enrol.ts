/** Operator command: `npm run enrol -- roster.csv [--apply]`. Without --apply it only checks the file. */
import { readFile } from 'node:fs/promises';
import { PrismaClient } from '@prisma/client';
import { applyRoster, decodeRoster, parseRoster } from './roster.js';

const [file, flag] = process.argv.slice(2);
if (!file || (flag !== undefined && flag !== '--apply')) {
  console.error('Usage: npm run enrol -- <roster.csv> [--apply]');
  process.exit(2);
}

const rows = parseRoster(decodeRoster(await readFile(file)));
const people = new Set(rows.map((row) => `${row.issuer} ${row.subject}`)).size;
const courses = new Set(rows.map((row) => row.courseId)).size;
const summary = `${rows.length} enrolments, ${people} people, ${courses} courses`;

if (flag === '--apply') {
  const prisma = new PrismaClient();
  try {
    await applyRoster(prisma, rows);
  } finally {
    await prisma.$disconnect();
  }
  console.log(`Applied: ${summary}.`);
} else {
  console.log(`The file is valid: ${summary}. Run again with --apply to write them.`);
}
