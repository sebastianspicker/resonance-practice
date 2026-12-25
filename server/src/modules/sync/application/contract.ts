/** Shared v1 sync-command contract parsing and response-result vocabulary. */
import { ErrorCodes } from '../../../platform/http/errorCodes.js';
import { ApiError } from '../../../platform/http/errors.js';
import {
  requireClientId,
  requireEnum,
  requireNumber,
  requireRecord,
} from '../../../platform/http/input.js';

const SYNC_COMMAND_KINDS = [
  'createEntry',
  'updateEntry',
  'replaceCaptureMarkers',
  'discardArtifact',
  'withdrawVideo',
  'submitEntry',
  'deleteEntry',
  'createFeedback',
] as const;

/** These create something new or are idempotent by nature, so no earlier version can conflict. */
const KINDS_WITHOUT_BASE_VERSION: readonly string[] = [
  'createEntry',
  'createFeedback',
  'discardArtifact',
  'withdrawVideo',
];

type SyncCommandKind = (typeof SYNC_COMMAND_KINDS)[number];
export type SyncCommand = {
  operationId: string;
  entityId: string;
  kind: SyncCommandKind;
  baseVersion?: number;
  payload: Record<string, unknown>;
};
/** A sync request carries between 1 and this many commands. */
export const MAX_SYNC_COMMANDS_PER_BATCH = 25;

export type SyncCommandStatus = 'applied' | 'duplicate' | 'conflict' | 'rejected' | 'retryable';
export type SyncCommandResult = {
  operationId: string;
  entityId: string;
  kind: SyncCommandKind;
  status: SyncCommandStatus;
  code?: string;
  message?: string;
  currentVersion?: number;
  resource?: unknown;
};

export function parseSyncCommand(value: unknown): SyncCommand {
  const body = requireRecord(value, 'command');
  const kind = requireEnum(body.kind, 'kind', SYNC_COMMAND_KINDS);
  const baseVersion =
    body.baseVersion === undefined
      ? undefined
      : requireNumber(body.baseVersion, 'baseVersion', { integer: true, min: 1 });
  if (baseVersion === undefined && !KINDS_WITHOUT_BASE_VERSION.includes(kind)) {
    throw new ApiError(
      400,
      ErrorCodes.VALIDATION_ERROR,
      'baseVersion is required for this command'
    );
  }
  return {
    operationId: requireClientId(body.operationId, 'operationId'),
    entityId: requireClientId(body.entityId, 'entityId'),
    kind,
    ...(baseVersion === undefined ? {} : { baseVersion }),
    payload: requireRecord(body.payload, 'payload'),
  };
}
