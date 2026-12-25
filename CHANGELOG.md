# Changelog

Notable changes, grouped by area and newest first. This project follows a
lightweight version of [Keep a Changelog](https://keepachangelog.com/en/1.1.0/).

## 2026-12-07

- Archived. The repository is no longer maintained; see ARCHIVE.md.

## Unreleased

### Added

- German and English interface.
- App icon, launch screen, and privacy manifest.
- Teachers can delete a submitted or reviewed entry of their course, after a
  confirmation that names what is lost. Students can still delete only drafts.
- Course enrolment from a CSV file with `npm run enrol`.
- Students can take back a submission that has not been sent, remove or replace a
  single recording, edit the details of a draft, watch their lesson videos, and
  import videos from Photos.
- The command `discardArtifact` removes a recording from a draft.
- `scripts/demo/capture-screenshots.sh` captures the published screenshots again.

### Changed

- New design in black and white. Feedback is attached to lettered marks on a time
  axis, and selecting a mark plays from there. The invented waveform is gone. See
  DESIGN.md.
- Signing out keeps entries on the device. Deleting them is a separate choice.
- Installed builds need an `https` server address in the build setting
  `RESONANCE_API_BASE_URL`.
- One lesson video can be about 45 minutes long (300 MiB); the remaining time is shown.
- Consent is asked for and stored with each lesson video. Students can withdraw a
  submitted video; feedback on it stays.
- `npm run erase` deletes a person or course with all recordings, after confirmation.
- A lost answer while a session is renewed no longer signs the device out.
- Default request limits per address: 1,000 requests and 60 sign-ins per minute.
- `createEntry`, `createFeedback`, and `discardArtifact` need no `baseVersion`.
- A failed browser sign-in always returns to the app, also when the request limit
  is reached (`?error=rate_limited`).
- Every server answer is sent with `Cache-Control: no-store`.
- Exported reports contain entries, reflections, marks, and feedback.

### Fixed

- Feedback of teachers could not be sent, because the app looked for a local copy
  of the student's entry.
- An edit made after a lost answer could be dropped or overwrite another device.
- Waiting work was not sent when the connection returned.
- Recordings ended when the screen locked itself, and a recording that the system
  stopped was deleted.
- Lesson videos filmed in landscape were saved sideways, and closing the camera
  deleted them without asking.
- Review screens stopped working when the access token expired after 15 minutes.
- Unsent feedback was lost when an iPad was rotated or its window resized.
- Signing out on the screen for another account's data deleted that data.
- Recording again deleted the earlier take even if the new one was cut short.
- Calendars with repeating events, time zones, or `webcal` links were read wrongly.
- Failed sign-ins were always reported as a problem with stored credentials.

- Artifact uploads now sign the `x-amz-checksum-sha256` header that clients are
  told to send. Strict S3 implementations previously rejected uploads that
  followed `requiredHeaders` (403 `SignatureDoesNotMatch`).
- Artifact completion returns exactly `artifact` and `currentVersion`; an
  internal `expired` flag no longer leaks into the response.
- Release iOS builds no longer contain the screenshot-capture path, which could
  install a fixture session and demo data when an environment variable was set.
  Debug builds define `DEBUG` again, so Settings > Debug demo-data actions work.
- CI sets `JWT_REFRESH_SECRET`, without which the server readiness probe could
  not start.

### Compatibility

- The unversioned resource routes are gone, including the reads (`GET /courses`,
  `/courses/:courseId`, `/courses/:courseId/entries`,
  `/courses/:courseId/review-queue`, `/entries/:entryId`,
  `/entries/:entryId/feedback`) as well as the mutations and legacy upload
  routes, and `GET /api/v1/me` (use `GET /auth/me`). Former retired routes now
  answer `404 NOT_FOUND` instead of `410`. The bundled iOS client uses only
  `/api/v1` and `/auth` routes.

### Architecture and tooling

- Server modules own their write rules: entry commands live in `entries`,
  feedback creation in `reviews`, media policy in `media`; `sync` is the command
  gateway. Advisory-lock namespaces live in `platform/database`. Module
  boundaries, route ownership, and the authenticated-request type are enforced
  by tests.
- iOS layers are enforced by `scripts/check-ios-layers.mjs`; the local-profile
  lifecycle moved to Core; the Xcode project uses folder-synchronized groups and
  `Package.swift` is removed.
- Local and CI S3 storage is SeaweedFS, because the pinned MinIO image can no
  longer be pulled. Existing `minio-data` Compose volumes are no longer used and
  can be removed with `docker volume rm`.
- The server type-checks tests, seeds, and benchmarks (`npm run typecheck`).
  SwiftLint analyzer rules now actually run (`./scripts/lint-swift.sh analyze`).
- Contract checks for the server run against live responses in Vitest;
  `scripts/validate-v1-contract.mjs` covers the contract document and the iOS
  projection.

### Performance and bounded work

- Paginate feedback history and load teacher review pages on demand. Review
  summaries now return marker counts, and the full marker array stays in entry
  detail. The feedback response uses the page envelope, so client and server
  must ship together.
- Bound media validation time, include streamed bodies in storage deadlines, and
  keep completion claims live for the whole storage operation.
- Move recording checksums off the main actor and bound local outbox queries and
  course reconciliation while preserving owner and retry semantics.
- Lease storage deletion jobs across workers and move revoked-token retention
  into bounded background maintenance, with supporting indexes.
- Run the two iOS compiler lanes independently and support opt-in local build
  reuse while keeping clean builds for compiler analysis.

### Architecture

- Reorganized the server as one Fastify/Prisma monolith with `app`, `platform`,
  and identity, courses, entries, media, reviews, and sync modules.
- Reorganized the SwiftUI target into `App`, `Core`, `Features`, and `SharedUI`.
- Made `POST /api/v1/sync/commands` the canonical external resource-mutation
  boundary and removed the legacy unversioned mutation routes.

### Identity

- Added issuer-scoped `ExternalIdentity` records so the same OIDC subject from
  different issuers cannot resolve to a single user.
- Extended OIDC attempts with browser-binding, nonce, and PKCE verifier hashes.
  The accompanying Prisma migration is additive.
- Bound native app PKCE to an app code challenge and exact application callback,
  separate from the browser-to-identity-provider PKCE exchange.

### Security and operations

- Rate-limit dependency readiness probes, scan tracked environment files for
  credential patterns, and bound nested API pages and iOS response buffering.
  Paginated reads may return fewer items than requested and must follow
  `nextCursor` until it is `null`.
- Require distinct, non-placeholder production JWT access and refresh signing
  secrets with at least 32 bytes of base64 or base64url key material.
- Guard the development database reset behind an exact local target,
  development mode, and explicit confirmation.
- Bind artifact uploads to content type, length, and SHA-256, then validate
  bounded ISO-BMFF M4A or MP4 container evidence before publication.

### Documentation

- Replaced obsolete flat-path and resource-route docs with the current module
  and command contracts.
- Added an app screenshot tour to the README and the static walkthrough, and
  relaxed the public-docs validator to allow tracked images with alt text.
