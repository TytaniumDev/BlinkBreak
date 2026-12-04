# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Project Overview

BlinkBreak is an iOS app that enforces the 20-20-20 rule for eye strain: every 20 minutes, the user is alerted to look at something 20 feet away for 20 seconds. The alert is delivered via **AlarmKit** (iOS 26.1+) — a full-screen alarm takeover whose system Stop button starts the break (a "Skip break" button skips it). Plays at alarm volume regardless of silent switch / Focus / DND. Supports an optional weekly schedule for automatic start/stop.

It runs on iPhone (portrait + landscape), iPad (fully resizable), and Apple silicon Macs as the iPad app ("Designed for iPad").

Tyler is a Flutter expert new to iOS/Swift — code comments frame SwiftUI concepts in terms of Flutter analogues where helpful.

## Commands

### Test (fast — use during iteration)
```bash
./scripts/test.sh
```
Runs the BlinkBreakCore unit suite via `swift test`. Sub-second runtime (~150 tests). All business logic lives in `BlinkBreakCore` and is covered by these unit tests with injected mocks. Works on macOS (Xcode or Command Line Tools) and on Linux with a Swift 6 toolchain.

### Test — integration (slow — final verification only)
```bash
./scripts/test-integration.sh
```
Runs the XCUITest integration suite — end-to-end tests that drive the iOS app through a real simulator. Takes ~4 minutes. **Do not run during iteration.** Run it before every PR (see Test structure → Integration tests), and when you suspect a change might have broken end-to-end behavior that the unit tests can't catch.

The suite covers: app launch, idle state, start/stop transitions, full break cycle (running → breakPending → breakActive → running), state reconciliation across app terminate + relaunch, rapid start/stop stress testing, and landscape layout. `launchForIntegrationTest` sets `BB_UI_TESTING=1`, `BB_BREAK_INTERVAL=3` and `BB_LOOKAWAY_DURATION=3` so a full cycle runs in ~6 seconds of wall-clock time instead of 20 minutes + 20 seconds.

**What the integration suite does NOT cover** (requires on-device manual verification):
- Tapping the buttons on the system alarm UI (the App Intents path), especially with the app killed
- Focus Mode break-through semantics
- Actual custom alarm sound playback through the speaker

The script automatically runs `xcrun simctl erase all` before each invocation to avoid the intermittent "Application failed preflight checks" flake where stale runner bundles fail to launch.

### Lint
```bash
./scripts/lint.sh
```
Two checks: (1) a grep-based forbidden-import scan that fails if any file under `Packages/BlinkBreakCore/Sources/` imports `SwiftUI`, `UIKit`, `WatchKit`, `WatchConnectivity`, `UserNotifications`, `AlarmKit`, `ActivityKit`, `AppIntents`, `EventKit`, or `Sentry`; (2) `swiftlint` if installed.

### Build
```bash
./scripts/build.sh
```
Runs `swift build` on BlinkBreakCore, then `xcodegen generate` + `xcodebuild build` on the iOS scheme. Skips the xcodebuild phase if only Command Line Tools are installed.

### Generate Xcode project
```bash
xcodegen generate
```
`BlinkBreak.xcodeproj` is gitignored and generated from `project.yml`. Edit `project.yml`, not the generated xcodeproj.

## Architecture

### UI / business-logic separation is non-negotiable

All business logic lives in `Packages/BlinkBreakCore/`, a local Swift Package. The package imports nothing platform-specific — no `SwiftUI`, `UIKit`, `WatchKit`, `AlarmKit`, `AppIntents`, `EventKit`, or third-party SDKs. This is enforced by `scripts/lint.sh` and is the fundamental architectural rule.

- **Views** depend on `SessionControllerProtocol`, not on the concrete `SessionController` class. Views read `state` / `canPause` and call protocol methods (`start()`, `stop()`, `pause()`, `startBreak()`, `takeBreakNow()`, `reconcile()`, `updateSchedule(_:)`, `updateAlarmSound(muted:)`, `updateMeetingSettings(_:)`, `availableCalendars()`). Views contain no conditional business logic beyond a `switch` on `SessionState`.
- **A visual-iteration PR should only touch files under `BlinkBreak/Views/`.** Colors and layout constants live in `Views/Theme.swift`. If such a PR touches `BlinkBreakCore`, something is wrong and the PR should be split.
- **SwiftUI previews use `PreviewSessionController`**, a mock that conforms to `SessionControllerProtocol`. Every view has a `#Preview` for each applicable state.
- **Every screen uses `AdaptiveScreen`** (`Views/Components/`), which caps content at a readable width, scrolls when the window is short, and pins the action buttons at the bottom. New screens must use it so they work at every iPhone/iPad/Mac window size.

### The three software units

1. **`BlinkBreakCore` (local Swift Package, Swift 6 language mode)** — `SessionController` (the `@Observable` state machine), `SessionState` (derived UI state), `SessionRecord` (persisted phase + owned alarm), `AlarmSchedulerProtocol` + `AlarmEventDiffer` (alarm-list snapshots → events), `AlarmButtonHandler` (what an alarm-button tap does), `WatchSync` (phone ↔ Watch messages, `WatchLinkProtocol`) + `WatchAlertPlanner` (the Watch app's only logic), `CalendarProviderProtocol` + `MeetingSettings` + `MeetingSkip` (meeting skipping), `PersistenceProtocol` + `UserDefaultsPersistence`, `WeeklySchedule` + its evaluation math, `SerialTaskQueue`, `AppLogger`, `BlinkBreakConstants`.
2. **`BlinkBreak` (iOS app target, Swift 6 language mode)** — `@main BlinkBreakApp`, `AppEnvironment` (composition root that owns the one shared `SessionController`), `AlarmKitScheduler` (concrete `AlarmManager.shared` wrapper), `EventKitCalendarProvider` (concrete EventKit wrapper), `AlarmIntents.swift` (the alarm-button App Intents), `Feedback/` (Sentry feedback via an environment-injected `FeedbackReporting`), SwiftUI views in `Views/`, small reusable components in `Views/Components/`, `WCSessionWatchLink` (the phone's end of WatchConnectivity).
3. **`BlinkBreakWatch` (watchOS app target, embedded in the iOS app)** — mirrors the phone's alarm; no session of its own. `WatchCoordinator` runs `WatchAlertPlanner` and its actions, `WatchPhoneLink` (WatchConnectivity), `WatchAlertCenter` (local notifications repeated at 0/15/30/45 s until answered), and one stateless screen, `WatchRootView`. Bundle ID `com.tytaniumdev.BlinkBreak.watchkitapp`, signed with its own match profile.

### State machine

`SessionRecord.Phase` is persisted: `idle`, `scheduled` (weekly schedule pre-booked the next window's first break), `running`, `lookingAway`. `SessionState` is derived from the record plus the clock: `idle`, `running(breakAt:)`, `breakPending`, `breakActive(endsAt:)`, `paused(until:)`.

- The break alarm fires → `breakPending`. Stop on the alarm (or "Start break" in-app) → look-away alarm booked → `breakActive`. "Skip break" on the break alarm skips straight to the next cycle.
- The look-away alarm fires → next cycle → `running`. Its only button is Stop.

### Weekly schedule, pause, and manual sessions

- **Schedule-started sessions** (`SessionRecord.wasAutoStarted`) follow the live schedule and stop when `WeeklySchedule.isActive` turns false.
- **Manually started sessions** (including Resume) capture `SessionRecord.scheduledStopAt` = the end of the schedule window open at start, or the next one to open (`WeeklySchedule.currentOrNextWindowEnd`). They stop there; if a new window is already open by then, the schedule takes over. With the schedule off they have no stop time.
- **Pause** (`SessionController.pause()`, gated by `canPause`: session active + a schedule window open now) cancels the session's alarms and stops with `pausedUntil` = window end and `manualStopDate` = now; the next window is pre-booked as usual. The UI shows `.paused(until:)` until `pausedUntil`, then the pause lapses to `.idle`. `start()` doubles as Resume.
- A manual stop or pause is carried on the pre-booked record, so editing the schedule can't restart the session in the same window.

### Skipping breaks during meetings

With `MeetingSettings.isEnabled`, every break the controller books is checked against the calendar (`CalendarProviderProtocol`, EventKit in the app). A break that lands inside a meeting moves to the first later slot on the same 20-minute grid that isn't in one (`MeetingSkip.firstFreeSlot`) — skipped, not delayed. A meeting is a timed, non-Free, non-declined event on a calendar not in `excludedCalendarIds`; all-day events never count. The booked break is re-checked on calendar changes (`EKEventStoreChanged` while the app is alive), on `reconcile()`, and when the settings change; a re-check only ever moves a break later and never touches a ringing alarm. If the moved break would land past a manual session's window end, the session stops. EventKit sees whatever accounts are on the device, so a work calendar counts only if it (or a copy of it) is in the iPhone's Calendar app.

### How the cycle advances (important)

- **Alarm buttons run App Intents** (`BreakButtonIntent` on Stop, `StopButtonIntent` on Skip break; the names predate the swap and stay because booked alarms refer to them by type name). Both go through `AlarmButtonHandler`, which stops the alarm first, so the alert clears on a paired Apple Watch too, then calls `SessionController.respond(to:alarmId:)`, which books the next alarm. iOS runs them even when the app isn't open. This is what keeps the cycle going when the app has been killed.
- **While the app is alive**, `AlarmKitScheduler` turns `alarmUpdates` into `.alerting` / `.removed` events. The look-away alarm ringing rolls the cycle on. An alarm removed with no intent response is treated as skipped after `BlinkBreakConstants.missingAlarmGrace`.
- **`reconcile()`** runs when the app becomes active (`RootView`, `onChange(of: scenePhase, initial: true)`). It catches up on missed transitions, cancels alarms the session doesn't own, and applies the schedule.
- **The weekly schedule pre-books** the first break of the next window as a normal AlarmKit alarm. There is no background task.
- **Every transition runs on `SessionController`'s serial queue.** Transitions are `private` methods that assume they're on the queue; public methods enqueue them. Never call a public controller method from inside a transition (it would wait on itself).

### Apple Watch

The phone owns the session; the Watch only mirrors it. Whenever the session's alarm changes, `SessionController` publishes a `WatchSnapshot` ("ring for alarm X at T", or nothing) through `WatchLinkProtocol`. Latest wins, so a lost message is fixed by the next one and the devices can't drift. The Watch books one local alert per snapshot (`WatchAlertPlanner`) and reports taps back as `WatchCommand`s, which the phone handles like taps on its own alarm (`respondFromWatch` stops the phone's alarm first). "Start break" on the Watch books a provisional 20-second look-away right away, replaced by the phone's real one when it arrives. On the wire: the phone sends snapshots as WatchConnectivity application context (delivered even when the Watch app isn't running) plus a live message when reachable; the Watch sends taps as a live message (wakes the iPhone app) or a queued user-info transfer. `BlinkBreakApp.init` builds the controller up front so the Watch link is listening when iOS launches the app in the background for a tap.

### Persistence + reconciliation

`SessionRecord` (phase, alarmId, alarmFiresAt, wasAutoStarted, manualStopDate, pausedUntil, scheduledStopAt) is persisted to `UserDefaults` under `BlinkBreak.Session.v2` (meeting settings under `BlinkBreak.MeetingSettings`). AlarmKit is the source of truth for what is actually scheduled or ringing (`AlarmManager.shared.alarms`); the record says which of those alarms the session owns and what it means. Nothing else caches alarm state.

## Test structure

Two layers. **Run unit tests during iteration; run integration tests only as final verification.**

### Unit tests (fast — milliseconds)

- **Location:** `Packages/BlinkBreakCore/Tests/BlinkBreakCoreTests/` using the Swift Testing framework (`import Testing`, `@Test`, `#expect`).
- **Runner:** `./scripts/test.sh` → `swift test`.
- **Design:** Protocol-based dependency injection. `SessionControllerFixture` (in `TestFixtures.swift`) wires the controller to `MockAlarmScheduler`, `InMemoryPersistence`, a `NowBox` virtual clock, a GMT calendar, and a `ManualSleeper` that holds grace periods and timed wake-ups until the test calls `releaseSleepsAndSettle()`. Public controller methods are `async` and awaited directly; alarm events use `settle()`.
- **When to add a unit test:** Always, for any new state-machine transition, alarm path, or reconciliation case. Write the failing test first, watch it fail, make it pass.

### Integration tests (slow — minutes)

- **Location:** `BlinkBreakUITests/` — XCUITest target that builds alongside the iOS app. Swift 6 language mode; test classes are `@MainActor` and use `setUp() async throws`.
- **Runner:** `./scripts/test-integration.sh` → `xcodebuild test -scheme BlinkBreakUITests`.
- **When to run:** before every PR, as the final check. Also run it mid-task if you suspect a change broke end-to-end behavior the unit tests can't catch. It needs Xcode and an iOS simulator; where those aren't available (Linux, Command Line Tools only), say in the PR description that the suite wasn't run.
- **Launch hooks (DEBUG builds only):** `BB_UI_TESTING=1` makes alarms use the system default sound, because — as observed on the iOS 26.4 simulator runtime — SpringBoard crashes with `-[AVAudioSession reporterID]: unrecognized selector` when an alarm plays a bundled sound, and that runtime can't load the default tone (`UITestSupport.swift`). Revisit when the simulator runtime changes — a runtime that can load the default tone would make UI-test alarms audible and may reintroduce the crash; `BB_BREAK_INTERVAL` / `BB_LOOKAWAY_DURATION` shorten the cycle (`BlinkBreakConstants`); `-BB_RESET_DEFAULTS` wipes all stored data at launch. `launchForIntegrationTest` sets all of these.
- **AlarmKit permission:** the app always asks for real; there is no bypass. Before the first launch of a run, `launchForIntegrationTest` calls `AlarmPermission.grantIfNeeded()`, which taps Start in a throwaway launch, taps Allow on the SpringBoard prompt, then stops. Every test then starts with permission granted. (`simctl privacy` has no AlarmKit service.)
- **Accessibility identifiers:** every state-bearing UI element carries an `accessibilityIdentifier` like `button.idle.start`, `button.running.stop`, `button.running.takeBreakNow`, `button.breakPending.startBreak`, `button.breakPending.stop`, `button.breakActive.stop`, `button.running.pause`, `button.paused.resume`, `label.running.countdown`. Tests query for these via the `A11y` enum in `BlinkBreakUITestsBase.swift`. Adding a new view state? Add its identifier to `A11y` and to the view.

### What neither layer covers (manual verification only)

- **Alarm buttons with the app killed.** Tap Stop / Skip break on the system alarm after swiping the app away; the next alarm must still be booked.
- **Focus Mode break-through.** No Focus Mode in the simulator.
- **Custom alarm sound playback.**
- **Meeting skipping against a real calendar** (EventKit permission prompt, synced work calendars).
- **Mac ("Designed for iPad") alarm behavior.**
- **Apple Watch delivery.** There's no AlarmKit on watchOS, and iOS mirrors an iPhone alarm to the Watch only while the iPhone is locked, so the Watch app rings with its own notifications. Check: it rings with the phone unlocked; a tap on either device clears both; whether the locked-phone case double-alerts. The unit tests cover the logic (`WatchLinkTests`, `WatchAlertPlannerTests`, `PhoneWatchInteractionTests`), not WatchConnectivity delivery.

Any PR that affects alarm behavior must exercise on-device manual verification before merging.

## Platform constraints

- **iOS 26.1+.** Required for AlarmKit (and its fixed Stop-button behavior).
- **Command Line Tools swift test workaround:** If only CLT is installed (no full Xcode.app), tests are run with `-Xswiftc -F /Library/Developer/CommandLineTools/Library/Developer/Frameworks` plus the matching `-Xlinker -F` and `-Xlinker -rpath` flags to locate Apple's Swift Testing framework. `scripts/test.sh` handles this automatically. Also, a `FoundationReExport.swift` file in BlinkBreakCore has `@_exported import Foundation` to work around a `_Testing_Foundation` cross-import issue in CLT-only environments.

## CI/CD conventions

Matches the `TytaniumDev` repo pattern established by Wheelson / HeadsUpCDM / MythicPlusDiscordBot:

- `.github/workflows/ci.yml` (`pull_request` trigger) calls `.github/workflows/ci-shared.yml` (reusable `workflow_call`).
- `ci-shared.yml` has three jobs: `Lint`, `Build`, `Test` — all on `macos-15` because iOS SDK requires macOS + Xcode. The `Standard` ruleset on `main` requires check names `CI / Lint`, `CI / Build`, `CI / Test`. **Do not rename the calling job ID (`CI`) in `ci.yml` or the reusable job IDs (`Lint`, `Build`, `Test`) in `ci-shared.yml`, and do not add extra triggers to `ci.yml`.**
- `.github/workflows/claude.yml` and `claude-code-review.yml` call the shared workflows in `TytaniumDev/.github/.github/workflows/` (same pattern as Wheelson).
- `.github/workflows/deploy-testflight.yml` runs on push to `main`. Secrets come from Doppler; the only GitHub secret is `DOPPLER_TOKEN` — see `README.md → TestFlight deployment`.

## Git workflow

- Never push directly to `main`.
- Every change goes through a feature branch + PR.
- The `Standard` ruleset on `main` requires `CI / Lint`, `CI / Build` and `CI / Test` to pass before merge.
- Labeling a PR `automerge` turns on GitHub's native auto-merge (`automerge-label.yml`); GitHub squash-merges it once the required checks pass. Removing the label turns auto-merge off.

## Key conventions

- Swift 6 language mode for BlinkBreakCore and the app target; iOS 26.1+ deployment target.
- All `BlinkBreakCore` types are `public` for the API surface the app target needs, `internal` for helpers.
- Every file in `BlinkBreakCore` has a file-level comment explaining its role and (where helpful) a Flutter analogue for Tyler.
- Components in `Views/Components/` are stateless, take everything as parameters, and have `#Preview` macros. Keep them small.
- Every SwiftUI view file has a `#Preview` for each state it can render.
- `SessionController` methods are the only place state mutations happen. Views never mutate state directly.
- Third-party SDKs (Sentry) stay out of views; views get services from the SwiftUI environment (see `Feedback/FeedbackReporting.swift`).
- When adding a new state-machine transition or alarm path: write the unit test first, watch it fail, make it pass. All existing unit tests must stay green after any `BlinkBreakCore` change.
- iOS app target is `BlinkBreak`; bundle ID `com.tytaniumdev.BlinkBreak`.
