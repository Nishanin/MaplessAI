# MapLess AI — Pratik Phase 5.2: Live Navigation Reliability Fixes

**Date:** 2026-12-06  
**Branch:** `main`  
**Owner:** Pratik (Spatial Intelligence & Navigation Subsystem)  
**Prerequisite Audit:** [PRATIK_PHASE_5_1_RELIABILITY_AUDIT.md](file:///e:/College/Third%20Year/ERI/Code%20Repository/docs/PRATIK_PHASE_5_1_RELIABILITY_AUDIT.md)

---

## 1. Objective & Boundaries

Resolve every software/integration reliability gap surfaced by the Phase 5.1 audit without rewriting pathfinding algorithms (`Dijkstra`, `A*`, `Yen`, `TraversalPolicy`, `PathfindingService`), modifying Nishant's `SensorService` PDR engine, or starting AI integration.

---

## 2. Issues, Root Causes & Implemented Fixes

### Issue 1 — Enabling `Auto Track` Did Not Start/Stop Shared `SensorService` Safely
- **Root Cause:** `_toggleLiveTracking` in [navigation_screen.dart](file:///e:/College/Third%20Year/ERI/Code%20Repository/apps/mobile/lib/features/mapping/presentation/screens/navigation_screen.dart) subscribed to `sensorStateProvider` without calling `SensorNotifier.start()`, and neither disabling `Auto Track` nor cancelling/disposing `NavigationScreen` stopped `SensorNotifier` when Navigation started it — while stopping unconditionally would risk killing sensors owned by `WalkthroughController` or Diagnostics.
- **Fix Implemented:**
  - `_toggleLiveTracking(true)` checks `ref.read(sensorStateProvider).isRunning`; only if idle does Navigation record `_navigationStartedSensor = true` and call `sensorNotifier.start()`.
  - Prevents duplicate listeners via `_sensorSub` / `_walkthroughSub` close-before-listen guards.
  - `_teardownSensorResources(...)` stops `SensorNotifier` **only** when `_navigationStartedSensor` is `true` AND `walkthroughProvider` is neither recording nor paused.

### Issue 2 — Floor Transition Anchor Not Rebased on Manual Floor / Step Confirmation
- **Root Cause:** `PositionEstimate` from Nishant's `SensorState` carries `floorId: null`. While explicit floor-aware estimates rebased `_sensorAnchor`, advancing manually past a vertical connector step (`advanceStep`, `previousStep`, `jumpToStep`, `confirmFloorTransition`) switched `NavigationController`'s implicit fallback floor onto `toFloorId` without rebasing `_sensorAnchor` (`originX, originY` stayed at Floor 1's start coordinates and `_lastRawPdrX/_lastRawPdrY` were unrecorded).
- **Fix Implemented ([navigation_controller.dart](file:///e:/College/Third%20Year/ERI/Code%20Repository/apps/mobile/lib/features/navigation/state/navigation_controller.dart), [navigation_screen.dart](file:///e:/College/Third%20Year/ERI/Code%20Repository/apps/mobile/lib/features/mapping/presentation/screens/navigation_screen.dart)):**
  - Tracked `_lastRawPdrX` and `_lastRawPdrY` in `NavigationController` across live `SensorState` updates.
  - Added `_maybeRebaseAnchorForStep`, `_resolveFloorEntryNode`, `_rebaseAnchorToNode`, and `confirmFloorTransition(String toFloorId)` so physical floor confirmation rebases `_sensorAnchor` to the exact landing connector node `(node.x, node.y, node.floorId)` with `baselinePdr = (_lastRawPdrX, _lastRawPdrY)`.
  - Visual floor inspection via the horizontal floor-chip bar (`_selectViewedFloor`) strictly updates display state (`_viewedFloorId` / `SpatialState.selectedFloor`) without advancing route progress or rebasing `_sensorAnchor`.
  - When `lifecycleStatus == NavigationLifecycleStatus.floorTransition` during active live tracking, `NavigationScreen` surfaces `'Confirm Floor'` right below remaining route metrics to explicitly confirm transition arrival and switch floor canvas together.

### Issue 3 — Screen Teardown, Riverpod Dispose Safety & Missing App Background/Resume Handling
- **Root Cause:** `NavigationScreen` lacked `WidgetsBindingObserver` background/resume pause logic and did not reset `NavigationState.isLiveTrackingEnabled` on screen disposal (and mutating Riverpod providers synchronously inside `State.dispose()` triggers `Tried to modify a provider while the widget tree was building`).
- **Fix Implemented:**
  - Mixed `WidgetsBindingObserver` into `_NavigationScreenState`, registering in `initState()` and removing in `dispose()`.
  - On `paused` / `inactive` / `hidden` / `detached`: notifies `NavigationController.onAppPaused()` (ignores queued stale steps and clears transient confirmation counters) and pauses `SensorNotifier` if Navigation owns it (`_navigationStartedSensor && !walkthroughOwnsSensor`).
  - On `resumed`: resumes `SensorNotifier` if paused for background and calls `NavigationController.onAppResumed(latestSensorState: ...)` which rebases `baselinePdrX/Y` while preserving world `(originX, originY)` so OS pedometer FIFO step bursts never cause coordinate teleports or spurious reroutes.
  - On `dispose()`: closes `_sensorSub` and `_walkthroughSub` synchronously and defers Riverpod state cleanup (`setLiveTrackingEnabled(false)` and owned `sensorNotifier.stop()`) via `Future<void>.microtask` guarded by `.mounted`.

### Issue 4 — Intersection Segment Tie-Breaking in `GraphPositionMatcher`
- **Root Cause:** [graph_position_matcher.dart](file:///e:/College/Third%20Year/ERI/Code%20Repository/apps/mobile/lib/features/navigation/services/graph_position_matcher.dart) previously ranked active route edges solely by raw Euclidean projection distance, creating ambiguity at perpendicular corners or adjacent folding corridors.
- **Fix Implemented:**
  - Preserved exact Euclidean geometric `minGeomRouteDist <= onRouteToleranceMeters` for `isOnRoute`.
  - Added bounded composite disambiguation (`score = geomDist + headingPenalty + cursorPenalty`):
    - **Heading consistency:** when `!estimate.isStationary` and `headingDegrees != null`, penalizes perpendicular/opposite-bearing edges (`0..0.90 m` via `_shortestAngleDiff`), cleanly selecting the turned outgoing leg at corners without falsely penalizing static heading noise while stationary.
    - **Route cursor continuity:** derives `cursorEdgeIdx` from `currentStepIndex`, discouraging backward regression (`+0.75 m`) and forward skipping (`+0.35 m` per extra leg past `+2`, capped at `1.5 m`) along adjacent corridor loops unless `estimate.floorId` confirms another floor.

---

## 3. Files Changed

| File | Summary of Changes |
| :--- | :--- |
| [graph_position_matcher.dart](file:///e:/College/Third%20Year/ERI/Code%20Repository/apps/mobile/lib/features/navigation/services/graph_position_matcher.dart) | Added heading consistency (`_shortestAngleDiff`) and forward `cursorEdgeIdx` tie-breaking near intersections while preserving Euclidean `isOnRoute` tolerance and stationary heading immunity. |
| [navigation_controller.dart](file:///e:/College/Third%20Year/ERI/Code%20Repository/apps/mobile/lib/features/navigation/state/navigation_controller.dart) | Added `_lastRawPdrX`/`_lastRawPdrY`, `@visibleForTesting debugSensorAnchor`, `_maybeRebaseAnchorForStep`, `_resolveFloorEntryNode`, `confirmFloorTransition`, `onAppPaused`, and `onAppResumed`. |
| [navigation_screen.dart](file:///e:/College/Third%20Year/ERI/Code%20Repository/apps/mobile/lib/features/mapping/presentation/screens/navigation_screen.dart) | Added `WidgetsBindingObserver` background/resume handling, shared-ownership `SensorNotifier` start/stop/pause/resume logic (`_navigationStartedSensor` + `walkthroughProvider` checks), deferred safe `dispose()` teardown, duplicate subscription prevention, and urgent `'Confirm Floor'` transition prompt. |
| [live_navigation_reliability_test.dart](file:///e:/College/Third%20Year/ERI/Code%20Repository/apps/mobile/test/features/navigation/live_navigation_reliability_test.dart) | Added 5 test groups covering all 8 required deterministic scenarios (sensor start/stop & shared walkthrough safety, screen teardown, manual floor transition anchor rebasing vs visual floor preview, emergency deviation rerouting, post-cooldown repeated rerouting, stationary gating & intersection edge ties, and OS background/resume safety). |

---

## 4. Verification & Actual Test Results

All required checks ran from `apps/mobile` after final Phase 5.2 edits on `main`:

| Check | Command | Outcome | Observed Result |
| :--- | :--- | :--- | :--- |
| Phase 5.2 Reliability Tests | `flutter test test/features/navigation/live_navigation_reliability_test.dart` | **Passed** | **5/5** passed (`00:03 +5: All tests passed!`). |
| Static Analysis | `flutter analyze` | **Passed** | **0 issues** (`No issues found! (ran in 3.6s)`). |
| Navigation Feature Suite | `flutter test test/features/navigation/` | **Passed** | **322/322** passed (`00:19 +322: All tests passed!`). |
| Full Application Test Suite | `flutter test` | **Passed** | **557/557** passed (`00:36 +557: All tests passed!`). |

---

## 5. Remaining Physical-Device Testing Requirements

Software integration, lifecycle management, and geometric matching invariants have been verified deterministically using `FakeSensorDataSource`, `SensorService`, and simulated `PositionEstimate` updates. Real-world physical validation on target Android/iOS hardware remains necessary to verify:
1. Empirical calibration between user starting heading and building North (`SensorService.calibrate()` orientation alignment on campus).
2. Real hardware pedometer FIFO batching behavior across extended walking (> 100 m), staircase vertical motion disturbances, and OS sleep/doze resume timings.
3. Empirical accuracy and tuning of `uncertaintyMeters <= 6.0 m`, `onRouteToleranceMeters = 4.0 m`, and `arrivalRadiusMeters = 2.0 m` inside multi-story reinforced concrete buildings (`MagneticReliability.interfered` zones near elevators).
