# Security model

## Implemented boundaries

- Authenticated routes require bearer access tokens. When a refresh token is
  replayed, the affected token family is revoked.
- Development authentication is loopback-only. Production login uses the OIDC
  authorization code flow.
- OIDC attempts are short-lived and single-use, and the server retains hashes of
  state, nonce, PKCE verifier, and browser binding. `ExternalIdentity` maps
  issuer and subject together, so a subject is never assumed globally unique.
- Native app sign-in adds a second PKCE boundary: the login request carries an
  app code challenge, and the session exchange must present its matching
  verifier and the exact configured app callback URI.
- Production JWT access and refresh signing secrets are distinct random 32-byte
  base64 or base64url values. Startup rejects documented placeholders, repeated
  material, and invalid encoding.
- Course membership and entry ownership are enforced in server application code.
  A global teacher role does not grant access to student drafts. Only teachers of
  the course can delete submitted or reviewed work, and doing so is permanent.
- Resource changes use typed commands with operation IDs, receipts, owner
  binding, and optimistic versions.
- Artifact sessions issue scoped upload capabilities. Protected downloads are
  short-lived, authorized, and returned with `Cache-Control: no-store`. Upload
  signatures bind length and padded-base64 SHA-256; completion checks type,
  length, and checksum, and publishes only M4A and MP4 files with the expected brand
  and tracks.
- API logs carry neither the query of sign-in requests nor identity-provider
  tokens. Fastify applies request limits, rate limits, security headers, and stable
  error responses.

## Client boundaries

The client persists local work bound to the authenticated local owner. Tokens
and local identity data use Keychain-backed storage. Feature UI must not bypass
the typed Core outbox or the authorization rules.

## Operator responsibilities

This repository does not provide production operations. An operator must supply
TLS, runtime secrets, patched PostgreSQL and storage, encryption,
network controls, backups, restoration tests, retention, logging, monitoring,
alerting, and live OIDC validation. The local Compose credentials and storage
configuration are development defaults, not production settings.

Behind a TLS-terminating proxy, set the optional production-only `TRUST_PROXY`
to the proxy IP addresses or CIDR ranges so rate limits see the real client
address instead of the proxy. List only proxy addresses: a listed client range
can spoof its address through `X-Forwarded-For` and evade per-client limits.
The setting is rejected in development mode, whose loopback-only check depends
on the socket address.

A refresh token is replaced each time it is used, and using an old one ends the
session. There is one exception: within 30 seconds a used token is accepted once
more if its replacement was never used, because the answer may have been lost. The
replacement is then revoked.

Signing out revokes the refresh tokens of all devices of that person. An access
token that was already issued stays valid until it expires, by default after 15
minutes (`ACCESS_TOKEN_TTL_MINUTES`).

A bucket rule that expires objects under `artifacts/staging/` after 30 days
catches uploads that the server's own cleanup has lost track of.

Request limits count per client address and, once signed in, per user. A campus
that reaches the server through one shared address shares the address budget:
`API_RATE_LIMIT_PER_ADDRESS` (default 1,000 requests per minute) and
`AUTH_RATE_LIMIT_PER_ADDRESS` (default 60 sign-ins or refreshes per minute).
Lower them for a small installation.

`npm run erase` deletes one person or one course for good, with entries, feedback
and recordings. It only lists what would go until the printed ID is given with
`--confirm`. Build the server first and run the command with the server's own
environment settings. The running server then removes the files from object storage. For a
teacher this includes the feedback they wrote. Deleting rows directly in PostgreSQL
leaves the recordings behind. A person whose sign-in still works gets a new, empty
account at the next sign-in, so end their access at the identity provider first.

Students can withdraw a submitted video. The video and its marks are deleted;
feedback stays with the entry.

Report vulnerabilities through the [security policy](../SECURITY.md).

The development database reset is gated by development mode, a loopback
`resonance/public` target, and the exact
`RESONANCE_CONFIRM_DEV_DB_RESET=RESET_DEVELOPMENT_DATABASE` confirmation.
