import type { PrismaClient } from '@prisma/client';
import crypto from 'node:crypto';
import type { FastifyBaseLogger, FastifyInstance } from 'fastify';
import { config, oidcConfig } from '../../../../platform/config.js';
import { ErrorCodes } from '../../../../platform/http/errorCodes.js';
import { ApiError } from '../../../../platform/http/errors.js';
import { providerErrorLogFields } from '../../../../platform/http/requestLog.js';
import {
  consumeOidcAttempt,
  displayNameFromClaims,
  getOidcClient,
  issueOidcAttempt,
  issueProdAuthCode,
  roleFromClaims,
  resolveIssuerScopedIdentity,
} from '../../application/oidc.js';
import { admitSignIn } from './signInAdmission.js';
import {
  clearOidcAttemptCookie,
  OIDC_COOKIE,
  redirectSignInFailure,
  returnSignInErrorToApp,
} from './signInFailure.js';
import {
  apiLimiter,
  apiRateLimit,
  rejectRateLimited,
  requestCost,
} from '../../../../platform/http/rateLimit.js';

const browserRoute = { config: { rateLimit: apiRateLimit }, errorHandler: returnSignInErrorToApp };

export function registerOidcRoutes(app: FastifyInstance, prisma: PrismaClient) {
  app.get('/auth/oidc/login', browserRoute, async (request, reply) => {
    const appCodeChallenge = await admitSignIn(request);
    const client = await discoverOidcClient(request.log);
    if (!client) return redirectSignInFailure(reply, 'provider_unavailable');
    const attempt = await issueOidcAttempt(prisma, appCodeChallenge);
    const authorizationUrl = client.authorizationUrl({
      scope: oidcConfig!.scopes,
      state: attempt.state,
      nonce: attempt.nonce,
      code_challenge: codeChallenge(attempt.codeVerifier),
      code_challenge_method: 'S256',
    });
    reply.header('Set-Cookie', oidcAttemptCookie(attempt));
    return reply.redirect(authorizationUrl);
  });

  app.get('/auth/oidc/callback', browserRoute, async (request, reply) => {
    await apiLimiter.consume(request.ip, requestCost(request)).catch(rejectRateLimited);
    const client = await discoverOidcClient(request.log);
    if (!client) return redirectSignInFailure(reply, 'provider_unavailable');
    const params = client.callbackParams(request.raw);
    const state = typeof params.state === 'string' ? params.state : undefined;
    const cookieAttempt = parseOidcAttemptCookie(request.headers.cookie);

    if (
      !state ||
      !cookieAttempt ||
      cookieAttempt.state !== state ||
      !(await consumeOidcAttempt(prisma, cookieAttempt))
    ) {
      return redirectSignInFailure(reply, 'expired');
    }

    let tokenSet;
    try {
      tokenSet = await client.callback(oidcConfig!.redirectUri, params, {
        state,
        nonce: cookieAttempt.nonce,
        code_verifier: cookieAttempt.codeVerifier,
      });
    } catch (err) {
      const failure = providerErrorLogFields(err);
      request.log.warn({ failure }, 'oidc_callback_failed');
      return redirectSignInFailure(
        reply,
        failure.code === 'access_denied' ? 'access_denied' : 'failed'
      );
    }

    const claims = tokenSet.claims();
    if (!claims.sub || typeof claims.iss !== 'string') {
      request.log.warn('oidc_identity_claims_missing');
      return redirectSignInFailure(reply, 'failed');
    }
    const displayName = displayNameFromClaims(claims as Record<string, unknown>);
    const globalRole = roleFromClaims(claims as Record<string, unknown>);
    const userId = await resolveIssuerScopedIdentity(
      prisma,
      claims.iss,
      claims.sub,
      displayName,
      globalRole
    );

    const code = await issueProdAuthCode(prisma, userId, cookieAttempt.appCodeChallenge);

    // Redirect to the app's custom URL scheme with the internal code.
    // The iOS app registers resonance:// so ASWebAuthenticationSession captures this redirect.
    const appCallbackUrl = new URL(config.appRedirectUri);
    appCallbackUrl.searchParams.set('code', code);
    reply.header('Set-Cookie', clearOidcAttemptCookie());
    return reply.redirect(appCallbackUrl.toString());
    // #lizard forgives: one linear job; its length is sequential steps, not mixed concerns
  });
}

type BrowserOidcAttempt = {
  state: string;
  nonce: string;
  codeVerifier: string;
  browserBinding: string;
  appCodeChallenge: string;
};

function codeChallenge(verifier: string): string {
  return crypto.createHash('sha256').update(verifier).digest('base64url');
}

function oidcAttemptCookie(attempt: BrowserOidcAttempt): string {
  const encoded = Buffer.from(JSON.stringify(attempt)).toString('base64url');
  const signature = crypto
    .createHmac('sha256', oidcConfig!.clientSecret)
    .update(encoded)
    .digest('base64url');
  return `${OIDC_COOKIE}=${encoded}.${signature}; HttpOnly; SameSite=Lax; Path=/auth/oidc/callback; Max-Age=600${
    oidcConfig && oidcConfig.redirectUri.startsWith('https:') ? '; Secure' : ''
  }`;
}

function parseOidcAttemptCookie(header: string | undefined): BrowserOidcAttempt | null {
  const value = header
    ?.split(';')
    .map((part) => part.trim().split('='))
    .find(([name]) => name === OIDC_COOKIE)?.[1];
  if (!value) return null;
  const [encoded, signature] = value.split('.');
  if (!encoded || !signature) return null;
  const expected = crypto
    .createHmac('sha256', oidcConfig!.clientSecret)
    .update(encoded)
    .digest('base64url');
  if (signature.length !== expected.length) return null;
  if (!crypto.timingSafeEqual(Buffer.from(signature), Buffer.from(expected))) return null;
  try {
    const parsed: unknown = JSON.parse(Buffer.from(encoded, 'base64url').toString('utf8'));
    if (!isBrowserOidcAttempt(parsed)) return null;
    return parsed;
  } catch {
    return null;
  }
}

function isBrowserOidcAttempt(value: unknown): value is BrowserOidcAttempt {
  if (!value || typeof value !== 'object') return false;
  const record = value as Record<string, unknown>;
  return ['state', 'nonce', 'codeVerifier', 'browserBinding', 'appCodeChallenge'].every(
    (key) => typeof record[key] === 'string' && record[key].length >= 20
  );
}

async function discoverOidcClient(log: FastifyBaseLogger) {
  if (!oidcConfig) {
    throw new ApiError(
      501,
      ErrorCodes.AUTH_NOT_CONFIGURED,
      'OIDC is not configured on this server'
    );
  }
  try {
    return await getOidcClient();
  } catch (err) {
    log.error({ failure: providerErrorLogFields(err) }, 'oidc_discovery_failed');
    return null;
  }
}
