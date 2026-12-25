import type { FastifyRequest } from 'fastify';

/** Sign-in URLs carry one-time codes and state in their query, so only the path is logged. */
export function requestLogFields(
  request: Pick<FastifyRequest, 'method' | 'url' | 'host' | 'ip'>
): Record<string, unknown> {
  const isSignIn = /^\/(auth|dev)\//.test(request.url);
  return {
    method: request.method,
    url: isSignIn ? request.url.split('?', 1)[0] : request.url,
    host: request.host,
    remoteAddress: request.ip,
  };
}

/** The parts of an identity-provider error that are safe to log; the full object can hold an ID token. */
export function providerErrorLogFields(error: unknown): Record<string, unknown> {
  if (!(error instanceof Error)) return { name: typeof error };
  const code = (error as { error?: unknown }).error;
  return {
    name: error.name,
    message: error.message,
    ...(typeof code === 'string' ? { code } : {}),
  };
}
