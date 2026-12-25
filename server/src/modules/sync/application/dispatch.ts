/** Dispatch of typed v1 commands to their owning modules and mapping to sync results. */
import type { PracticeEntry, Prisma } from '@prisma/client';
import { ErrorCodes } from '../../../platform/http/errorCodes.js';
import { ApiError } from '../../../platform/http/errors.js';
import { requireClientId } from '../../../platform/http/input.js';
import {
  createEntry,
  createEntryReceiptScope,
  entryReceiptScope,
  lockOwnedDraft,
  lockOwnedEntry,
  replaceCaptureMarkers,
  submitEntry,
  updateEntry,
  type CommandReceiptScope,
} from '../../entries/application/commands.js';
import { requireEntryDeletion } from '../../entries/application/authorization.js';
import { deleteLockedEntry, lockEntryForDeletion } from '../../entries/application/deletion.js';
import {
  bumpEntryVersion,
  EntryVersionConflictError,
  requireEntryVersion,
} from '../../entries/application/versionConflict.js';
import {
  queueEntryMediaRelease,
  releaseArtifact,
} from '../../media/application/storageDeletion/entryRelease.js';
import { createFeedback, feedbackReceiptScope } from '../../reviews/application/commands.js';
import {
  deleteFeedbackForTargets,
  keepFeedbackOfWithdrawnArtifact,
} from '../../reviews/application/feedbackDeletion.js';
import type { SyncCommand, SyncCommandResult, SyncCommandStatus } from './contract.js';

type EntryResourceInput = Pick<
  PracticeEntry,
  | 'id'
  | 'courseId'
  | 'studentId'
  | 'version'
  | 'status'
  | 'kind'
  | 'practiceDate'
  | 'goalText'
  | 'durationSeconds'
  | 'tags'
  | 'notes'
  | 'consentConfirmedAt'
  | 'consentScope'
  | 'captureProfile'
  | 'createdAt'
  | 'updatedAt'
>;

/** Receipt scope computed by the command's owning module before its handler runs. */
export async function commandReceiptScope(
  tx: Prisma.TransactionClient,
  userId: string,
  command: SyncCommand
): Promise<CommandReceiptScope> {
  switch (command.kind) {
    case 'createEntry':
      return createEntryReceiptScope(command.entityId, command.payload);
    case 'createFeedback':
      return feedbackReceiptScope(tx, command.payload);
    case 'deleteEntry': {
      // Students and teachers may both delete, so the receipt keeps the role that did.
      const entry = await lockEntryForDeletion(tx, command.entityId);
      const requiredRole = await requireEntryDeletion(tx, userId, entry);
      return { courseId: entry.courseId, requiredRole, entryId: entry.id };
    }
    default:
      return entryReceiptScope(tx, command.entityId, 'student');
  }
}

/** Apply one command; client-visible domain errors become data results. */
export async function applyOrRejectCommand(
  tx: Prisma.TransactionClient,
  userId: string,
  command: SyncCommand
): Promise<SyncCommandResult> {
  try {
    return await applyCommand(tx, userId, command);
  } catch (error) {
    if (!(error instanceof ApiError) || error.statusCode >= 500) throw error;
    return apiErrorResult(command, error);
  }
}

async function applyCommand(
  tx: Prisma.TransactionClient,
  userId: string,
  command: SyncCommand
): Promise<SyncCommandResult> {
  switch (command.kind) {
    case 'createEntry':
      return appliedEntryResult(command, await createEntry(tx, userId, command));
    case 'updateEntry':
      return appliedEntryResult(command, await updateEntry(tx, userId, command));
    case 'replaceCaptureMarkers':
      return appliedEntryResult(command, await replaceCaptureMarkers(tx, userId, command));
    case 'discardArtifact':
      return discardArtifact(tx, userId, command);
    case 'withdrawVideo':
      return withdrawVideo(tx, userId, command);
    case 'submitEntry':
      return appliedEntryResult(command, await submitEntry(tx, userId, command));
    case 'deleteEntry':
      return deleteEntry(tx, userId, command);
    case 'createFeedback':
      return appliedEntryResult(command, await createFeedback(tx, userId, command));
  }
}

async function deleteEntry(
  tx: Prisma.TransactionClient,
  userId: string,
  command: SyncCommand
): Promise<SyncCommandResult> {
  // Locked before media and feedback for the entry are enumerated.
  const entry = await lockEntryForDeletion(tx, command.entityId);
  // Before the version check: a conflict result would show a hidden draft to a teacher.
  await requireEntryDeletion(tx, userId, entry);
  requireEntryVersion(entry, command.baseVersion);
  const artifactIds = await queueEntryMediaRelease(tx, entry.id);
  await deleteFeedbackForTargets(tx, entry.id, artifactIds);
  await deleteLockedEntry(tx, entry.id);
  return baseResult(command, 'applied');
}

/**
 * The student dropped a take whose upload had started. Unknown recordings count
 * as discarded, and the entry version stays: nothing another device edits changed.
 */
async function discardArtifact(
  tx: Prisma.TransactionClient,
  userId: string,
  command: SyncCommand
): Promise<SyncCommandResult> {
  const artifactId = requireClientId(command.payload.artifactId, 'payload.artifactId');
  const entry = await lockOwnedDraft(tx, userId, command.entityId, 'discard recordings');
  await releaseArtifact(tx, entry.id, artifactId);
  return baseResult(command, 'applied');
}

/**
 * The student no longer wants teachers to see a submitted video. The video and its marks go for
 * good. What teachers wrote stays with the entry. A video that is already gone counts as withdrawn.
 */
async function withdrawVideo(
  tx: Prisma.TransactionClient,
  userId: string,
  command: SyncCommand
): Promise<SyncCommandResult> {
  const artifactId = requireClientId(command.payload.artifactId, 'payload.artifactId');
  const entry = await lockOwnedEntry(tx, userId, command.entityId, 'withdraw videos');
  if (entry.status === 'draft') {
    throw new ApiError(409, ErrorCodes.ENTRY_NOT_SUBMITTED, 'The entry is still a draft');
  }
  const artifact = await tx.artifact.findFirst({ where: { id: artifactId, entryId: entry.id } });
  if (!artifact) return appliedEntryResult(command, entry);
  if (artifact.type !== 'video') {
    throw new ApiError(400, ErrorCodes.VALIDATION_ERROR, 'Only videos can be withdrawn');
  }
  await keepFeedbackOfWithdrawnArtifact(tx, entry.id, artifactId);
  await releaseArtifact(tx, entry.id, artifactId);
  // Teachers' and other devices learn from the version that the entry has changed.
  return appliedEntryResult(command, await bumpEntryVersion(tx, entry.id));
}

export function baseResult(command: SyncCommand, status: SyncCommandStatus): SyncCommandResult {
  return {
    operationId: command.operationId,
    entityId: command.entityId,
    kind: command.kind,
    status,
  };
}

function appliedEntryResult(command: SyncCommand, entry: EntryResourceInput): SyncCommandResult {
  return {
    ...baseResult(command, 'applied'),
    currentVersion: entry.version,
    resource: entryResource(entry),
  };
}

/** Optimistic-version conflicts carry the current entry; other client errors are rejections. */
export function apiErrorResult(command: SyncCommand, error: ApiError): SyncCommandResult {
  if (error instanceof EntryVersionConflictError) {
    return {
      ...baseResult(command, 'conflict'),
      code: error.code,
      message: error.message,
      currentVersion: error.entry.version,
      resource: entryResource(error.entry),
    };
  }
  return { ...baseResult(command, 'rejected'), code: error.code, message: error.message };
}

export function retryableResult(command: SyncCommand, message: string): SyncCommandResult {
  return { ...baseResult(command, 'retryable'), code: ErrorCodes.INTERNAL_ERROR, message };
}

function entryResource(entry: EntryResourceInput) {
  return {
    id: entry.id,
    courseId: entry.courseId,
    studentId: entry.studentId,
    version: entry.version,
    status: entry.status,
    kind: entry.kind,
    practiceDate: entry.practiceDate,
    goalText: entry.goalText,
    durationSeconds: entry.durationSeconds,
    tags: entry.tags,
    notes: entry.notes,
    consentConfirmedAt: entry.consentConfirmedAt,
    consentScope: entry.consentScope,
    captureProfile: entry.captureProfile,
    createdAt: entry.createdAt,
    updatedAt: entry.updatedAt,
  };
}
