/** Authentication token issuance, rotation, and replay protection. */
import crypto from 'crypto';
import { PrismaClient, User } from '@prisma/client';
import type { Prisma, RefreshToken } from '@prisma/client';
import jwt from 'jsonwebtoken';
import { randomToken } from '../../../platform/randomToken.js';
import { config, limits } from '../../../platform/config.js';
import { ErrorCodes } from '../../../platform/http/errorCodes.js';
import { ApiError } from '../../../platform/http/errors.js';

const devAuthCodes = new Map<
  string,
  { userId: string; appCodeChallenge?: string; expiresAt: number }
>();

const JWT_ISSUER = 'resonance-api';
const JWT_AUDIENCE = 'resonance-app';
const JWT_ALGORITHM = 'HS256' as const;

/** How long a used refresh token is accepted once more, in case its answer never arrived. */
const LOST_ANSWER_WINDOW_MS = 30_000;

function hashToken(token: string) {
  return crypto.createHash('sha256').update(token).digest('hex');
}

function signAccessToken(user: User) {
  const expiresIn = config.accessTokenTtlMinutes * 60;
  return jwt.sign({ sub: user.id, role: user.globalRole }, config.jwtSecret, {
    expiresIn,
    issuer: JWT_ISSUER,
    audience: JWT_AUDIENCE,
    algorithm: JWT_ALGORITHM,
  });
}

function signRefreshToken(user: User, tokenId: string) {
  const expiresIn = config.refreshTokenTtlDays * 24 * 60 * 60;
  return jwt.sign({ sub: user.id, jti: tokenId }, config.jwtRefreshSecret, {
    expiresIn,
    issuer: JWT_ISSUER,
    audience: JWT_AUDIENCE,
    algorithm: JWT_ALGORITHM,
  });
}

export function verifyAccessToken(token: string) {
  try {
    return jwt.verify(token, config.jwtSecret, {
      algorithms: [JWT_ALGORITHM],
      issuer: JWT_ISSUER,
      audience: JWT_AUDIENCE,
    }) as jwt.JwtPayload;
  } catch {
    throw new ApiError(401, ErrorCodes.INVALID_TOKEN, 'Invalid or expired token');
  }
}

function verifyRefreshToken(token: string) {
  try {
    return jwt.verify(token, config.jwtRefreshSecret, {
      algorithms: [JWT_ALGORITHM],
      issuer: JWT_ISSUER,
      audience: JWT_AUDIENCE,
    }) as jwt.JwtPayload;
  } catch {
    throw new ApiError(401, ErrorCodes.INVALID_REFRESH, 'Invalid or expired refresh token');
  }
}

/** Accepts PrismaClient or a Prisma transaction (which exposes the same model methods). */
type PrismaLike = Pick<PrismaClient, 'refreshToken'>;

async function issueTokens(prisma: PrismaLike, user: User, existingFamilyId?: string) {
  const tokenId = `rt_${randomToken(18)}`;
  const familyId = existingFamilyId ?? tokenId;
  const refreshToken = signRefreshToken(user, tokenId);
  const accessToken = signAccessToken(user);

  const expiresAt = new Date(Date.now() + config.refreshTokenTtlDays * 24 * 60 * 60 * 1000);

  await prisma.refreshToken.create({
    data: {
      id: tokenId,
      userId: user.id,
      familyId,
      tokenHash: hashToken(refreshToken),
      expiresAt,
    },
  });

  return { tokenId, tokens: { accessToken, refreshToken } };
}

async function lockAuthUser(tx: Prisma.TransactionClient, userId: string): Promise<User | null> {
  const users = await tx.$queryRaw<User[]>`
    SELECT "id", "displayName", "globalRole"
    FROM "User"
    WHERE "id" = ${userId}
    FOR UPDATE
  `;
  return users[0] ?? null;
}

/** Serialize issuance per user so new refresh families cannot race logout or rotation. */
export async function issueSessionTokens(prisma: PrismaClient, user: User) {
  return prisma.$transaction(async (tx) => {
    const lockedUser = await lockAuthUser(tx, user.id);
    if (!lockedUser) {
      throw new ApiError(401, ErrorCodes.USER_NOT_FOUND, 'User not found');
    }
    return (await issueTokens(tx, lockedUser)).tokens;
  });
}

/**
 * Revoke every refresh token of the user, on purpose: logout ends all sessions,
 * so signing out also ends a session on a lost device. Serialized with token
 * rotation so logout cannot miss a new token.
 */
export async function revokeAllRefreshTokens(prisma: PrismaClient, userId: string): Promise<void> {
  await prisma.$transaction(async (tx) => {
    const user = await lockAuthUser(tx, userId);
    if (!user) return;
    await tx.refreshToken.updateMany({
      where: { userId, revokedAt: null },
      data: { revokedAt: new Date() },
    });
  });
}

/**
 * Sign out with a refresh token. A live token proves a current session and ends
 * all of them. A dead one (expired, rotated or revoked) only proves an old
 * session, so it may close its own token family and nothing else.
 */
export async function logoutWithRefreshToken(
  prisma: PrismaClient,
  refreshToken: string
): Promise<void> {
  const tokenHash = hashToken(refreshToken);
  const known = await prisma.refreshToken.findFirst({
    where: { tokenHash },
    select: { id: true, userId: true, familyId: true },
  });
  if (!known) return;
  await prisma.$transaction(async (tx) => {
    if (!(await lockAuthUser(tx, known.userId))) return;
    const now = new Date();
    const live = await tx.refreshToken.count({
      where: { id: known.id, revokedAt: null, expiresAt: { gt: now } },
    });
    await tx.refreshToken.updateMany({
      where: {
        userId: known.userId,
        revokedAt: null,
        ...(live === 0 ? { familyId: known.familyId } : {}),
      },
      data: { revokedAt: now },
    });
  });
}

/**
 * A device that never received the answer to its last rotation still holds the old token. It may use
 * that token once more, shortly afterwards, while the replacement is unused. The replacement dies, so
 * only one of the two lineages goes on; a thief and the owner cannot both keep a session.
 */
async function reclaimLostAnswer(
  tx: Prisma.TransactionClient,
  record: RefreshToken,
  now: Date
): Promise<boolean> {
  const { replacedById, revokedAt } = record;
  if (!replacedById || !revokedAt) return false;
  if (now.getTime() - revokedAt.getTime() > LOST_ANSWER_WINDOW_MS) return false;
  const unused = await tx.refreshToken.updateMany({
    where: { id: replacedById, revokedAt: null },
    data: { revokedAt: now },
  });
  if (unused.count === 0) return false;
  await tx.refreshToken.update({ where: { id: record.id }, data: { replacedById: null } });
  return true;
}

/**
 * Atomically rotate one refresh token. Replay revokes its entire token family, apart from the one
 * repetition that `reclaimLostAnswer` allows.
 */
export async function rotateRefreshToken(prisma: PrismaClient, refreshToken: string) {
  const payload = verifyRefreshToken(refreshToken);
  const tokenId = payload.jti as string | undefined;
  const userId = payload.sub as string | undefined;

  if (!tokenId || !userId) {
    throw new ApiError(401, ErrorCodes.INVALID_REFRESH, 'Invalid refresh token payload');
  }

  const result = await prisma.$transaction(async (tx) => {
    const user = await lockAuthUser(tx, userId);
    if (!user) {
      throw new ApiError(401, ErrorCodes.USER_NOT_FOUND, 'User not found');
    }

    // Verify token hash first (before any updates)
    const record = await tx.refreshToken.findUnique({
      where: { id: tokenId },
    });

    if (!record || record.expiresAt.getTime() < Date.now()) {
      throw new ApiError(401, ErrorCodes.REFRESH_REVOKED, 'Refresh token is invalid or expired');
    }

    const providedHash = Buffer.from(hashToken(refreshToken), 'hex');
    const storedHash = Buffer.from(record.tokenHash, 'hex');

    if (
      providedHash.length !== storedHash.length ||
      !crypto.timingSafeEqual(providedHash, storedHash)
    ) {
      throw new ApiError(401, ErrorCodes.REFRESH_MISMATCH, 'Refresh token mismatch');
    }

    // Atomic conditional update: only revoke if not already revoked
    // This prevents race conditions where two concurrent requests could both succeed
    const revokedAt = new Date();
    const updateResult = await tx.refreshToken.updateMany({
      where: {
        id: tokenId,
        revokedAt: null, // Only update if not already revoked
      },
      data: { revokedAt },
    });

    // If no rows were updated, the token was already used. Revoke any active
    // descendants in this lineage before returning a sentinel; throwing inside
    // the transaction would roll the containment write back.
    const isRepeated = updateResult.count === 0;
    if (isRepeated && !(await reclaimLostAnswer(tx, record, revokedAt))) {
      await tx.refreshToken.updateMany({
        where: { userId, familyId: record.familyId, revokedAt: null },
        data: { revokedAt },
      });
      return { kind: 'reused' as const };
    }

    const { tokenId: successorId, tokens } = await issueTokens(tx, user, record.familyId);
    if (!isRepeated) {
      await tx.refreshToken.update({
        where: { id: tokenId },
        data: { replacedById: successorId },
      });
    }
    return { kind: 'rotated' as const, tokens };
  });

  if (result.kind === 'reused') {
    throw new ApiError(401, ErrorCodes.REFRESH_ALREADY_USED, 'Refresh token was already used');
  }
  return result.tokens;
}

export function s256CodeChallenge(codeVerifier: string): string {
  return crypto.createHash('sha256').update(codeVerifier).digest('base64url');
}

export function validateAppCodeChallenge(value: unknown): string {
  if (typeof value !== 'string' || !/^[A-Za-z0-9_-]{43}$/.test(value)) {
    throw new ApiError(400, ErrorCodes.VALIDATION_ERROR, 'Invalid app_code_challenge');
  }
  const decoded = Buffer.from(value, 'base64url');
  if (decoded.length !== 32) {
    throw new ApiError(400, ErrorCodes.VALIDATION_ERROR, 'Invalid app_code_challenge');
  }
  return value;
}

export function validateAppCodeVerifier(value: unknown): string {
  if (typeof value !== 'string' || !/^[A-Za-z0-9\-._~]{43,128}$/.test(value)) {
    throw new ApiError(400, ErrorCodes.VALIDATION_ERROR, 'Invalid codeVerifier');
  }
  return value;
}

export function issueDevAuthCode(userId: string, appCodeChallenge?: string) {
  // Evict expired entries before issuing a new code to prevent unbounded growth.
  const now = Date.now();
  for (const [k, v] of devAuthCodes) {
    if (v.expiresAt < now) devAuthCodes.delete(k);
  }
  const code = `dev_${randomToken(14)}`;
  devAuthCodes.set(code, {
    userId,
    ...(appCodeChallenge ? { appCodeChallenge } : {}),
    expiresAt: now + limits.devAuthCodeTtlMs,
  });
  return code;
}

export function consumeDevAuthCode(code: string, codeVerifier: string) {
  const record = devAuthCodes.get(code);
  if (!record) {
    return null;
  }
  devAuthCodes.delete(code);
  if (record.expiresAt < Date.now()) {
    return null;
  }
  const expected = record.appCodeChallenge && Buffer.from(record.appCodeChallenge);
  const actual = Buffer.from(s256CodeChallenge(codeVerifier));
  if (
    expected &&
    (expected.length !== actual.length || !crypto.timingSafeEqual(expected, actual))
  ) {
    return null;
  }
  return record.userId;
}
