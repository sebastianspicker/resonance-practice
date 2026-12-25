import crypto from 'node:crypto';

/** Stable internal IDs derive from issuer and subject without exposing either in user IDs. */
export function issuerScopedSsoUserId(issuer: string, subject: string): string {
  return `sso:${crypto.createHash('sha256').update(`${issuer}\u0000${subject}`).digest('base64url').slice(0, 32)}`;
}
