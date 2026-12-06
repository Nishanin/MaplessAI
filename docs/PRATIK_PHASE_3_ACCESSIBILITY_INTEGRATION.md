# MapLess AI — Pratik Phase 3: Accessibility-Aware Navigation Integration

**Date:** 2026-12-06  
**Branch:** `main`  
**Owner:** Pratik (Spatial Intelligence & Navigation Subsystem)  
**Prerequisites:**
- [PRATIK_NAVIGATION_INTEGRATION_AUDIT.md](file:///e:/College/Third%20Year/ERI/Code%20Repository/docs/PRATIK_NAVIGATION_INTEGRATION_AUDIT.md)
- [PRATIK_PHASE_2_MULTI_FLOOR_INTEGRATION.md](file:///e:/College/Third%20Year/ERI/Code%20Repository/docs/PRATIK_PHASE_2_MULTI_FLOOR_INTEGRATION.md)
- [PRATIK_PHASE_2_1_ROUTING_VERIFICATION.md](file:///e:/College/Third%20Year/ERI/Code%20Repository/docs/PRATIK_PHASE_2_1_ROUTING_VERIFICATION.md)
- [PRATIK_PHASE_2_2_LIVE_NAVIGATION_INTEGRATION.md](file:///e:/College/Third%20Year/ERI/Code%20Repository/docs/PRATIK_PHASE_2_2_LIVE_NAVIGATION_INTEGRATION.md)

---

## 1. Objective & Scope

Connect existing accessibility-aware, stair-avoiding, blocked-edge-avoiding, and emergency pathfinding capabilities (`NavigationPreferencesModel`, `TraversalPolicy`, and `PathfindingService`) to the live Flutter application without rewriting A*, Dijkstra, `TraversalPolicy`, or `PathfindingService`, and without altering Nishant's sensor/PDR code, Surabhi's semantic AI pipeline, or Piyush's database layer.

---

## 2. Step 1 Audit Findings Summary

| Component | Existing Capabilities & Gap Before Phase 3 |
| :--- | :--- |
| [navigation_request_model.dart](file:///e:/College/Third%20Year/ERI/Code%20Repository/apps/mobile/lib/core/models/navigation_request_model.dart) | Defined `NavigationPreferencesModel` with `accessible` (`false`), `avoidStairs` (`false`), `avoidBlockedEdges` (`true`), and `emergencyMode` (`false`), plus `fromJson`/`toJson`. Lacked `copyWith`, `==`, and `hashCode`. |
| [traversal_policy.dart](file:///e:/College/Third%20Year/ERI/Code%20Repository/apps/mobile/lib/features/navigation/services/traversal_policy.dart) | `TraversalPolicy.fromPreferences` already enforces `skipBlocked`, `accessible` (edge & intermediate node check, preserving destination entry), and `avoidStairs` (connector metadata + node categories, allowing elevators/ramps). |
| [pathfinding_service.dart](file:///e:/College/Third%20Year/ERI/Code%20Repository/apps/mobile/lib/features/navigation/services/pathfinding_service.dart) | `computeRoute` delegates `emergencyMode == true` to `computeEmergencyRoute` and otherwise constructs `TraversalPolicy.fromPreferences`. Returns `RouteStatus.noRoute` rather than relaxing constraints. |
| [settings_screen.dart](file:///e:/College/Third%20Year/ERI/Code%20Repository/apps/mobile/lib/features/mapping/presentation/screens/settings_screen.dart) | Held a local `StatefulWidget` boolean `_preferAccessibleRoutes = false` that reset when leaving Settings and did not expose `avoidStairs`, `avoidBlockedEdges`, or `emergencyMode`. |
| [navigation_controller.dart](file:///e:/College/Third%20Year/ERI/Code%20Repository/apps/mobile/lib/features/navigation/state/navigation_controller.dart) | Built `NavigationRequestModel` with default `NavigationPreferencesModel()`, ignoring persisted user settings and not recalculating when preferences changed. |

---

## 3. Preference State Architecture

Authoritative state uses `NavigationPreferencesModel` directly — no duplicate preference model was introduced:

- **[navigation_request_model.dart](file:///e:/College/Third%20Year/ERI/Code%20Repository/apps/mobile/lib/core/models/navigation_request_model.dart):**
  Added `copyWith`, `hasActiveRoutingConstraints`, `operator ==`, and `hashCode` to `NavigationPreferencesModel` while keeping all JSON serialization fields untouched.
- **[navigation_preferences_state.dart](file:///e:/College/Third%20Year/ERI/Code%20Repository/apps/mobile/lib/core/state/navigation_preferences_state.dart):**
  - `NavigationPreferencesStorage`: Abstract persistence interface (`loadSync`, `load`, `save`, `clear`).
  - `JsonFileNavigationPreferencesStorage`: Persists `NavigationPreferencesModel.toJson()` to JSON on disk across app restarts (with synchronous initial hydration `loadSync()` + async hydration fallback).
  - `InMemoryNavigationPreferencesStorage`: Used in `FLUTTER_TEST` by default to prevent cross-test state leakage and on web fallback; can be overridden via `navigationPreferencesStorageProvider`.
  - `NavigationPreferencesController` (`StateNotifier<NavigationPreferencesModel>`) and `navigationPreferencesProvider`: Single source of truth for `accessible`, `avoidStairs`, `avoidBlockedEdges`, and `emergencyMode`.

---

## 4. Settings Integration

**[settings_screen.dart](file:///e:/College/Third%20Year/ERI/Code%20Repository/apps/mobile/lib/features/mapping/presentation/screens/settings_screen.dart):**
- Removed local `_preferAccessibleRoutes` widget state.
- Watches `navigationPreferencesProvider` and binds all 4 engine flags to `SwitchListTile` controls:
  1. **Prefer Accessible Routes** -> `setAccessible(val)`
  2. **Avoid Stairs** -> `setAvoidStairs(val)`
  3. **Avoid Blocked Edges** -> `setAvoidBlockedEdges(val)`
  4. **Emergency Exit Mode** -> `setEmergencyMode(val)`
- Preference updates immediately persist via `NavigationPreferencesStorage` and survive `SettingsScreen` pop/rebuild and screen transitions across `HomeShellScreen`, `SettingsScreen`, and `NavigationScreen`.

---

## 5. Routing Data Flow & Active Recalculation

```text
SettingsScreen / NavigationScreen FilterChips
        │
        ▼ (persisted via NavigationPreferencesStorage)
navigationPreferencesProvider (NavigationPreferencesModel)
        │
        ├── read on compute ──▶ NavigationController.calculateRoute / calculateRouteFromBuilding
        │                             │
        │                             ▼
        │                       NavigationRequestModel(preferences: resolvedPreferences)
        │                             │
        │                             ▼
        │                       PathfindingService.computeRoute(graph, request)
        │                         ├─ emergencyMode == true  ─▶ computeEmergencyRoute(...)
        │                         └─ emergencyMode == false ─▶ TraversalPolicy.fromPreferences(...)
        │
        └── ref.listen ────────▶ NavigationController.handlePreferencesChange(prev, next)
                                  ├─ preserves selectedStartNodeId & selectedDestinationNodeId
                                  ├─ recalculates on active buildingGraph (or _lastComputedGraph)
                                  └─ surfaces RouteStatus.noRoute (never silently falls back)
```

### Key Controller & UI Behaviors
- **Building Switch Preservation:** `NavigationController.clearRoute()` (triggered by `SpatialState` building change or graph reload) clears `currentRoute`, `routeBuildingId`, and `_lastComputedGraph` while preserving `activePreferences` from `navigationPreferencesProvider`.
- **UI Indicators & Quick Controls in [navigation_screen.dart](file:///e:/College/Third%20Year/ERI/Code%20Repository/apps/mobile/lib/features/mapping/presentation/screens/navigation_screen.dart):**
  - Displays a horizontal preference `FilterChip` bar (`Accessible`, `Avoid Stairs`, `Avoid Blocked`, `Emergency`) synced with `SettingsScreen`.
  - Displays active route constraint badges (`Accessible Route`, `No Stairs`, `Emergency Exit Route`, `Detours Blocked` / `Blocked Allowed`) inside the active route sheet.
  - Resolves destination floor/marker cleanly to `activeRoute.pathNodeIds.last` when `emergencyMode` routes to the nearest `emergency_exit`.
  - When strict constraints yield `RouteStatus.noRoute`, displays `'No Route Available'` and `'Active constraints: ...'` via `_RouteErrorCard`, never falling back silently to stairs/inaccessible paths or rendering `0.0m`.

---

## 6. Files Changed

| File | Summary of Changes |
| :--- | :--- |
| [navigation_request_model.dart](file:///e:/College/Third%20Year/ERI/Code%20Repository/apps/mobile/lib/core/models/navigation_request_model.dart) | Added `copyWith`, `hasActiveRoutingConstraints`, `operator ==`, and `hashCode` to `NavigationPreferencesModel`. |
| [navigation_preferences_state.dart](file:///e:/College/Third%20Year/ERI/Code%20Repository/apps/mobile/lib/core/state/navigation_preferences_state.dart) | Created Riverpod persisted preference state (`NavigationPreferencesStorage`, `JsonFileNavigationPreferencesStorage`, `InMemoryNavigationPreferencesStorage`, `NavigationPreferencesController`, `navigationPreferencesProvider`, `navigationPreferencesStorageProvider`). |
| [settings_screen.dart](file:///e:/College/Third%20Year/ERI/Code%20Repository/apps/mobile/lib/features/mapping/presentation/screens/settings_screen.dart) | Connected `Prefer Accessible Routes`, `Avoid Stairs`, `Avoid Blocked Edges`, and `Emergency Exit Mode` switches to `navigationPreferencesProvider`. |
| [navigation_controller.dart](file:///e:/College/Third%20Year/ERI/Code%20Repository/apps/mobile/lib/features/navigation/state/navigation_controller.dart) | Added `NavigationState.activePreferences`, passed resolved preferences into `PathfindingService.computeRoute`, wired `handlePreferencesChange` via `ref.listen(navigationPreferencesProvider, ...)` for dynamic recalculation, allowed emergency routes with no fixed destination node, and preserved user preferences across building switches. |
| [navigation_screen.dart](file:///e:/College/Third%20Year/ERI/Code%20Repository/apps/mobile/lib/features/mapping/presentation/screens/navigation_screen.dart) | Added live preference `FilterChip` strip, active route preference badges (`_PreferenceBadge`), emergency exit endpoint highlight, and active-constraint reporting on `_RouteErrorCard`. |
| [accessibility_navigation_integration_test.dart](file:///e:/College/Third%20Year/ERI/Code%20Repository/apps/mobile/test/features/navigation/accessibility_navigation_integration_test.dart) | Added 8 integration tests covering accessible routing, stair avoidance, blocked-edge avoidance, Settings-to-Navigation persistence, disk container-restart persistence, active-navigation dynamic recalculation, strict no-route behavior, building switching with preserved preferences, and `360x800` responsiveness/emergency routing. |

---

## 7. Verification & Actual Test Results

All verification commands were executed from `apps/mobile` after final Phase 3 edits on `main`:

| Check | Command | Outcome | Observed Result |
| :--- | :--- | :--- | :--- |
| Phase 3 Accessibility Tests | `flutter test test/features/navigation/accessibility_navigation_integration_test.dart` | **Passed** | **8/8** passed (`00:03 +8: All tests passed!`). |
| Static Analysis | `flutter analyze` | **Passed** | **0 issues** (`No issues found! (ran in 3.5s)`). |
| Navigation Feature Suite | `flutter test test/features/navigation/` | **Passed** | **306/306** passed (`00:11 +306: All tests passed!`). |
| Full Application Test Suite | `flutter test` | **Passed** | **541/541** passed (`00:28 +541: All tests passed!`). |

---

## 8. Remaining Limitations & Team Dependencies

- **Current Limitations:**
  - App-level disk persistence currently uses JSON storage in `Directory.systemTemp` (without introducing third-party `shared_preferences` or `path_provider` packages into `pubspec.yaml`); clearing OS temp cache clears saved preferences. Swapping to an app-support directory or SQLite/shared storage only requires overriding `navigationPreferencesStorageProvider`.
  - AI route requests in `AiNavigationScreen` / `AiChatScreen` were left untouched per team boundaries.
- **Dependencies on Surabhi (AI Subsystem):**
  - `AiNavigationScreen` still builds single-floor graphs and does not yet pull `navigationPreferencesProvider` into all building-wide AI navigation requests (can read `ref.read(navigationPreferencesProvider)` directly when ready).
- **Dependencies on Nishant (Presentation & Sensor Subsystem):**
  - Live sensor/PDR walkthrough guidance (`WalkthroughController` / AR placeholder / `MapViewScreen`) can consume `navigationProvider.activePreferences` and `floorTransitions` for barrier-free step-by-step elevator prompts across floors.
- **Dependencies on Piyush (Backend / PostgreSQL):**
  - User account preference syncing (`GET`/`PUT` user profile preferences) and backend-persisted edge `accessible`/`blocked` flags await Piyush's PostgreSQL API endpoints; `NavigationPreferencesStorage` and `BuildingGraphAssembler` boundaries are ready for server sync.
