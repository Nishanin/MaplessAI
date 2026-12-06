# MapLess AI — Pratik Phase 2.1: End-to-End Multi-Floor Routing Verification

**Branch:** `main`  
**Owner:** Pratik (Spatial Intelligence & Navigation)  
**Date:** 2026-12-06  
**Scope:** Audit-only trace of actual callers, state providers, and UI routing entry points (`SpatialState.buildingGraph`, `MappingState.buildingGraph`, `NavigationController`, `PathfindingService.computeRoute()`, `NavigationResponseModel`, `NavigationScreen`, `AiChatScreen`). Zero code modified.

---

## Classification Key

- **Verified end-to-end:** Complete path from UI/caller → controller → `buildingGraph` → `PathfindingService.computeRoute()` → `NavigationResponseModel` → UI presentation is wired and verified.
- **Implemented but not connected:** Capability exists and passes unit/state tests in `BuildingGraphAssembler`, `SpatialState`, `MappingState`, or `PathfindingService`, but actual UI/caller entry points bypass it or leave it unwired.
- **Missing:** Required UI behavior, controller wiring, or presentation feature does not exist yet.
- **Blocked by another team member:** Depends on backend/AI/DB work owned by Piyush, Surabhi, or Nishant.

---

## Executive Verdict

**Does the application's live navigation flow route using the building-wide graph (`SpatialState.buildingGraph` / `MappingState.buildingGraph`)?**  
**NO — not yet.**

Tracing actual callers across `apps/mobile/lib/` shows that **`SpatialState.buildingGraph` (`buildSpatialGraph()`) and `MappingState.buildingGraph` (`buildSpatialGraph()`) have zero callers outside `spatial_state.dart` and `mapping_controller.dart`.**

Specifically:
1. **`NavigationScreen` (`navigation_screen.dart:36-46, 128-132`)** ignores both `SpatialState.buildingGraph` and `MappingState.buildingGraph`. It constructs a fresh `SpatialGraph()` manually from `mappingState.nodes` and `mappingState.edges` only:
   - If `HomeScreen` preloaded `MappingController.loadMockDataset()` (`vit_two_floors.json`), `mappingState.nodes`/`edges` incidentally hold both floors, so `_buildSpatialGraph()` happens to construct a 2-floor graph without calling `buildingGraph`—**but** `IndoorCanvas` renders all floors overlapped on one 2D canvas, `floorTransitions` are never shown, and `noRoute` errors are hidden.
   - If `NavigationScreen` is opened without `HomeScreen`, or if the user switched buildings via `BuildingsScreen` (`spatialStateProvider` only), `NavigationScreen` reads stale or empty `mappingState.nodes`/`edges` (or crashes `DropdownButton` if `_startNodeId`/`_destNodeId` from `spatialState` is absent from `mappingState.nodes`).
2. **`AiChatScreen` (`ai_chat_screen.dart:65-71, 99-100`)** explicitly reads `spatialState.availableNodes` and `spatialState.availableEdges` when non-empty. Because `SpatialController` filters `availableNodes`/`availableEdges` to the **active `selectedFloor` only**, AI-triggered navigation **always routes on the single active floor graph** and rejects off-floor destinations (`"not on active floor"`).
3. **`NavigationController` (`navigation_controller.dart:54-73`)** accepts whatever `SpatialGraph` its caller passes, wraps `(buildingId, startNodeId, destinationNodeId)` with default `const NavigationPreferencesModel()`, calls `_service.computeRoute(graph, request)`, and stores `NavigationResponseModel` in `NavigationState.currentRoute`.

---

## Component & Caller Trace

| Component | Actual Callers & Data Flow Observed | Status |
|---|---|---|
| `SpatialState.buildingGraph` / `buildSpatialGraph()` (`spatial_state.dart:26, 101-109`) | Populated by `SpatialController.initialize()`, `loadFromDataset()`, `selectBuilding()`, and `setActiveGraph()`. **Called by zero UI screens or controllers in `apps/mobile/lib`.** | **Implemented but not connected** |
| `MappingState.buildingGraph` / `buildSpatialGraph()` (`mapping_controller.dart:21, 70-75`) | Populated by `MappingController.loadMockDataset()`, `loadBuildingDataset()`, `loadDataset()`, and `updateMapState()`. **Called by zero UI screens or controllers in `apps/mobile/lib`.** | **Implemented but not connected** |
| `NavigationController.calculateRoute()` (`navigation_controller.dart:54-73`) | Called only by `NavigationScreen` (`navigation_screen.dart:129`) and `AiChatScreen` (`ai_chat_screen.dart:100`). Calls `PathfindingService.computeRoute()` with default `NavigationPreferencesModel()` and default `NavigationAlgorithm.dijkstra`. | **Implemented but not connected** (for multi-floor `buildingGraph` & preferences) |
| `PathfindingService.computeRoute()` (`pathfinding_service.dart:117-272`) | Executed by `NavigationController.calculateRoute()`. Correctly computes multi-floor routes, `FloorTransitionModel`, `TurnInstructionModel`, `RouteStatus`, and enforces `TraversalPolicy` whenever given a building-wide `SpatialGraph` and preferences. | **Verified end-to-end** (engine) |
| `NavigationResponseModel` (`navigation_response_model.dart:98-199`) | Stored in `NavigationState.currentRoute`. `NavigationScreen` reads only `totalDistance`, `estimatedTimeSeconds`, `pathNodeIds`, and `turnInstructions`; it ignores `success`, `routeStatus`, `message`, `floorTransitions`, `edgeIds`, and `algorithm`. | **Implemented but not connected** (UI ignores `floorTransitions`, `routeStatus`, `success`) |
| `NavigationScreen` (`navigation_screen.dart:13-204`) | Builds an ad-hoc `SpatialGraph` from `mappingState.nodes`/`edges` (not `buildingGraph`), has no floor switcher, no floor filtering on `IndoorCanvas`, no `floorTransitions` UI, no `noRoute` error display, and no accessibility/preference controls. | **Implemented but not connected** / **Missing** (multi-floor & error UI) |

---

## Scenario-by-Scenario Verification

### 1. Same-Floor Route
- **Trace (`NavigationScreen`):**
  1. When `HomeScreen` has preloaded `MappingController.loadMockDataset()`, `mappingState.nodes`/`edges` contain nodes from `vit_two_floors.json`. Selecting start & destination on Floor 1, tapping `Find Route` calls `_buildSpatialGraph()` → `navNotifier.calculateRoute(graph, buildingId)` → `PathfindingService.computeRoute()` → `NavigationResponseModel` → `IndoorCanvas` highlights `pathNodeIds` and shows distance, ETA, and turn list.
  2. **Gap if `HomeScreen` did not run:** `mappingState.nodes` is empty, dropdowns fall back to `spatialState.availableNodes`, and `_buildSpatialGraph()` builds an **empty** `SpatialGraph` (`0` nodes), causing `RouteStatus.startNodeNotFound` (rendered silently as `0.0m • 0.0s`).
- **Trace (`AiChatScreen`):**
  - Uses `spatialState.availableNodes`/`availableEdges` (active floor), calls `navNotifier.calculateRoute(graph, buildingId)`, and pushes `NavigationScreen`. Works for same-floor nodes only if `startNodeId != null`.
- **Classification:** **Implemented but not connected** (works conditionally via `mappingState.nodes` when `HomeScreen` ran or via `spatialState.availableNodes` in `AiChatScreen`, but bypasses `SpatialState.buildingGraph` / `MappingState.buildingGraph` and fails if `mappingState` is empty or out of sync with `spatialState`).

### 2. Cross-Floor Route Through Stairs
- **Trace (State & Engine):**
  - `SpatialState.buildingGraph` and `MappingState.buildingGraph` include cross-floor stair edges (`stairs-f1 <-> stairs-f2` in `vit_two_floors.json`; `node-stairs-01 <-> node-f2-stairs-01 <-> node-f3-stairs-01` in `bld-vit-cc-01`). `PathfindingService.computeRoute()` computes stair paths and emits `FloorTransitionModel(viaType: 'stairs')` (`building_graph_assembler_test.dart` Test 3).
- **Trace (Live App):**
  - `NavigationScreen` does not read `buildingGraph`; it constructs from `mappingState.nodes`/`edges`. On `vit_two_floors.json`, elevator cost (`4.0 m`) is lower than stairs (`10.0 m`), and `NavigationScreen` has no stair-preference or edge-blocking controls to force stairs.
  - Even if a route uses stairs, `NavigationScreen` never displays `currentRoute.floorTransitions`, has no floor switcher, and `IndoorCanvas` draws Floor 1 and Floor 2 nodes overlapped (`stairs-f1` and `stairs-f2` share `(20, 0)`).
  - `AiChatScreen` rejects any Floor 2+ target (`"not on active floor"`).
- **Classification:** **Implemented but not connected** (`buildingGraph` & engine compute stair transitions; UI bypasses `buildingGraph`, overlaps floors, and drops `floorTransitions`).

### 3. Cross-Floor Route Through Elevator
- **Trace (State & Engine):**
  - Verified in `building_graph_assembler_test.dart` (Tests 2, 4, 10, 11) across `vit_two_floors.json` (`entrance -> corridor-f1 -> lift-f1 -> lift-f2 -> corridor-f2 -> lab-201`, `69.0 m`) and 3-floor `bld-vit-cc-01`.
- **Trace (Live App):**
  - If `HomeScreen` preloaded `vit_two_floors.json`, `NavigationScreen._buildSpatialGraph()` builds the 2-floor graph from `mappingState.nodes`/`edges` (not `buildingGraph`) and `NavigationController.calculateRoute()` returns `NavigationResponseModel` with `floorTransitions: [FloorTransitionModel(fromFloorId: 'floor-1', toFloorId: 'floor-2', viaType: 'elevator', nodeId: 'lift-f2')]`.
  - **UI Disconnects:** `NavigationScreen` ignores `floorTransitions`, renders both floors overlapped in one 2D `IndoorCanvas`, breaks if `BuildingsScreen` switched to `bld-vit-cc-01` (because `mappingState` still holds `vit-ce` while `spatialState` holds `bld-vit-cc-01`), and `AiChatScreen` blocks cross-floor targets outright.
- **Classification:** **Implemented but not connected** (`buildingGraph` & engine compute elevator transitions; UI is not connected to `buildingGraph`, does not render `floorTransitions`, and cannot separate floors).

### 4. Accessibility-Constrained Cross-Floor Route
- **Trace (State & Engine):**
  - Verified in `building_graph_assembler_test.dart` (Tests 10 & 11) and `accessibility_routing_test.dart`: `PathfindingService.computeRoute()` with `NavigationPreferencesModel(accessible: true, avoidStairs: true)` routes exclusively via elevator and rejects stairs/inaccessible corridors.
- **Trace (Live App):**
  - `SettingsScreen._preferAccessibleRoutes` (`settings_screen.dart:24, 82-91`) is unpersisted local `StatefulWidget` state.
  - `NavigationController.calculateRoute()` (`navigation_controller.dart:63-67`) constructs `NavigationRequestModel` with default `NavigationPreferencesModel()` (`accessible: false, avoidStairs: false`).
  - Neither `NavigationScreen` nor `AiChatScreen` exposes or passes accessibility preferences to `NavigationController`.
- **Classification:** **Implemented but not connected** (engine enforces preferences over `buildingGraph`; preference UI and `NavigationController` wiring are disconnected).

### 5. Floor Switching While Preserving Route Information
- **Trace (State):**
  - Calling `SpatialController.selectFloor(floor)` (`spatial_state.dart:813-851`) preserves `buildingNodes`, `buildingEdges`, and `buildingGraph` in `SpatialState` and does not clear `NavigationState.currentRoute` in `NavigationController`.
  - **State side-effect:** `SpatialController.selectFloor(floor)` (`spatial_state.dart:832-839`) overwrites `selectedCurrentLocation` and `selectedDestination` whenever the prior selection is on a different floor, erasing cross-floor endpoints.
- **Trace (UI):**
  - `NavigationScreen` has **no floor switcher** and no floor-filtered `IndoorCanvas`.
  - `MapViewScreen` (`map_view_screen.dart:135-147, 252-276`) has a `LEVEL` floor switcher calling `spatialNotifier.selectFloor(floor)`, but it **never watches `navigationProvider`** and **never passes `highlightedPathNodeIds`** to `IndoorCanvas`, so route highlights vanish/do not appear there.
- **Classification:** **Missing** (no floor-switching route presentation in `NavigationScreen` or `MapViewScreen`; `SpatialController.selectFloor` also resets cross-floor start/destination selections).

### 6. No-Route Behavior When Floors Are Disconnected
- **Trace (State & Engine):**
  - `BuildingGraphAssembler` flags `WARN_DISCONNECTED_COMPONENTS`, `PathfindingService.computeRoute()` returns `NavigationResponseModel(success: false, routeStatus: RouteStatus.noRoute, totalDistance: 0.0, estimatedTimeSeconds: 0.0, turnInstructions: [], message: "No route found from '...' to '...'")`, and `NavigationController` stores it in `currentRoute` (`building_graph_assembler_test.dart` Test 8).
- **Trace (Live App):**
  - `NavigationScreen` (`navigation_screen.dart:157-199`) checks only `if (navState.currentRoute != null)` and renders `Distance: 0.0m • Est: 0.0s` with an empty `ListView`. It never checks `currentRoute.success == false`, never reads `routeStatus` or `currentRoute.message`, and never displays `navState.errorMessage`.
- **Classification:** **Missing** (UI error handling in `NavigationScreen`; engine returns structured `noRoute`, but UI silently displays `0.0m • 0.0s`).

### Cross-Team Blockers (External Dependencies)
- **Live building-wide backend graph fetch (`GET /api/v1/mapping/buildings/:buildingId/graph`):** **Blocked by another team member** (Piyush — `backend/src/config/database.js` stub without `pg`, `MappingController` stubs).
- **Live cross-floor AI target resolution across dynamic buildings:** **Blocked by another team member** (Surabhi / Piyush — backend `SemanticGraphService` reads static `test_data/vit_floor_1.json` and ignores `buildingId`; `HttpSlmQueryService` defaults to `localhost:3000`).

---

## Test Verification Results

All checks were executed on `main` from `apps/mobile/` with zero code edits:

| Command | Exit Code | Actual Result |
|---|---|---|
| `flutter analyze` | `0` | **0 issues** (`No issues found! (ran in 5.6s)`) |
| `flutter test test/features/navigation/` | `0` | **291 / 291 passed** (`00:10 +291: All tests passed!`) — engine, accessibility, emergency, Yen alternative routes, diagnostics, benchmarks, and `building_graph_assembler_test.dart` |
| `flutter test test/core/spatial_state_test.dart test/features/ai/ai_integration_test.dart test/features/versioning/version_rollback_and_diff_test.dart test/presentation/routing_test.dart test/presentation/navigation_shell_test.dart test/presentation/phase5_map_visualization_test.dart` | `0` | **52 / 52 passed** (`00:09 +52: All tests passed!`) |

**Test Coverage Gap Confirmed:** Searching `apps/mobile/test/` shows **zero** widget/integration tests driving `NavigationScreen` route computation, `NavigationController` with `SpatialState.buildingGraph`, `floorTransitions` rendering, or `noRoute` error banners.

---

## Summary Table & Next Integration Hook Points

| Area | Status | Exact Gap Preventing End-to-End Flow |
|---|---|---|
| Engine + `BuildingGraphAssembler` + `SpatialState.buildingGraph` + `MappingState.buildingGraph` | **Implemented but not connected** (Engine **Verified end-to-end** in unit tests) | `NavigationScreen._buildSpatialGraph()` and `AiChatScreen._handleNavigateToDestination()` never call `spatialState.buildSpatialGraph()` or `mappingState.buildSpatialGraph()`. |
| `NavigationScreen` multi-floor & error UI | **Missing** | No floor switcher, no floor-filtered `IndoorCanvas`, no `floorTransitions` UI, no `success == false` / `routeStatus` / `errorMessage` banner, and dropdown/building desync with `spatialStateProvider`. |
| `AiChatScreen` cross-floor routing | **Implemented but not connected** | Reads `spatialState.availableNodes` (active floor only) instead of `spatialState.effectiveBuildingNodes` + `spatialState.buildSpatialGraph()`, and drops `navigationRequest` preferences. |
| Accessibility & routing preferences | **Implemented but not connected** | `NavigationController.calculateRoute()` lacks `NavigationPreferencesModel` parameter/state; `SettingsScreen._preferAccessibleRoutes` is local-only state. |
| Floor switching preserving cross-floor selection | **Missing** | `SpatialController.selectFloor()` resets cross-floor `selectedCurrentLocation`/`selectedDestination`; `MapViewScreen` floor switcher does not render `navigationProvider.currentRoute`. |
| Backend DB-backed building graph & live AI | **Blocked by another team member** | Piyush (`pg` + building graph endpoint) and Surabhi (`SemanticGraphService` live DB + emulator URL). |
