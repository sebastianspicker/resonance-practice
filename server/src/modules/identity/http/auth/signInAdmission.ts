/** The common start of every sign-in page: spend the address budget, then read the app's challenge. */
import type { FastifyRequest } from 'fastify';
import { apiLimiter, rejectRateLimited, requestCost } from '../../../../platform/http/rateLimit.js';
import { validateAppCodeChallenge } from '../../application/auth.js';

export async function admitSignIn(request: FastifyRequest): Promise<string> {
  await apiLimiter.consume(request.ip, requestCost(request)).catch(rejectRateLimited);
  return validateAppCodeChallenge(
    (request.query as { app_code_challenge?: unknown }).app_code_challenge
  );
}
