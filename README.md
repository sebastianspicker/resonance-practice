# Resonance

> **Archived research project.** This repository is no longer maintained and is provided "as is", without warranty or support. It was part of a research project on music-practice evidence and timestamped teacher feedback in instrumental teaching. **Alternatives:** [Modacity](https://apps.apple.com/us/app/-/id1351617981), [Practice Now!](https://apps.apple.com/au/app/practice-now/id1612123384). See [Alternatives](#alternatives).

A music practice journal with timestamped teacher feedback.

> _Claude was used to polish and proof-read the code and documentation of this repository._

[![CI](https://github.com/sebastianspicker/resonance-practice/actions/workflows/ci.yml/badge.svg)](https://github.com/sebastianspicker/resonance-practice/actions/workflows/ci.yml)
[![Walkthrough](https://img.shields.io/badge/walkthrough-live-0a3fd1)](https://sebastianspicker.github.io/resonance-practice/)
[![License: MIT](https://img.shields.io/badge/license-MIT-blue.svg)](LICENSE)

Resonance is an offline-first practice journal for music students and their
teachers. Students record private practice audio (or consented teaching-lesson
video), note what they noticed, and submit an entry to a course. Teachers review
the submissions they can see and leave timestamped feedback.

<details>
<summary>Status and limitations</summary>

**Project status: archived research project.** Resonance was part of a research project on
music-practice evidence and timestamped teacher feedback in instrumental teaching. It is no
longer maintained and is provided "as is". The iOS and server source remain as a starting
point for adaptation; there is no hosted service or signed build. Review and test it before
reuse, including your deployment, access controls and recovery procedures. Responsibility
for adapting it lies with you.

**Disclaimer.** Recording and feedback features do not grant consent to
capture or share student or teacher media. You are responsible for
participant permissions, appropriate access, retention and the educational
interpretation of feedback; technical checks do not establish institutional
readiness.

</details>

Every change is written on the device first, so the app keeps working when the
connection drops. It sends waiting work when the connection returns while the app
is open, and otherwise the next time it is opened.

- Entries, audio, and reflections are saved on the device before anything
  touches the network.
- Teaching-lesson capture asks for everyone's consent before each recording.
- Teachers see only what their course membership exposes, and answer with
  lettered marks at exact places in the recording. Selecting a mark plays from
  there.
- The app is available in German and English.
- Every resource change flows through a single idempotent, owner-bound command
  endpoint, which is one typed sync contract.
- Media is private by default: uploads are checksum-bound; downloads are
  short-lived and authorized.

This repository is the source for the iOS app and the server it syncs with. The
[interactive walkthrough](https://sebastianspicker.github.io/resonance-practice/) is a
presentation-only page that uses mock data and does not connect to the app or
server.

## Screenshot tour

Captured from the iOS app running in a simulator against the deterministic demo
fixture. No real student data or recordings are shown.
`./scripts/demo/capture-screenshots.sh` captures them again.

<table>
  <tr>
    <td width="50%" align="center">
      <img src="demo/site/screenshots/iphone-prepare.png" width="260" alt="New entry with the steps Goal, Recording and Submission, a text field for the goal, and rows for kind, date, minutes and tags." />
      <br /><b>Goal</b>
      <br /><sub>Set the goal and optional details before recording.</sub>
    </td>
    <td width="50%" align="center">
      <img src="demo/site/screenshots/iphone-record-permission.png" width="260" alt="Recording step, ready to record, with a clock at 0:00, the microphone level and the button Start recording." />
      <br /><b>Recording</b>
      <br /><sub>A large clock and the microphone level. Everything is saved on the device first.</sub>
    </td>
  </tr>
  <tr>
    <td width="50%" align="center">
      <img src="demo/site/screenshots/iphone-reflect.png" width="260" alt="Recording with timeline and play button above a text field titled What did you notice." />
      <br /><b>Reflection</b>
      <br /><sub>Listen to the recording and note what you noticed.</sub>
    </td>
    <td width="50%" align="center">
      <img src="demo/site/screenshots/iphone-queued.png" width="260" alt="Screen titled Waiting for a connection, with a clock symbol, the goal, the recording and the reflection." />
      <br /><b>Waiting to send</b>
      <br /><sub>Offline, the entry waits on the device, and the teachers cannot see it yet.</sub>
    </td>
  </tr>
  <tr>
    <td width="50%" align="center">
      <img src="demo/site/screenshots/iphone-review.png" width="260" alt="Screen titled Ready to submit, with goal, recording, reflection and a note that the device is offline." />
      <br /><b>Before submitting</b>
      <br /><sub>Check goal, recording and reflection once more, also offline.</sub>
    </td>
    <td width="50%" align="center">
      <img src="demo/site/screenshots/iphone-submitted.png" width="260" alt="Screen titled Submitted, saying that the teachers of the course can see the entry now." />
      <br /><b>Submitted</b>
      <br /><sub>The teachers of the course can see the entry.</sub>
    </td>
  </tr>
  <tr>
    <td width="50%" align="center">
      <img src="demo/site/screenshots/iphone-feedback.png" width="260" alt="Entry with feedback: mark A on the timeline at 0:22 and the same letter next to the note Timing slips here." />
      <br /><b>Feedback</b>
      <br /><sub>A lettered mark stands on the timeline and beside the teacher’s note. Tapping it plays from there.</sub>
    </td>
    <td width="50%" align="center">
      <img src="demo/site/screenshots/ipad-review.png" width="260" alt="iPad with the course list on the left and a student’s submission with recording, reflection and feedback form on the right." />
      <br /><b>Teacher’s review</b>
      <br /><sub>Status, comment and marks for a student’s recording.</sub>
    </td>
  </tr>
  <tr>
    <td width="50%" align="center">
      <img src="demo/site/screenshots/ipad-reflect.png" width="260" alt="iPad with the list of courses and tools on the left and the reflection step on the right." />
      <br /><b>iPad</b>
      <br /><sub>Courses beside the current entry.</sub>
    </td>
    <td width="50%" align="center">
      <img src="demo/site/screenshots/iphone-reflect-dark.png" width="260" alt="The reflection step in dark appearance." />
      <br /><b>Dark appearance</b>
      <br /><sub>The reflection step in dark mode.</sub>
    </td>
  </tr>
  <tr>
    <td width="50%" align="center">
      <img src="demo/site/screenshots/iphone-reflect-large-text.png" width="260" alt="The reflection step with a large accessibility text size; long words wrap." />
      <br /><b>Larger text</b>
      <br /><sub>Text wraps instead of being cut off.</sub>
    </td>
  </tr>
</table>

The same tour is available as a gallery on the
[walkthrough site](https://sebastianspicker.github.io/resonance-practice/#screenshots).

## Components

| Path | Purpose | Runtime and lifecycle |
| --- | --- | --- |
| [`ios/ResonanceApp/`](ios/ResonanceApp/README.md) | Offline SwiftUI client: local persistence, capture, review, and synchronization | iOS/iPadOS 17+, built with Xcode |
| [`server/`](server/README.md) | Fastify API: identity, authorization, persistence, media sessions, and synchronization | Private Node.js 24 package, built and run as one server monolith |
| [`demo/site/`](demo/site/README.md) | Presentation-only browser walkthrough | Dependency-free static files, published independently with GitHub Pages |
| [`contracts/`](contracts/v1-api-contract.json) | Canonical v1 routes and cross-client wire vocabulary | Repository validation checks the document, server routes, and Swift networking models |
| [`infra/`](infra/docker-compose.yml) | Disposable PostgreSQL and S3-compatible storage (SeaweedFS) | Loopback-only Docker Compose for development and CI, not production |

The client and server build independently and share the v1 HTTP contract. Neither
is published as a reusable library. The
[architecture guide](docs/ARCHITECTURE.md) shows how it fits together in
diagrams: what runs where, what happens when a student records, submits or a
teacher reviews, the data model, CI, and a code map.

## Prerequisites

- Node.js 24.x and npm 10 or later
- Docker with Docker Compose for local PostgreSQL and S3-compatible storage
- macOS, Xcode, `xcrun`, `xcodebuild`, `jq`, and an available iPhone Simulator
  for the iOS verification lane

## Quick start

From the repository root:

```bash
cp server/.env.example server/.env
printf '\nJWT_REFRESH_SECRET=%s\n' "$(openssl rand -base64 32)" >> server/.env
docker compose -f infra/docker-compose.yml up -d

cd server
npm ci
npm run prisma:generate
npm run prisma:migrate
npm run prisma:seed
npm run dev
```

The development server listens on `127.0.0.1:4000` by default. Open
`ios/ResonanceApp/ResonanceApp.xcodeproj` and run the shared `ResonanceApp`
scheme to start the client. The default endpoint is `http://localhost:4000` and
the native callback is `resonance://auth-callback`.

[Development](docs/DEVELOPMENT.md) covers test-database setup, demo fixtures,
iOS toolchain options, and the full validation matrix.

## Common checks

Run commands from the repository root unless a different directory is shown.

| Purpose | Command |
| --- | --- |
| Repository contracts, docs, fixtures, and publication hygiene | `./scripts/verify-repository.sh` |
| Server type-check and build | `cd server && npm run typecheck && npm run build` |
| Server lint, dead-code, and duplication checks | `cd server && npm run quality` |
| Server formatting check | `cd server && npm run format:check` |
| iOS layering and build | `./scripts/verify-ios.sh` |
| Public Markdown links and images | `node scripts/validate-public-docs.mjs` |
| Full local CI with disposable services | `./scripts/ci-local.sh --with-docker` |

The full local CI lane also needs Docker-based ShellCheck and actionlint,
SwiftLint 0.63.2, and the exact Swift 6.3.3 toolchain. It creates or reuses the
loopback `resonance_test` database. Review the safety requirements in
[Development](docs/DEVELOPMENT.md) before running database commands.

## Documentation

- [Product](PRODUCT.md): supported workflows and product boundaries.
- [Design](DESIGN.md): marks, colours, type, wording, and the sign.
- [Architecture](docs/ARCHITECTURE.md): component ownership, dependency rules,
  state, and runtime flows.
- [API](docs/API.md): current HTTP routes and synchronization contract.
- [Development](docs/DEVELOPMENT.md): setup, configuration, fixtures, tests, and
  quality checks.
- [Security model](docs/SECURITY.md) and [security policy](SECURITY.md):
  implemented controls, operator obligations, and private reporting.
- [OIDC integration](docs/SSO_BRIDGE.md): provider and native-app sign-in
  boundaries.
- [Contributing](CONTRIBUTING.md), [support](SUPPORT.md), and
  [releasing](docs/RELEASING.md): project workflows and scope.

## Alternatives

These apps are maintained and cover practice tracking and teacher-student review.

| Project | What it is | Type | Link |
| --- | --- | --- | --- |
| Modacity | Practice tracking and deliberate-practice app | commercial | <https://apps.apple.com/us/app/-/id1351617981> |
| Practice Now! | Teacher-student practice and review app | commercial | <https://apps.apple.com/au/app/practice-now/id1612123384> |

## License

Resonance is available under the [MIT License](LICENSE).

## Repository naming

The repository is now [`resonance-practice`](https://github.com/sebastianspicker/resonance-practice), previously `resonance`. The product name and existing runtime, package, and data identifiers remain unchanged. The demo is at [the new Pages address](https://sebastianspicker.github.io/resonance-practice/).
