# MapLess AI — Pratik Phase 5.1: Live Navigation Reliability Audit

**Date:** 2026-12-06  
**Branch:** `main`  
**Audit Scope:** Inspection-only audit of Phase 5 live position-aware navigation (`PositionEstimate`, `GraphPositionMatcher`, `NavigationController`, `SensorState`, `SensorService`, `NavigationScreen`, `SpatialState`, `NavigationPreferencesModel`). No production code or navigation/PDR algorithms were modified.

---

## Executive Classification Summary

| Area | Status | Key Conclusion |
| :--- | :--- | :--- |
| 1. Coordinate Systems | **Partially verified** | `+X East / +Y North` meters and clockwise-from-North headings match across PDR, `SpatialGraph`, and `IndoorCanvas`; however, zero rotational yaw offset calibration exists if PDR forward-zero differs from building North. |
| 2. Position Matching | **Partially verified** | Noise gating (`> 6.0 m`), nearest constraint-aware node lookup, orthogonal segment projection, and explicit-floor rejection work cleanly; intersection disambiguation lacks heading/sequential edge bias, and `floorId == null` relies strictly on fallback step floor. |
| 3. Progress Detection & Rerouting | **Verified** | Step (`2`), arrival (`2`), and deviation (`3`) confirmation hysteresis plus `5 s` reroute cooldown suppress single noisy spikes cleanly in deterministic simulation. |
| 4. Floor Transitions | **Partially verified** | Works automatically when explicit `floorId` is supplied; when PDR `floorId` is `null`, relies on manual `'Switch to <Floor>'` / `'Next Step'`, and manual floor advance does not rebase `_sensorAnchor` onto the next floor's connector node. |
| 5. Lifecycle Management | **Partially verified** | Screen disposal, building switch, and navigation cancellation cancel/clear local subscriptions cleanly; `Auto Track` does not auto-start/stop `SensorService`, Riverpod `isLiveTrackingEnabled` can outlive `NavigationScreen` pop, and OS background/resume `WidgetsBindingObserver` handling is **Missing**. |
| 6. Accessibility & Emergency Preservation | **Verified** | Off-route rerouting preserves `accessible`, `avoidStairs`, `avoidBlockedEdges`, and keeps `emergencyMode` routed through `PathfindingService.computeEmergencyRoute` without falling back to fixed-destination routing. |
| 7. Automated Tests & Field Readiness | **Partially verified / Requires physical-device testing** | `flutter analyze` (`0 issues`) and navigation tests (`317/317`) pass with simulated telemetry; 5 concrete automated test gaps identified, plus mandatory physical hardware validation. |

---

## 1. Coordinate Systems Audit

| Check | Classification | Observed Evidence |
| :--- | :--- | :--- |
| PDR coordinate system | **Verified** | [sensor_math.dart](file:///e:/College/Third%20Year/ERI/Code%20Repository/apps/mobile/lib/features/mapping/services/sensor_math.dart) uses `+X = East`, `+Y = North` in meters (`dx = d * sin(heading)`, `dy = d * cos(heading)`), originating at `(0.0, 0.0)` on reset. |
| Building / map coordinate system | **Verified** | [vit_two_floors.json](file:///e:/College/Third%20Year/ERI/Code%20Repository/apps/mobile/assets/test_data/vit_two_floors.json) & [indoor_canvas.dart](file:///e:/College/Third%20Year/ERI/Code%20Repository/apps/mobile/lib/features/mapping/presentation/widgets/indoor_canvas.dart) use the exact same axis convention (`bearing 90°` along `+X`, `0°` along `+Y`; `_computeCanvasTransform` inverts screen Y so `+Y` points Up/North). |
| Heading orientation | **Verified** | `SensorState.calibratedHeading` is degrees `[0, 360)` clockwise from North; `IndoorCanvas._drawHeadingArrow` computes `(headingDegrees - 90) * pi / 180` so `0°` points straight Up (`-screenY` = North) and `90°` points Right (`+screenX` = East). |
| Units & scaling | **Partially verified** | `PositionEstimate` and `GraphPositionMatcher` operate strictly in 1:1 meters matching `NodeModel.x/y`. However, `vit_two_floors.json` declares some edge lengths slightly different from coordinate Euclidean spans (e.g. `15.0 m` declared vs `~14.14 m` Euclidean between `(20,15)` and `(10,25)`), and `IndoorCanvas` stretches X/Y bounds anisotropically to fill viewport pixels (visual-only, does not affect matcher). |
| Anchor translation & heading frame alignment | **Missing (Rotation) / Requires physical-device testing** | [position_estimate.dart](file:///e:/College/Third%20Year/ERI/Code%20Repository/apps/mobile/lib/features/navigation/models/position_estimate.dart) performs pure planar translation `(originX + (sx - bx), originY + (sy - by))`. If a user starts `SensorService.calibrate()` while facing East/South, `SensorState.calibrate()` zeroes `calibratedHeading` to the phone's current direction (`0° = user-forward`) rather than building North (`0°`), which would rotate subsequent PDR `(dx, dy)` vectors relative to map axes unless calibrated facing building North or rotated by a map-start heading offset. |

---

## 2. Position Matching Audit ([graph_position_matcher.dart](file:///e:/College/Third%20Year/ERI/Code%20Repository/apps/mobile/lib/features/navigation/services/graph_position_matcher.dart))

| Check | Classification | Observed Evidence |
| :--- | :--- | :--- |
| Uncertainty & reliability thresholds | **Partially verified** | Rejects `NaN`/infinite coordinates, `PositionSourceStatus.unavailable`, and `uncertaintyMeters > 6.0`. Conservative penalties derived from `SensorState` (`1.5m` baseline + `1.5m` uncalibrated + `2.0m` magnetic interfered / `3.5m` unreliable + `2.5m` degraded) enforce noise gating mathematically, though exact meter weights require physical calibration on hardware. |
| Nearest-node matching | **Verified** | Resolves both raw `nearestNode` and constraint-filtered `nearestRerouteNode` (`!preferences.accessible || node.accessible` and `!preferences.avoidStairs || !_isStairCategory`) across nodes on `resolvedFloorId`. |
| Nearest-edge projection | **Verified** | `_projectOntoSegment` computes exact clamped orthogonal projection (`t in [0, 1]`) onto intra-floor route segments and handles vertical connector endpoints touching `resolvedFloorId`. |
| Floor resolution & wrong-floor rejection | **Verified (explicit floor) / Partially verified (`floorId == null`)** | Explicit `estimate.floorId` not in `activeRoute` yields `distanceToActiveRoute = infinity` (`isOnRoute = false`). When `estimate.floorId == null`, matcher falls back to the current step's floor in `activeRoute`, so wrong-floor mistakes cannot be detected from pure 2D PDR alone. |
| Behavior near intersections | **Partially verified** | `waypointPassRadiusMeters = 1.75 m` smoothly advances from ending leg to next instruction near turns. However, segment scanning evaluates **all** intra-floor route edges uniformly by Euclidean distance without forward-cursor preference or heading alignment (`headingDegrees`), creating minor ambiguity if a route folds back within `<= 4.0 m` of an earlier segment. |

---

## 3. Progress Detection & Hysteresis Audit ([navigation_controller.dart](file:///e:/College/Third%20Year/ERI/Code%20Repository/apps/mobile/lib/features/navigation/state/navigation_controller.dart))

| Check | Classification | Observed Evidence |
| :--- | :--- | :--- |
| Step confirmation hysteresis | **Verified** | `requiredStepConfirmations = 2` requires two consecutive reliable updates matching `suggested > currentStepIndex`. Single teleport or oscillating spikes reset `_pendingStepCount`. Non-regression prevents accidental backward step flips. |
| Arrival confirmation | **Verified** | `requiredArrivalConfirmations = 2` within `arrivalRadiusMeters = 2.0 m` on destination floor required before setting `NavigationLifecycleStatus.destinationReached` and zeroing remaining metrics. |
| Deviation & false-positive suppression | **Verified** | `requiredDeviationConfirmations = 3` consecutive reliable off-route readings (`> 4.0 m`) required before recalculating; any unreliable sample or return inside `4.0 m` resets `_offRouteConfirmCount = 0`. |
| Rerouting cooldown | **Verified** | `rerouteCooldown = Duration(seconds: 5)` guards `_lastRerouteAt` using `estimate.timestamp` to suppress back-to-back thrashing reroutes near `4.0 m` corridor boundaries. |

---

## 4. Floor Transitions Audit

| Question | Classification | Findings |
| :--- | :--- | :--- |
| What happens when PDR `floorId` is `null`? | **Verified** | `PositionEstimate.fromSensorState` sets `floorId: null`. `GraphPositionMatcher` resolves `fallbackFloorId = _resolveCurrentStepFloorId(...)`. As long as the user stays on the current step's floor, matching and automatic progression work; when reaching the connector (`lift-f1` / `stairs-f1`), `NavigationState` enters `NavigationLifecycleStatus.floorTransition` cleanly. |
| How does the application confirm a floor change? | **Partially verified** | Two mechanisms exist: (1) explicit `estimate.floorId == transition.toFloorId` for 2 consecutive reliable updates auto-advances past the transition step and rebases `_sensorAnchor`; (2) manual user tap (`Switch to <Floor>` or `Next Step`). **Important Gap:** Manually stepping past a floor transition while live PDR is active advances `currentStepIndex` / `fallbackFloorId` onto Floor 2 **without rebasing `_sensorAnchor`** to the Floor 2 connector coordinates (`originX, originY` still point to Floor 1's anchor!). |
| Can a user be assigned to the wrong floor? | **Verified Risk** | Yes. Because `SensorState` has no barometer or vertical displacement sensor, walking through a staircase/elevator before advancing `currentStepIndex` (or tapping `'Next Step'` prematurely before entering the elevator) causes 2D coordinates to be matched against the assumed step's floor until a floor-aware position source or manual correction occurs. Viewing another floor via the floor chip (`_viewedFloorId`) safely leaves `currentStepIndex` unaffected. |

---

## 5. Lifecycle Management Audit

| Check | Classification | Findings |
| :--- | :--- | :--- |
| Sensor subscription cancellation | **Verified** | `NavigationScreen.dispose()` closes `_sensorSub?.close()`, and toggling `'Live On'` off or calling `cancelNavigation()` resets `isLiveTrackingEnabled: false`, triggering subscription teardown. |
| Screen disposal & idle sensor startup | **Partially verified** | Popping `NavigationScreen` closes `_sensorSub` cleanly, **but does not call `navNotifier.setLiveTrackingEnabled(false)`** if live tracking was left on (leaving `NavigationState.isLiveTrackingEnabled == true` across rebuilds). Furthermore, `_toggleLiveTracking(true)` subscribes to `sensorStateProvider` without calling `SensorNotifier.start()`, assuming the sensor engine is already started elsewhere. |
| Background / resume behavior | **Missing** | No `WidgetsBindingObserver` / `AppLifecycleState` handling exists in `NavigationScreen` or app shell. Backgrounding the OS app will not pause `SensorNotifier` or reset batch-step jump deltas (`SensorService._handleHardwareStepCount` FIFO catch-up batches) upon returning to foreground. |
| Building changes | **Verified** | `NavigationController.handleSpatialStateChange` invokes `clearRoute()`, clearing `currentRoute`, `_sensorAnchor`, `_lastRerouteAt`, tracking counters, and `isLiveTrackingEnabled`, while preserving user `NavigationPreferencesModel`. |
| Navigation cancellation | **Verified** | `NavigationController.cancelNavigation()` clears `currentRoute`, tracking notices, anchor, and resets `lifecycleStatus` to `NavigationLifecycleStatus.cancelled` while preserving selected start/destination endpoints and preferences. |

---

## 6. Accessibility & Emergency Mode Audit

| Check | Classification | Findings |
| :--- | :--- | :--- |
| Preference preservation on reroute | **Verified** | `GraphPositionMatcher` chooses `nearestRerouteNode` honoring `accessible` and `avoidStairs`; `NavigationController.ingestPositionEstimate` passes `_preferencesReader?.call() ?? state.activePreferences` into `calculateRoute` -> `PathfindingService.computeAlternativeRoutes` -> `TraversalPolicy.fromPreferences`. |
| Emergency routing safety on reroute | **Verified** | When `emergencyMode == true`, `calculateRoute` branches into `PathfindingService.computeRoute` (`computeEmergencyRoute`), recalculating to the nearest reachable designated `emergency_exit` from `rerouteNode` rather than reverting to ordinary room routing. |

---

## 7. Testing Status, Identified Missing Tests & Device Requirements

### Observed Check Results (Run on Unmodified Code)
- `flutter analyze` → **0 issues** (`No issues found! (ran in 3.1s)`)
- `flutter test test/features/navigation/` → **317/317 passed** (`00:14 +317: All tests passed!`)

### Missing Automated Tests Identified
1. **Emergency Rerouting Under Deviation:** Deterministic test verifying `emergencyMode == true` + 3 off-route updates recalculates to nearest reachable `emergency_exit` rather than fixed `selectedDestinationNodeId`.
2. **`Auto Track` Toggle & Screen Disposal:** Widget test tapping `'Auto Track'` / `'Live On'` with a mocked `ISensorService` / `SensorNotifier` and popping `NavigationScreen` to verify `_sensorSub` closes without post-dispose Riverpod errors.
3. **Manual Floor Transition + Active PDR Anchor Drift:** Test demonstrating what happens when `SensorState` (`floorId == null`) is active while manually tapping `'Next Step'` across floors whose connector coordinates differ.
4. **Cooldown Expiry Multi-Reroute & Stationary Filter:** Verifying second reroute succeeds after `timestamp - _lastRerouteAt >= 5s`, and stationary updates (`isStationary: true`) do not advance steps spuriously.
5. **Self-Crossing Route Intersection Ties:** Verifying matcher behavior when a path loops within `<= 4.0 m` of an earlier segment.

### Items Requiring Physical-Device Testing (**Requires physical-device testing**)
- Initial heading alignment between user calibration direction and map North (`SensorService.calibrate()` vs building cardinal orientation).
- Empirical tuning of `maxAcceptedUncertaintyMeters (6.0 m)`, `onRouteToleranceMeters (4.0 m)`, `requiredStepConfirmations`, and `arrivalRadiusMeters (2.0 m)` under real Android/iOS pedometer batching, iron rebar magnetic interference (`MagneticReliability.interfered`), and slow/fast walking speeds.
- Real OS background/lock-screen suspend and hardware FIFO step-batch recovery behavior.
