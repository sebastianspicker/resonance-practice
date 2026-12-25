/** Per-user and per-entry artifact upload quotas, admitted under a per-user lock. */
import type { Prisma } from '@prisma/client';
import {
  advisoryTransactionLock,
  AdvisoryLockNamespace,
} from '../../../platform/database/advisoryLocks.js';
import { ErrorCodes } from '../../../platform/http/errorCodes.js';
import { ApiError } from '../../../platform/http/errors.js';

const MAX_ACTIVE_ARTIFACT_SESSIONS_PER_USER = 24;
const MAX_ACTIVE_ARTIFACT_SESSIONS_PER_ENTRY = 8;
/** Submitted recordings are permanent, so the quota counts recent uploads instead of all of them. */
const ARTIFACT_QUOTA_WINDOW_MS = 30 * 24 * 60 * 60_000;
const MAX_ARTIFACTS_PER_WINDOW = 500;
const MAX_ARTIFACT_BYTES_PER_WINDOW = 10 * 1024 * 1024 * 1024;

/** Serialize durable artifact quota admission for one user. */
export async function lockArtifactQuotaIdentity(
  tx: Prisma.TransactionClient,
  userId: string
): Promise<void> {
  await advisoryTransactionLock(tx, userId, AdvisoryLockNamespace.userQuota);
}

export async function assertArtifactSessionCapacity(
  tx: Prisma.TransactionClient,
  userId: string,
  entryId: string,
  sizeBytes: number,
  now: Date
) {
  const [activeForUser, activeForEntry, recentUsage] = await Promise.all([
    tx.artifactUploadSession.count({
      where: { userId, completedAt: null, expiresAt: { gt: now } },
    }),
    tx.artifactUploadSession.count({
      where: { artifact: { entryId }, completedAt: null, expiresAt: { gt: now } },
    }),
    tx.artifact.aggregate({
      where: {
        entry: { studentId: userId },
        createdAt: { gte: new Date(now.getTime() - ARTIFACT_QUOTA_WINDOW_MS) },
      },
      _count: { _all: true },
      _sum: { expectedSizeBytes: true },
    }),
  ]);
  if (
    activeForUser >= MAX_ACTIVE_ARTIFACT_SESSIONS_PER_USER ||
    activeForEntry >= MAX_ACTIVE_ARTIFACT_SESSIONS_PER_ENTRY
  ) {
    throw new ApiError(429, ErrorCodes.RATE_LIMITED, 'Too many active artifact upload sessions');
  }
  if (
    recentUsage._count._all >= MAX_ARTIFACTS_PER_WINDOW ||
    (recentUsage._sum.expectedSizeBytes ?? 0) + sizeBytes > MAX_ARTIFACT_BYTES_PER_WINDOW
  ) {
    throw new ApiError(
      429,
      ErrorCodes.RATE_LIMITED,
      'Upload limit for the last 30 days reached; try again later'
    );
  }
}
