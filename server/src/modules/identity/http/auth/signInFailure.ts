/** How a failed browser sign-in returns to the app. The browser sheet must never end on a page of JSON. */
import type { FastifyError, FastifyReply, FastifyRequest } from 'fastify';
import { config } from '../../../../platform/config.js';
import { ApiError } from '../../../../platform/http/errors.js';

export const OIDC_COOKIE = 'resonance_oidc_attempt';

/** Fixed vocabulary shared with the app; provider text is never passed through. */
type SignInFailure =
  | 'access_denied'
  | 'expired'
  | 'provider_unavailable'
  | 'rate_limited'
  | 'failed';

export function clearOidcAttemptCookie(): string {
  return `${OIDC_COOKIE}=; HttpOnly; SameSite=Lax; Path=/auth/oidc/callback; Max-Age=0`;
}

export function redirectSignInFailure(reply: FastifyReply, failure: SignInFailure) {
  const appCallbackUrl = new URL(config.appRedirectUri);
  appCallbackUrl.searchParams.set('error', failure);
  reply.header('Set-Cookie', clearOidcAttemptCookie());
  return reply.redirect(appCallbackUrl.toString());
}

/**
 * Error handler of the browser routes. It also sees what the rate-limit plugin rejects before the
 * handler runs. A malformed request or a server without sign-in stays an ordinary API error.
 */
export function returnSignInErrorToApp(
  error: FastifyError | ApiError,
  request: FastifyRequest,
  reply: FastifyReply
) {
  const status = error.statusCode ?? 500;
  if (status === 429) return redirectSignInFailure(reply, 'rate_limited');
  if (error instanceof ApiError || status < 500) throw error;
  request.log.error(error);
  return redirectSignInFailure(reply, 'failed');
}
