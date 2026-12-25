/** Environment-backed runtime configuration and validated operational limits. */
import { isIP } from 'node:net';

if (process.env.NODE_ENV !== 'test') {
  try {
    process.loadEnvFile();
  } catch (error) {
    if ((error as { code?: string }).code !== 'ENOENT') throw error;
  }
}

function requireEnv(name: string): string {
  const value = process.env[name];
  if (!value || !value.trim()) {
    throw new Error(`Missing environment variable: ${name}`);
  }
  return value;
}

const DOCUMENTED_SECRET_PLACEHOLDERS = new Set([
  'change-me-generate-a-real-secret-at-least-32-chars',
  'change-me-generate-a-different-secret',
  'change-me',
]);

/** Production signing material must be explicit, unique, and at least 256 bits. */
function requireProductionSigningKey(name: string, value: string): void {
  if (value !== value.trim() || /\s/.test(value)) {
    throw new Error(`${name} must not contain whitespace.`);
  }
  if (DOCUMENTED_SECRET_PLACEHOLDERS.has(value.toLowerCase())) {
    throw new Error(`${name} must not use a documented placeholder.`);
  }
  if (/^(.)\1+$/.test(value) || /^(.{1,8})\1{3,}$/.test(value)) {
    throw new Error(`${name} must not use trivially repeated key material.`);
  }
  if (!/^[A-Za-z0-9+/_=-]+$/.test(value)) {
    throw new Error(`${name} must be base64 or base64url key material.`);
  }
  let decoded: Buffer;
  try {
    decoded = Buffer.from(value, 'base64');
  } catch {
    throw new Error(`${name} must be base64 or base64url key material.`);
  }
  if (
    decoded.length < 32 ||
    decoded.toString('base64').replace(/=+$/, '') !==
      value.replace(/=+$/, '').replace(/-/g, '+').replace(/_/g, '/')
  ) {
    throw new Error(`${name} must decode to at least 32 bytes of key material.`);
  }
}

function booleanEnv(name: string, fallback: boolean): boolean {
  const value = process.env[name];
  if (value === undefined) return fallback;
  if (value === 'true') return true;
  if (value === 'false') return false;
  throw new Error(`${name} must be "true" or "false".`);
}

function integerEnv(name: string, fallback: number, min: number, max: number): number {
  const value = Number(process.env[name] ?? fallback);
  if (!Number.isInteger(value) || value < min || value > max) {
    throw new Error(`${name} must be an integer between ${min} and ${max}.`);
  }
  return value;
}

type AuthMode = 'dev' | 'prod';

function readAuthMode(): AuthMode {
  const mode = process.env.AUTH_MODE ?? 'prod';
  if (mode !== 'dev' && mode !== 'prod') {
    throw new Error('AUTH_MODE must be "dev" or "prod"');
  }
  if (mode === 'dev' && process.env.NODE_ENV === 'production') {
    throw new Error('AUTH_MODE=dev must not be used with NODE_ENV=production.');
  }
  return mode;
}

function readHost(authMode: AuthMode): string {
  const host = process.env.HOST?.trim();

  if (authMode === 'dev') {
    if (host && !['127.0.0.1', '::1', 'localhost'].includes(host)) {
      throw new Error('AUTH_MODE=dev requires HOST to be a loopback address.');
    }
    return host || '127.0.0.1';
  }

  if (!host) {
    throw new Error('AUTH_MODE=prod requires HOST to be set explicitly.');
  }
  if (host.includes('://') || /\s/.test(host)) {
    throw new Error('HOST must be a hostname or IP address without a URL scheme.');
  }
  return host;
}

type OidcEnv = {
  discoveryUrl: string | undefined;
  clientId: string | undefined;
  clientSecret: string | undefined;
  redirectUri: string | undefined;
};

function readOidcEnv(): OidcEnv {
  return {
    discoveryUrl: process.env.OIDC_DISCOVERY_URL,
    clientId: process.env.OIDC_CLIENT_ID,
    clientSecret: process.env.OIDC_CLIENT_SECRET,
    redirectUri: process.env.OIDC_REDIRECT_URI,
  };
}

function hasCompleteOidcEnv(env: OidcEnv): env is {
  discoveryUrl: string;
  clientId: string;
  clientSecret: string;
  redirectUri: string;
} {
  return Boolean(env.discoveryUrl && env.clientId && env.clientSecret && env.redirectUri);
}

function requireProdOidcEnv(env: OidcEnv) {
  if (!hasCompleteOidcEnv(env)) {
    throw new Error(
      'AUTH_MODE=prod requires OIDC_DISCOVERY_URL, OIDC_CLIENT_ID, OIDC_CLIENT_SECRET, and OIDC_REDIRECT_URI to be set.'
    );
  }
}

function isLoopbackHost(hostname: string): boolean {
  return hostname === 'localhost' || hostname === '127.0.0.1' || hostname === '::1';
}

/** Production remote dependencies must be encrypted; local development may use HTTP. */
function requireProductionHttps(name: string, rawUrl: string): void {
  let url: URL;
  try {
    url = new URL(rawUrl);
  } catch {
    throw new Error(`${name} must be an absolute URL.`);
  }
  if (!isLoopbackHost(url.hostname) && url.protocol !== 'https:') {
    throw new Error(`${name} must use HTTPS outside loopback development.`);
  }
}

/**
 * Validates that a dev login callback URL uses an allowed scheme.
 * Only `resonance://` (app custom scheme) and `http://localhost` are permitted.
 * Exported for testing.
 */
function validateDevCallbackUrl(url: string): string {
  let parsed: URL;
  try {
    parsed = new URL(url);
  } catch {
    throw new Error(
      'DEV_LOGIN_CALLBACK_URL must start with "resonance://" or "http://localhost". ' +
        `Got: "${url}"`
    );
  }

  if (parsed.protocol === 'resonance:') {
    return url;
  }

  if (parsed.protocol === 'http:' && parsed.hostname === 'localhost') {
    return url;
  }

  throw new Error(
    'DEV_LOGIN_CALLBACK_URL must start with "resonance://" or "http://localhost". ' +
      `Got: "${url}"`
  );
}

function isTrustProxyEntry(entry: string): boolean {
  const [address, prefix, ...rest] = entry.split('/');
  const version = isIP(address ?? '');
  if (version === 0 || rest.length > 0) return false;
  if (prefix === undefined) return true;
  // Very wide ranges (e.g. 0.0.0.0/0) would trust every client's forged X-Forwarded-For.
  return (
    /^\d{1,3}$/.test(prefix) && Number(prefix) >= 8 && Number(prefix) <= (version === 4 ? 32 : 128)
  );
}

/** Opt-in list of proxy addresses whose X-Forwarded-* headers are trusted; empty keeps Fastify's default. */
function readTrustProxy(authMode: AuthMode): string[] {
  const raw = process.env.TRUST_PROXY?.trim();
  if (!raw) return [];
  if (authMode === 'dev') {
    throw new Error('TRUST_PROXY must not be set when AUTH_MODE=dev.');
  }
  const entries = raw.split(',').map((entry) => entry.trim());
  if (!entries.every(isTrustProxyEntry)) {
    throw new Error('TRUST_PROXY must be a comma-separated list of IP addresses or CIDR ranges.');
  }
  return entries;
}

const authMode = readAuthMode();

/** Parse once at startup so invalid deployment configuration fails before serving requests. */
export const config = {
  port: Number(process.env.PORT ?? 4000),
  host: readHost(authMode),
  authMode,
  trustProxy: readTrustProxy(authMode),
  jwtSecret: requireEnv('JWT_SECRET'),
  accessTokenTtlMinutes: Number(process.env.ACCESS_TOKEN_TTL_MINUTES ?? 15),
  refreshTokenTtlDays: Number(process.env.REFRESH_TOKEN_TTL_DAYS ?? 7),
  dependencyTimeoutMs: Number(process.env.DEPENDENCY_TIMEOUT_MS ?? 10_000),
  /** Requests per minute from one network address. A campus often shares a single address. */
  rateLimits: {
    apiPerAddress: integerEnv('API_RATE_LIMIT_PER_ADDRESS', 1000, 1, 100_000),
    authPerAddress: integerEnv('AUTH_RATE_LIMIT_PER_ADDRESS', 60, 1, 10_000),
  },
  s3: {
    endpoint: requireEnv('S3_ENDPOINT'),
    region: process.env.S3_REGION ?? 'us-east-1',
    bucket: requireEnv('S3_BUCKET'),
    accessKey: requireEnv('S3_ACCESS_KEY'),
    secretKey: requireEnv('S3_SECRET_KEY'),
    forcePathStyle: booleanEnv('S3_FORCE_PATH_STYLE', true),
    presignTtlSeconds: Number(process.env.S3_PRESIGN_TTL_SECONDS ?? 900),
  },
  corsOrigins: (process.env.CORS_ORIGINS ?? '')
    .split(',')
    .map((origin) => origin.trim())
    .filter(Boolean),
  devUniversityName: process.env.DEV_UNIVERSITY_NAME ?? 'Mock University Conservatory',
  devLoginCallbackUrl: validateDevCallbackUrl(
    process.env.DEV_LOGIN_CALLBACK_URL ?? 'resonance://auth-callback'
  ),
  jwtRefreshSecret: requireEnv('JWT_REFRESH_SECRET'),
  appRedirectUri: process.env.APP_AUTH_REDIRECT_URI ?? 'resonance://auth-callback',
};

if (config.jwtSecret.length < 32) {
  throw new Error('JWT_SECRET must be at least 32 characters long for security.');
}

if (
  !Number.isFinite(config.port) ||
  !Number.isInteger(config.port) ||
  config.port < 1 ||
  config.port > 65535
) {
  throw new Error('PORT must be an integer between 1 and 65535.');
}

if (
  !Number.isFinite(config.accessTokenTtlMinutes) ||
  !Number.isInteger(config.accessTokenTtlMinutes) ||
  config.accessTokenTtlMinutes <= 0
) {
  throw new Error('ACCESS_TOKEN_TTL_MINUTES must be a positive integer.');
}

if (
  !Number.isFinite(config.refreshTokenTtlDays) ||
  !Number.isInteger(config.refreshTokenTtlDays) ||
  config.refreshTokenTtlDays <= 0
) {
  throw new Error('REFRESH_TOKEN_TTL_DAYS must be a positive integer.');
}

if (
  !Number.isFinite(config.dependencyTimeoutMs) ||
  !Number.isInteger(config.dependencyTimeoutMs) ||
  config.dependencyTimeoutMs < 100 ||
  config.dependencyTimeoutMs > 300_000
) {
  throw new Error('DEPENDENCY_TIMEOUT_MS must be an integer between 100 and 300000.');
}

if (
  !Number.isFinite(config.s3.presignTtlSeconds) ||
  !Number.isInteger(config.s3.presignTtlSeconds) ||
  config.s3.presignTtlSeconds < 1 ||
  config.s3.presignTtlSeconds > 604_800
) {
  throw new Error('S3_PRESIGN_TTL_SECONDS must be an integer between 1 and 604800.');
}

if (config.jwtRefreshSecret.length < 32) {
  throw new Error('JWT_REFRESH_SECRET must be at least 32 characters');
}

if (config.jwtRefreshSecret === config.jwtSecret) {
  throw new Error('JWT_REFRESH_SECRET must be distinct from JWT_SECRET');
}

if (config.authMode === 'prod') {
  requireProductionSigningKey('JWT_SECRET', config.jwtSecret);
  requireProductionSigningKey('JWT_REFRESH_SECRET', config.jwtRefreshSecret);
}

try {
  new URL(config.appRedirectUri);
} catch {
  throw new Error('APP_AUTH_REDIRECT_URI must be an absolute URL.');
}

if (config.authMode === 'prod') {
  requireProductionHttps('S3_ENDPOINT', config.s3.endpoint);
}

export const oidcConfig = (() => {
  const oidcEnv = readOidcEnv();

  if (config.authMode === 'prod') {
    requireProdOidcEnv(oidcEnv);
  }

  if (!hasCompleteOidcEnv(oidcEnv)) {
    return null;
  }

  if (config.authMode === 'prod') {
    requireProductionHttps('OIDC_DISCOVERY_URL', oidcEnv.discoveryUrl);
    requireProductionHttps('OIDC_REDIRECT_URI', oidcEnv.redirectUri);
  }

  return {
    discoveryUrl: oidcEnv.discoveryUrl,
    clientId: oidcEnv.clientId,
    clientSecret: oidcEnv.clientSecret,
    redirectUri: oidcEnv.redirectUri,
    /** OIDC claim name used to determine the user's role. Default: "role". */
    roleClaim: process.env.OIDC_ROLE_CLAIM ?? 'role',
    /** Claim value that maps to the teacher role. Default: "teacher". */
    teacherValue: process.env.OIDC_TEACHER_VALUE ?? 'teacher',
    /** Scopes to request from the IdP. */
    scopes: 'openid profile email',
  };
})();

/** Application limits extracted from inline magic numbers. */
export const limits = {
  /** Maximum number of markers per feedback item */
  maxMarkers: 50,
  /** Maximum length of individual marker text */
  maxMarkerTextLength: 1000,
  /** HTTP body size limit in bytes (1 MB) */
  bodyLimitBytes: 1_048_576,
  /** Dev auth code time-to-live in milliseconds (5 minutes) */
  devAuthCodeTtlMs: 5 * 60 * 1000,
  /** Maximum duration in seconds for a practice entry or artifact (8 hours) */
  maxDurationSeconds: 28_800,
  /** Maximum number of tags per entry */
  maxTags: 30,
  /** Maximum length of a single tag string */
  maxTagLength: 100,
  /** Maximum length of commentsText in feedback */
  maxCommentsTextLength: 10_000,
  /** Maximum marker timeSeconds (8 hours) */
  maxMarkerTimeSeconds: 28_800,
  /** Maximum length of auth code string */
  maxAuthCodeLength: 2048,
  /** Requests per minute for one signed-in user, whatever their address */
  userRateLimitMax: 100,
  /** Rate-limit window for auth endpoints */
  authRateLimitWindow: '1 minute',
  /** Maximum upload size for a single artifact in bytes (300 MiB, about 45 minutes of video) */
  maxUploadSizeBytes: 314_572_800,
  /** Shortest time for checking and copying one uploaded file inside the storage service */
  minCompletionTimeoutMs: 30_000,
} as const;
