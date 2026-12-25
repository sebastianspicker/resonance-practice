# OIDC integration

Production authentication uses the OIDC authorization code flow. A SAML-only
institution needs an operator-managed SAML-to-OIDC bridge; this repository does
not provide one.

## Flow

```text
iOS app -> GET /auth/login -> OIDC authorization
OIDC callback -> one-time internal application code -> POST /auth/session
```

The server persists a short-lived login attempt and stores hashes of state,
nonce, PKCE verifier, and browser binding. The browser receives the attempt in a
signed, HttpOnly cookie. A callback must match and consume the attempt before
the server exchanges the provider response and redirects to the app callback.

The native app generates a separate PKCE verifier. It sends the matching
`app_code_challenge` to `/auth/login`, receives the internal application code at
`APP_AUTH_REDIRECT_URI`, then sends the `codeVerifier` to `/auth/session`. This
native-app proof is separate from the browser-to-IdP PKCE verifier used during
the provider code exchange. The `redirectUri` in the session request must
exactly equal `APP_AUTH_REDIRECT_URI`.

## Required production configuration

Set `AUTH_MODE=prod`, an explicit `HOST`, `OIDC_DISCOVERY_URL`, `OIDC_CLIENT_ID`, `OIDC_CLIENT_SECRET`, and
`OIDC_REDIRECT_URI`, alongside the PostgreSQL, JWT, and S3 settings. Set
`CORS_ORIGINS` only if a browser client calls the API; the app does not need it. Use an exact
callback, HTTPS outside loopback validation, and an operator-managed secret
store.

`APP_AUTH_REDIRECT_URI` is the application callback and must match the client
configuration exactly. It is distinct from `OIDC_REDIRECT_URI`, the provider
callback. In production, use distinct random 32-byte base64 or base64url values
for `JWT_SECRET` and `JWT_REFRESH_SECRET`; placeholders are rejected.

## Identity mapping

Users resolve through an issuer-scoped `(issuer, subject)` pair stored in
`ExternalIdentity`, so matching subjects from different issuers stay distinct.
The migration is additive: it adds external identity records and OIDC
attempt-binding fields without replacing existing internal user IDs.

The configured role claim maps exactly to the configured teacher value; every
other value maps to student. This global role is informational: what a person may
do in a course depends only on their course membership.

## Enrolment

People can sign in without a course and then see an empty list. Enrol them from a
CSV file, before or after their first sign-in:

```csv
issuer,subject,displayName,courseId,courseTitle,role
https://login.example.edu,ab12345,Lea Weber,PIANO_1,Piano 1,student
```

`issuer` and `subject` must match the `iss` and `sub` claims of the identity
provider; `role` is `student` or `teacher`.

```bash
cd server
npm run build
npm run enrol -- roster.csv
npm run enrol -- roster.csv --apply
```

The first call only checks the file. `--apply` needs `DATABASE_URL` in the
environment. It adds people, courses, and memberships and updates course titles
and course roles. It never removes anyone, and running it twice changes nothing.

## Validation

Validate a real integration in a disposable TLS, PostgreSQL, and S3-compatible
environment with synthetic student and teacher accounts. Cover successful
sign-in, invalid or replayed attempts, refresh rotation, logout, role mapping,
and denied course access. A browser redirect alone does not prove client
callback handling or course authorization.
