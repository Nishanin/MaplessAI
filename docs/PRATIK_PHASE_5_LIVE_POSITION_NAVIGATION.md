# MapLess AI — Pratik Phase 5: Live Position-Aware Navigation

**Date:** 2026-12-06  
**Branch:** `main`  
**Owner:** Pratik (Spatial Intelligence & Navigation Subsystem)  
**PDR Boundary Owner:** Nishant (Sensors, PDR, Position Estimation — unmodified)

---

## 1. Step 1 Audit — Existing Position Estimation (Nishant's PDR Engine)

Inspected Nishant's actual implementation in:
- [sensor_models.dart](file:///e:/College/Third%20Year/ERI/Code%20Repository/apps/mobile/lib/features/mapping/services/sensor_models.dart)
- [sensor_service.dart](file:///e:/College/Third%20Year/ERI/Code%20Repository/apps/mobile/lib/features/mapping/services/sensor_service.dart)
- [sensor_math.dart](file:///e:/College/Third%20Year/ERI/Code%20Repository/apps/mobile/lib/features/mapping/services/sensor_math.dart)
- [sensor_config.dart](file:///e:/College/Third%20Year/ERI/Code%20Repository/apps/mobile/lib/features/mapping/services/sensor_config.dart)
- [sensor_provider.dart](file:///e:/College/Third%20Year/ERI/Code%20Repository/apps/mobile/lib/features/mapping/services/sensor_provider.dart)
- [walkthrough_state.dart](file:///e:/College/Third%20Year/ERI/Code%20Repository/apps/mobile/lib/features/mapping/state/walkthrough_state.dart) & [walkthrough_controller.dart](file:///e:/College/Third%20Year/ERI/Code%20Repository/apps/mobile/lib/features/mapping/state/walkthrough_controller.dart)

### Observed Facts
1. **Output Model:** `SensorState` streamed over `ISensorService.stateStream` (`sensorStateProvider`).
2. **Coordinate System:** Local planar meters relative to `(0.0, 0.0)` at reset/start (`x`, `y`), where `+X = East`, `+Y = North`. Headings (`heading`, `calibratedHeading`) are degrees `[0, 360)` clockwise from North (`0° = North`, `90° = East`), matching `NodeModel` and `TurnInstructionGenerator` bearings.
3. **Floor Identification:** `SensorState` has **no** barometric pressure, floor index, or `floorId` field. PDR operates in 2D relative coordinates per floor/session.
4. **Update Frequency:** Emitted synchronously on fused gyro/magnetometer heading updates and upon step detections (hardware pedometer or accelerometer peak fallback with `minStepIntervalMs = 250`, ~1.5–2.5 steps/s walking cadence).
5. **Quality / Uncertainty Indicators:** `SensorState` exposes `status` (`SensorEngineStatus`: `idle`, `calibrating`, `running`, `paused`, `degraded`, `error`), `calibrationState` (`uncalibrated`, `calibrating`, `calibrated`), `magneticReliability` (`reliable`, `interfered`, `unreliable`, `unavailable`), `isRunning`, `isPaused`, `isStationary`, and `lastReadingTimestamp`.

---

## 2. Step 2 — Agreed Position Update Contract

Without modifying any file in Nishant's PDR engine, [position_estimate.dart](file:///e:/College/Third%20Year/ERI/Code%20Repository/apps/mobile/lib/features/navigation/models/position_estimate.dart) defines `PositionEstimate`, `PositionSourceStatus`, and `SensorPositionAnchor`, mapped strictly from the observed fields of `SensorState`:

| Navigation Contract Field | Type | Mapping from `SensorState` / Floor Context | Notes |
| :--- | :--- | :--- | :--- |
| `x` | `double` | `anchor.originX + (sensorState.x - anchor.baselinePdrX)` | Building-plane meters (+X East) anchored to route start node |
| `y` | `double` | `anchor.originY + (sensorState.y - anchor.baselinePdrY)` | Building-plane meters (+Y North) anchored to route start node |
| `floorId` | `String?` | `null` from pure PDR (resolved to anchored/active floor) | Floor-aware estimators/tests may provide explicit `floorId` |
| `headingDegrees` | `double?` | `sensorState.calibratedHeading` | Degrees clockwise from North `[0, 360)` |
| `stepCount` | `int?` | `sensorState.stepCount` | Monotonic relative step count |
| `uncertaintyMeters` | `double` | Derived conservatively from `status`, `calibrationState`, `magneticReliability` | No invented raw fields; > `6.0 m` gated as unreliable |
| `isStationary` | `bool` | `sensorState.isStationary` | Preserves stationary state |
| `sourceStatus` | `PositionSourceStatus` | `ready`, `degraded`, or `unavailable` | Mapped strictly from `SensorEngineStatus`, `isRunning`, `isPaused`, `isAvailable` |
| `timestamp` | `DateTime` | `sensorState.lastReadingTimestamp ?? DateTime.now()` | Used for reroute cooldown checks |

---

## 3. Integration Architecture (Position Matching, Auto-Guidance, Deviation & Rerouting)

```text
Nishant's SensorState (sensorStateProvider) / Floor-Aware PositionEstimate
        │
        ▼ (PositionEstimate.fromSensorState + SensorPositionAnchor)
NavigationController.ingestSensorState / ingestPositionEstimate
        │
        ▼
GraphPositionMatcher.match(graph, estimate, activeRoute, preferences)
  ├─ Reliability gate (sourceStatus, finite coords, uncertaintyMeters <= 6.0m)
  ├─ Floor resolution (estimate.floorId if valid in graph, else fallback floor)
  ├─ Nearest node & constraint-compatible nearestRerouteNode (respects accessible / avoidStairs)
  ├─ Point-to-segment projection onto activeRoute intra-floor edges
  └─ Continuous distanceToNextInstruction, remainingRouteDistance, suggestedStepIndex
        │
        ├── [!isReliable] ──────────────────▶ Ignore for step/reroute (surface rejectionNotice)
        │
        ├── [isOnRoute & isNearDestination] ─▶ 2-update confirmation gate ─▶ destinationReached
        │
        ├── [isOnRoute] ─────────────────────▶ 2-update confirmation gate ─▶ advance stepIndex
        │                                     ├─ floorTransition step -> prompt / auto-switch floor
        │                                     └─ continuous remaining distance & ETA updated
        │
        └── [!isOnRoute (> 4.0m / wrong floor)] ─▶ 3-update confirmation gate + 5s cooldown
                                                      │
                                                      ▼ (preserve destination & activePreferences)
                                                  calculateRoute(buildingGraph, rerouteNode -> dest)
```

### Noise Immunity & Hysteresis Protections
- **Uncertainty Gating:** Any update with `uncertaintyMeters > 6.0 m`, non-finite coordinates, or `PositionSourceStatus.unavailable` is ignored for step progression and rerouting (`consecutiveOffRouteCount` and pending step counters reset).
- **Forward Step Confirmation (`requiredStepConfirmations = 2`):** Requires 2 consecutive consistent reliable updates supporting `suggestedStepIndex > currentStepIndex`, preventing single-reading teleport jumps.
- **Arrival Confirmation (`requiredArrivalConfirmations = 2`):** Requires 2 consecutive reliable readings within `arrivalRadiusMeters = 2.0 m` of destination on the destination floor before transitioning to `NavigationLifecycleStatus.destinationReached`.
- **Deviation Confirmation & Cooldown (`requiredDeviationConfirmations = 3`, `rerouteCooldown = 5s`):** Momentary noisy off-route readings (`< 3` consecutive) never trigger reroutes; returning to route resets `consecutiveOffRouteCount`. Sustained off-route estimates trigger recalculation from `nearestRerouteNode` (respecting active `NavigationPreferencesModel`) over `buildingGraph`, while the 5-second cooldown prevents repeated oscillation rerouting.

---

## 4. Files Changed

| File | Summary of Changes |
| :--- | :--- |
| [position_estimate.dart](file:///e:/College/Third%20Year/ERI/Code%20Repository/apps/mobile/lib/features/navigation/models/position_estimate.dart) | Created `PositionSourceStatus`, `SensorPositionAnchor`, and `PositionEstimate` with `PositionEstimate.fromSensorState(...)` adapting Nishant's `SensorState` without touching `SensorService`. |
| [graph_position_matcher.dart](file:///e:/College/Third%20Year/ERI/Code%20Repository/apps/mobile/lib/features/navigation/services/graph_position_matcher.dart) | Created `GraphPositionMatcher` and `PositionMatchResult` for reliability gating, floor resolution, nearest node/edge lookup, constraint-filtered reroute candidate selection, segment projection, and continuous remaining/next-turn distances. |
| [navigation_controller.dart](file:///e:/College/Third%20Year/ERI/Code%20Repository/apps/mobile/lib/features/navigation/state/navigation_controller.dart) | Added live tracking state (`latestPosition`, `latestPositionMatch`, `liveDistanceToNextInstruction`, `liveRemainingDistance`, `isLiveTrackingEnabled`, `consecutiveOffRouteCount`, `rerouteCount`, `trackingNotice`), `setLiveTrackingEnabled`, `ingestSensorState`, and `ingestPositionEstimate` with confirmation hysteresis and cooldown-guarded rerouting. |
| [navigation_screen.dart](file:///e:/College/Third%20Year/ERI/Code%20Repository/apps/mobile/lib/features/mapping/presentation/screens/navigation_screen.dart) | Added opt-in `'Auto Track'` / `'Live On'` toggle connecting `sensorStateProvider` via `ref.listenManual` only when active, live `trackingNotice` and `'Reroutes: N'` indicators, heading arrow forwarding (`visitorHeading`) to unmodified `IndoorCanvas`, and automatic viewed-floor sync on verified cross-floor match updates. |
| [live_position_navigation_test.dart](file:///e:/College/Third%20Year/ERI/Code%20Repository/apps/mobile/test/features/navigation/live_position_navigation_test.dart) | Added 5 deterministic simulated position-tracking unit & widget tests covering contract adaptation, graph matching, noise/spike rejection, auto-progression, floor transitions, arrival, accessible deviation rerouting + cooldown, and `360x800` responsive UI updates. |

---

## 5. Verification & Actual Test Results

All checks ran from `apps/mobile` after final Phase 5 edits on `main`:

| Check | Command | Outcome | Observed Result |
| :--- | :--- | :--- | :--- |
| Phase 5 Live Position Tests | `flutter test test/features/navigation/live_position_navigation_test.dart` | **Passed** | **5/5** passed (`00:01 +5: All tests passed!`). |
| Static Analysis | `flutter analyze` | **Passed** | **0 issues** (`No issues found! (ran in 5.0s)`). |
| Navigation Feature Suite | `flutter test test/features/navigation/` | **Passed** | **317/317** passed (`00:17 +317: All tests passed!`). |
| Full Application Test Suite | `flutter test` | **Passed** | **552/552** passed (`00:36 +552: All tests passed!`). |

All Phase 5 navigation tracking tests use **simulated** `SensorState` and `PositionEstimate` inputs for deterministic verification. No real-world hardware localization accuracy claims are made from simulated tests.

---

## 6. Known Positioning Limitations & Dependencies on Nishant

- **No Automatic Vertical Floor Sensor in Current PDR:** Because Nishant's `SensorState` emits 2D `(x, y)` displacement without barometer/pressure or multi-floor transition detection, automatic floor-change progression on physical devices currently falls back to manual `'Switch to <Floor>'` confirmation unless Nishant exposes an explicit floor change or altitude signal.
- **Relative Coordinate Origin & Heading Drift:** `SensorState` tracks relative `(0, 0)` from reset with assumed fixed `stepLength` (`0.75 m`) and gyroscope/magnetometer complementary filtering. Long-walk drift or magnetic distortions (`MagneticReliability.interfered`) accumulate planar offset unless re-anchored via checkpoints or fusion with external anchors (QR / BLE / Wi-Fi / barometer) owned by Nishant's positioning layer.
- **Agreed Integration Surface for Nishant:** Any future barometer/floor classifier or fused localization engine only needs to emit fields matching `PositionEstimate` (in particular populating `floorId` and empirical `uncertaintyMeters`) without modifying `GraphPositionMatcher`, `NavigationController`, or `PathfindingService`.
