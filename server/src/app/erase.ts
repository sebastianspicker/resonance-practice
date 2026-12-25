/** Operator command: `npm run erase`. It deletes only after the printed ID is typed again. */
import { PrismaClient } from '@prisma/client';
import { countErasure, erase, findErasureTarget, parseErasureArguments } from './erasure.js';

const prisma = new PrismaClient();
try {
  const request = parseErasureArguments(process.argv.slice(2));
  const target = await findErasureTarget(prisma, request);
  if (!target) throw new Error(`No such ${request.kind}. Nothing was deleted.`);
  if (request.confirm !== undefined && request.confirm !== target.id) {
    throw new Error(`The confirmed ID does not match ${target.id}. Nothing was deleted.`);
  }
  const { entries, recordings, feedback } = await countErasure(prisma, target);
  const summary = `${target.kind} "${target.name}" (${target.id}): ${entries} entries, ${recordings} recordings, ${feedback} feedback`;
  if (request.confirm === undefined) {
    console.log(`Would delete ${summary}.`);
    console.log(`Nothing was deleted. To delete this for good, add: --confirm ${target.id}`);
  } else {
    await erase(prisma, target);
    console.log(`Deleted ${summary}.`);
    console.log(
      'The running server removes the recording files from storage within about four hours.'
    );
  }
} catch (error) {
  console.error(error instanceof Error ? error.message : error);
  process.exitCode = 1;
} finally {
  await prisma.$disconnect();
}
