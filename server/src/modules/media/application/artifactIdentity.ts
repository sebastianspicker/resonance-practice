/** Upload-request identity and object-key naming for artifact upload sessions. */
import { createHash } from 'node:crypto';
import type { ArtifactType } from '@prisma/client';
import { randomToken } from '../../../platform/randomToken.js';

type ArtifactSessionIdentityInput = {
  entryId: string;
  artifactId: string;
  type: ArtifactType;
  durationSeconds: number;
  sizeBytes: number;
  checksumSha256: string;
};

/**
 * Bind an operation ID to the content of one upload request. The entry version and the consent are
 * left out: a retry may name a newer version, and older app versions sent no consent with a video.
 */
export function artifactSessionPayloadHash(value: ArtifactSessionIdentityInput) {
  return createHash('sha256')
    .update(
      JSON.stringify({
        artifactId: value.artifactId,
        entryId: value.entryId,
        type: value.type,
        durationSeconds: value.durationSeconds,
        sizeBytes: value.sizeBytes,
        checksumSha256: value.checksumSha256,
      })
    )
    .digest('hex');
}

export function artifactStagingKey(entryId: string, artifactId: string) {
  return `artifacts/staging/${entryId}/${artifactId}-${randomToken(12)}`;
}

export function artifactFinalKey(entryId: string, artifactId: string, claimToken: string) {
  return `artifacts/final/${entryId}/${artifactId}-${claimToken}`;
}
