# Resonance iOS app

The iOS component is the offline-first SwiftUI client for students and teachers.
It owns local practice entries, protected media, authentication, course and
review interfaces, PDF export, and the durable synchronization outbox.

## Requirements

- iOS or iPadOS 17 or later
- macOS with Xcode, `xcrun`, and `xcodebuild`
- `jq` and an available iPhone Simulator for repository verification
- SwiftLint 0.63.2 for strict source linting

The tracked Xcode project and shared `ResonanceApp` scheme are the supported
build entry points, and the only build definition. The project uses
a folder-synchronized group: every file under `Sources/` belongs to the app
target, so adding, moving, or removing a file needs no project edit. The project
has no test target; the public repository contains no iOS tests. `Sources/Resources/Info.plist` is
excluded from bundle resources because the target reads it via
`INFOPLIST_FILE`.

## Run

Start the local server as described in [Development](../../docs/DEVELOPMENT.md),
then open `ResonanceApp.xcodeproj` and run the shared `ResonanceApp` scheme. The
target supports iPhone and iPad and has code signing disabled in the repository
configuration.

Debug builds use `http://localhost:4000`. Set `RESONANCE_API_BASE` in the Xcode
scheme environment to use another origin while developing. An installed build
takes its server only from the build setting `RESONANCE_API_BASE_URL`, which must
be an `https` origin. Without it the sign-in screen says that no server address
is set. Values with credentials, a path, query text, or fragments are rejected.

The native callback is `resonance://auth-callback`, and the server's
`APP_AUTH_REDIRECT_URI` must match it exactly.

## Source organization

| Path | Responsibility |
| --- | --- |
| `Sources/App/` | SwiftUI composition, app state, navigation, and demo and screenshot wiring |
| `Sources/Core/` | Domain values, SwiftData persistence, networking, security, media, calendar, export, feedback, and synchronization |
| `Sources/Features/` | Authentication, capture, courses, entries, export, feedback, review, settings, and sync-status flows |
| `Sources/SharedUI/` | Reusable theme tokens and presentation primitives |

Core depends on nothing above it, SharedUI may use Core, Features may use Core
and SharedUI, and App assembles the feature and service graph. Features read the
services App provides from the SwiftUI environment (`ErrorReporter`,
`\.apiClient`, `\.capturePresentation`) instead of referencing App types.
`node scripts/check-ios-layers.mjs` enforces these rules from type
declarations; both repository verifiers run it.

The outbox stores typed, versioned commands bound to the authenticated local
owner. `SyncManager` sends ready commands in FIFO order in batches of at most 25.
It stores each command exactly as first sent and repeats it unchanged after a
lost answer, so the server recognizes it. Work is sent when it is queued, when
the app becomes active, when the connection returns, and when a retry is due. Media upload follows its separate create-session, signed `PUT`, and
completion flow.

Read [Architecture](../../docs/ARCHITECTURE.md) and [API](../../docs/API.md)
before changing these boundaries.

## Build, test, and lint

Run from the repository root:

```bash
./scripts/verify-ios.sh
./scripts/lint-swift.sh lint
```

The verifier selects an available iPhone Simulator unless `IOS_DESTINATION` is
set, creates temporary DerivedData, runs the source-layer check, and builds
the Debug configuration through the shared scheme. It then compiles a Release build and a Debug
build with `RESONANCE_SCREENSHOTS` for a generic simulator. It also accepts
`IOS_TOOLCHAIN`, `IOS_EXPECTED_SWIFT_VERSION`,
and `IOS_DERIVED_DATA_PATH`.

## Demo data and screenshot capture

Debug builds offer Settings > Debug > Load demo data, which loads the
bundled mock-university fixture. Release builds compile the demo-data loader out.

Screenshot capture code compiles only when the `RESONANCE_SCREENSHOTS`
compilation condition is set, for example:

```bash
xcodebuild -project ios/ResonanceApp/ResonanceApp.xcodeproj -scheme ResonanceApp \
  -destination 'generic/platform=iOS Simulator' \
  'SWIFT_ACTIVE_COMPILATION_CONDITIONS=$(inherited) DEBUG RESONANCE_SCREENSHOTS' build
```

A capture build reads these launch environment variables; other builds ignore
them:

| Variable | Meaning |
| --- | --- |
| `RESONANCE_SCREENSHOT_MODE` | `1` enables a capture scenario with an in-memory store and a fake local session |
| `RESONANCE_SCREENSHOT_ROLE` | `student` (default) or `teacher` |
| `RESONANCE_SCREENSHOT_SCREEN` | Route such as `courses` (default), `new-entry`, `entry-detail`, `practice-review`, `teacher-review-queue`, or `feedback-editor`; see `ScreenshotScreen` for the full list |
| `RESONANCE_SCREENSHOT_STUDENT_USER_ID`, `RESONANCE_SCREENSHOT_TEACHER_USER_ID`, `RESONANCE_SCREENSHOT_PRIMARY_COURSE_ID` | Optional fixture ID overrides |

`./scripts/demo/capture-screenshots.sh` builds this configuration, starts its own
simulators, and writes the published images to
`demo/site/screenshots/`.

## Languages

English is the source language, German is in
`Sources/Resources/Localizable.xcstrings` and `InfoPlist.xcstrings`. Text in views
is localized by SwiftUI; text built elsewhere uses `String(localized:)`. Building
in Xcode adds new texts to the catalog, and
`node scripts/check-localizations.mjs` fails while one has no German version.

The full local CI lane additionally runs `./scripts/lint-swift.sh analyze`, which
builds the app and applies the SwiftLint analyzer rules, and verifies with the
exact Swift 6.3.3 toolchain.

## Generated and local files

Do not commit SwiftPM output, DerivedData, user workspace state, result bundles,
compiler logs, or local screenshots.

## Interface constraints

Use native SwiftUI navigation, lists, forms, toolbars, and accessibility
behavior. Keep lifecycle and privacy state legible without relying on color
alone, and preserve Dynamic Type, VoiceOver, keyboard, contrast, and Reduce
Motion behavior. Workflow-specific UI belongs in Features, and generic controls
and tokens belong in SharedUI. See [Design](../../DESIGN.md).
