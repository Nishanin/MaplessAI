# MapLess AI — Pratik's Navigation Integration Audit (Phase 1)

**Branch Audited:** `main` (HEAD `3811bdb`, clean working tree)  
**Subsystem Owner:** Pratik (Spatial Intelligence & Navigation)  
**Reference Docs Inspected:** `docs/NAVIGATION_ENGINE_HANDOFF.md`, `docs/INTEGRATION_AUDIT_AND_TEAM_HANDOVER.md`, `docs/SEMANTIC_SPATIAL_BOUNDARY.md`, `docs/API_CONTRACT.md`, `docs/DATA_MODEL.md`  
**Audit Date:** 2026-12-06  
**Scope:** Read-only code, contract, UI, AI handoff, and backend dependency audit + test/analyzer verification. Zero application code was modified.

---

## Classification Key

- **Complete and verified:** Implemented, matches handoff/contract expectations, and verified by inspection and passing tests.
- **Implemented but not integrated:** Fully implemented and tested in the navigation engine/domain layer, but not wired into controllers, state management, or Flutter UI.
- **Partially integrated:** Connected across some layers, but missing critical wiring, error handling, preferences, or multi-floor support.
- **Missing:** Required integration, UI surface, or endpoint is absent from the current codebase.
- **Blocked by another team member:** Cannot be completed end-to-end without upstream/downstream work owned by Nishant, Surabhi, or Piyush.

---

## Executive Summary

Pratik's spatial navigation engine merged cleanly into `main` (via PR #5 `ef9dca6`). All core engine capabilities documented in `docs/NAVIGATION_ENGINE_HANDOFF.md`—Dijkstra, A*, `SpatialGraph`, `TraversalPolicy`, `TurnInstructionGenerator`, `YenAlgorithmEngine`, emergency-exit routing, graph quality diagnostics, and performance benchmarks—are present, intact, and passing **280 / 280** navigation tests (part of **515 / 515** passing Flutter tests, **0** `flutter analyze` issues).

However, **application integration lags behind the engine**:
1. **Multi-floor graphs** are supported by the engine and `assets/test_data/vit_two_floors.json`, but `SpatialController`, `MappingController`, `JsonUtils`, `NavigationScreen`, `IndoorCanvas`, and `BuildingOverviewScreen` only load/render single-floor data with no inter-floor edges.
2. **Accessibility preferences, emergency mode, alternative routes, and A\* selection** are implemented in `PathfindingService` + `TraversalPolicy`, but `NavigationController` and `NavigationScreen` do not expose them, and `SettingsScreen`'s accessibility toggle is local widget state only.
3. **Navigation UI presentation** omits error banners for `noRoute` / `startNodeNotFound` / `destinationNodeNotFound`, floor transition banners, floor switching during cross-floor routes, and alternative route selection.
4. **AI handoff** stops at passing a single-floor `targetNodeId` string (`AiChatScreen`), discarding `navigationRequest` metadata (`preferences`, `resolvedTarget` floor info, `emergencyMode`), failing for multi-floor targets, and hitting `localhost:3000` (which fails on Android emulators).
5. **Backend & database persistence** are stubs/in-memory (`MappingController`, `backend/src/features/navigation/navigation.controller.js`, `Database` without `pg`), and no building-wide graph API endpoint exists yet.

---

## 1. Existing Completed Navigation Capabilities

Comparison of actual `main` code against `docs/NAVIGATION_ENGINE_HANDOFF.md`:

| Capability | Engine / Domain Implementation | Integration Status | Notes vs. `NAVIGATION_ENGINE_HANDOFF.md` |
|---|---|---|---|
| **SpatialGraph & Adjacency** | `SpatialGraph` (`spatial_graph.dart`) | **Complete and verified** (engine) / **Partially integrated** (app) | Directed adjacency list, insertion-order determinism, `fromNodesAndEdges`, `hasEdgeBetween`, `getOutgoingEdges` / `getNeighbors`. `NavigationScreen` uses raw `addNode`/`addEdge` directly. |
| **Dijkstra Shortest Path** | `DijkstraEngine` (`dijkstra_engine.dart`) | **Complete and verified** | Binary min-heap (`_MinHeap`), lazy stale-entry skipping, strict `<` tie-breaking, `TraversalPolicy` support, `nodesExplored` metric. Default engine in `PathfindingService`. |
| **A\* Shortest Path** | `AStarEngine` (`astar_engine.dart`) | **Implemented but not integrated** | Coordinate Euclidean heuristic `h(n)`, runtime `_isHeuristicAdmissible` check with `h=0` fallback, `_AStarHeap`, `TraversalPolicy`. `NavigationController` never passes `NavigationAlgorithm.aStar`. |
| **Traversal Policy (Accessibility & Stairs)** | `TraversalPolicy` (`traversal_policy.dart`) | **Implemented but not integrated** | Enforces `skipBlocked`, `accessible` (intermediate nodes + edges, exempting destination endpoint), `avoidStairs` (`_stairTokens` / `_nonStairTokens`), and Yen exclusions (`excludedNodeIds`, `excludedEdgeIds`). |
| **Multi-Floor Transition Generation** | `PathfindingService._buildFloorTransitions` & `_detectContractViaType` | **Implemented but not integrated** | Emits contract-compliant `FloorTransitionModel` (`viaType` strictly `'stairs' \| 'elevator' \| 'ramp'`), throwing `GraphException('UNKNOWN_FLOOR_TRANSITION_TYPE')` on unknown types. |
| **Turn-by-Turn Instruction Generation** | `TurnInstructionGenerator` (`turn_instruction_generator.dart`) | **Complete and verified** (engine) / **Partially integrated** (UI) | Deterministic bearing delta classification (`straight`, `slightLeft/Right`, `left/right`, `sharpLeft/Right`, `uTurn`, `floorTransition`, `start`, `arrival`) and straight-segment consolidation. Minor nuance: `_detectViaType` emits `'lift'` in prose and only checks node categories (not `edge.metadata`), whereas `_detectContractViaType` checks both and emits `'elevator'`. |
| **Emergency Exit Routing** | `PathfindingService.computeEmergencyRoute` (`pathfinding_service.dart:275-454`) | **Implemented but not integrated** | Evaluates all nodes with `category == 'emergency_exit'` or `metadata['isEmergencyExit'] == true` / `metadata['emergencyExit'] == true`; picks minimum actual graph traversal cost; handles already-at-exit 0-distance case. |
| **Alternative Routes (Yen's K-Shortest)** | `YenAlgorithmEngine` (`yen_algorithm_engine.dart`) & `AlternativeRoutesResult` | **Implemented but not integrated** | Loopless spur-path search up to `maxK = 5`, graph-immutable policy exclusions, deterministic node/edge signature tie-breaking, `RouteComparisonModel` deltas. Zero callers outside `pathfinding_service.dart` and tests. |
| **Graph Quality Diagnostics** | `SpatialGraph.validate`, `validateOrThrow`, `GraphDiagnostic` (`graph_diagnostic.dart`) | **Implemented but not integrated** | Checks empty graph, missing nodes, invalid distance, self-loops, duplicate edges, geometric mismatches, floor connector metadata, dead ends, isolated nodes, unreachable exits, connected components. **Doc discrepancy:** `NAVIGATION_ENGINE_HANDOFF.md` Section 5 lists lowercase codes (`empty_graph`, etc.), whereas `DiagnosticCode` uses `ERR_*` / `WARN_*` prefixed codes (`ERR_EMPTY_GRAPH`, `WARN_SELF_LOOP`, etc.). |
| **Performance & Scalability Benchmarks** | `navigation_performance_benchmark_test.dart` | **Complete and verified** | All benchmark assertions pass across Small (100 nodes), Medium (1,000 nodes), and Large (5,000 nodes) multi-floor synthetic graphs. |
| **Navigation Contracts & Models** | `NavigationRequestModel`, `NavigationResponseModel`, `FloorTransitionModel`, `TurnInstructionModel` | **Complete and verified** (with documented nuance) | Matches `contracts/navigation-response.schema.json`. As documented in `NAVIGATION_ENGINE_HANDOFF.md` Section 8, `NavigationRequestModel.fromJson` requires non-null `startNodeId` and `destinationNodeId` (whereas JSON schema allows `startNodeId: null` and AI handoff includes `intent`, `resolvedTarget`, etc.). |

**Merge Integrity Verdict:** Nothing from Pratik's navigation engine was lost or reverted during the merge into `main`. All engine classes, algorithms, models, and 280 navigation tests are intact.

---

## 2. Files and Classes Inspected

### Navigation Engine, Models, & State (Flutter)
- `apps/mobile/lib/features/navigation/domain/spatial_graph.dart` — `SpatialGraph`, `GraphValidationResult`
- `apps/mobile/lib/features/navigation/domain/graph_diagnostic.dart` — `DiagnosticSeverity`, `DiagnosticCode`, `GraphDiagnostic`, `GraphQualityOptions`
- `apps/mobile/lib/features/navigation/services/dijkstra_engine.dart` — `DijkstraEngine`, `DijkstraResult`, `_MinHeap`
- `apps/mobile/lib/features/navigation/services/astar_engine.dart` — `AStarEngine`, `AStarResult`, `_AStarHeap`
- `apps/mobile/lib/features/navigation/services/traversal_policy.dart` — `TraversalPolicy`
- `apps/mobile/lib/features/navigation/services/pathfinding_service.dart` — `NavigationAlgorithm`, `IPathfindingService`, `PathfindingService`
- `apps/mobile/lib/features/navigation/services/turn_instruction_generator.dart` — `TurnType`, `TurnInstruction`, `TurnInstructionGenerator`
- `apps/mobile/lib/features/navigation/services/yen_algorithm_engine.dart` — `YenAlgorithmEngine`, `YenPath`, `YenResult`
- `apps/mobile/lib/features/navigation/models/alternative_routes_result.dart` — `AlternativeRoutesResult`, `RouteComparisonModel`
- `apps/mobile/lib/features/navigation/state/navigation_controller.dart` — `NavigationState`, `NavigationController`, `navigationProvider`

### Core Models, State, Networking, & Routing (Flutter)
- `apps/mobile/lib/core/models/navigation_request_model.dart` — `NavigationPreferencesModel`, `NavigationRequestModel`
- `apps/mobile/lib/core/models/navigation_response_model.dart` — `TurnInstructionModel`, `FloorTransitionModel`, `RouteStatus`, `NavigationResponseModel`
- `apps/mobile/lib/core/models/building_model.dart` — `BuildingModel`
- `apps/mobile/lib/core/models/floor_model.dart` — `FloorModel`
- `apps/mobile/lib/core/models/node_model.dart` — `NodeModel`
- `apps/mobile/lib/core/models/edge_model.dart` — `EdgeModel`
- `apps/mobile/lib/core/models/ai_query_model.dart` — `UserContextModel`, `AiQueryModel`
- `apps/mobile/lib/core/models/ai_response_model.dart` — `AiEntityModel`, `AiResponseModel`
- `apps/mobile/lib/core/state/spatial_state.dart` — `SpatialState`, `SpatialController`, `spatialStateProvider`
- `apps/mobile/lib/core/utils/json_utils.dart` — `IndoorDataset`, `JsonUtils`
- `apps/mobile/lib/core/errors/exceptions.dart` — `AppException`, `NetworkException`, `ValidationException`, `GraphException`
- `apps/mobile/lib/core/constants/api_constants.dart` — `ApiConstants`
- `apps/mobile/lib/core/networking/api_endpoints.dart` — `ApiEndpoints`
- `apps/mobile/lib/core/networking/api_client.dart` — `ApiClient`
- `apps/mobile/lib/core/routing/app_router.dart` — `AppRouter`

### Presentation, Mapping, AI, & Versioning (Flutter)
- `apps/mobile/lib/features/mapping/state/mapping_controller.dart` — `MappingState`, `MappingController`, `mappingProvider`
- `apps/mobile/lib/features/mapping/domain/map_draft_model.dart` — `MapLifecycleState`, `MapDraft`
- `apps/mobile/lib/features/mapping/domain/map_validation_service.dart` — `ValidationIssue`, `ValidationResult`, `MapValidationService`
- `apps/mobile/lib/features/mapping/services/api_creator_mapping_repository.dart` — `ApiCreatorMappingRepository`
- `apps/mobile/lib/features/mapping/services/mock_creator_mapping_repository.dart` — `MockCreatorMappingRepository`
- `apps/mobile/lib/features/mapping/presentation/screens/navigation_screen.dart` — `NavigationScreen`
- `apps/mobile/lib/features/mapping/presentation/screens/map_view_screen.dart` — `MapViewScreen`
- `apps/mobile/lib/features/mapping/presentation/screens/visitor_screen.dart` — `VisitorScreen`
- `apps/mobile/lib/features/mapping/presentation/screens/building_overview_screen.dart` — `BuildingOverviewScreen`
- `apps/mobile/lib/features/mapping/presentation/screens/buildings_screen.dart` — `BuildingsScreen`
- `apps/mobile/lib/features/mapping/presentation/screens/home_screen.dart` — `HomeScreen`
- `apps/mobile/lib/features/mapping/presentation/screens/home_shell_screen.dart` — `HomeShellScreen`
- `apps/mobile/lib/features/mapping/presentation/screens/settings_screen.dart` — `SettingsScreen`
- `apps/mobile/lib/features/mapping/presentation/screens/ai_chat_screen.dart` — `AiChatScreen`
- `apps/mobile/lib/features/mapping/presentation/screens/creator_preview_screen.dart` — `CreatorPreviewScreen`
- `apps/mobile/lib/features/mapping/presentation/widgets/indoor_canvas.dart` — `IndoorCanvas`, `_IndoorMapPainter`
- `apps/mobile/lib/features/mapping/presentation/widgets/multi_floor_visualizer.dart` — `MultiFloorVisualizer`
- `apps/mobile/lib/features/mapping/presentation/widgets/map_controls.dart` — `MapFloatingControls`
- `apps/mobile/lib/features/ai/state/ai_controller.dart` — `ChatMessage`, `AiState`, `AiController`, `aiUseMockProvider`, `slmQueryServiceProvider`, `aiProvider`
- `apps/mobile/lib/features/ai/services/http_slm_query_service.dart` — `HttpSlmQueryService`
- `apps/mobile/lib/features/ai/services/slm_query_service.dart` — `ISlmQueryService`, `SlmQueryService`
- `apps/mobile/lib/features/versioning/state/versioning_controller.dart` — `VersioningState`, `VersioningController`, `versioningProvider`

### Backend, SQL, Contracts, & Fixtures
- `backend/src/features/navigation/navigation.controller.js` — `NavigationController` (stub)
- `backend/src/features/mapping/mapping.controller.js` & `mapping.router.js` — `MappingController` (stubs)
- `backend/src/features/ai/ai.controller.js`, `navigation_request.service.js`, `semantic_graph.service.js`
- `backend/src/features/versioning/versioning.repository.js` — `BuildingMutex`, `VersioningRepository`
- `backend/src/config/database.js` — `Database` (stub)
- `backend/sql/001_initial_schema.sql` — `buildings`, `floors`, `nodes`, `edges`, `semantic_metadata`, `map_versions`
- `contracts/building.schema.json`, `floor.schema.json`, `node.schema.json`, `edge.schema.json`, `navigation-request.schema.json`, `navigation-response.schema.json`, `ai-response.schema.json`
- `apps/mobile/assets/test_data/vit_floor_1.json`, `apps/mobile/assets/test_data/vit_two_floors.json`

### Tests Inspected
- `apps/mobile/test/features/navigation/multi_floor_navigation_test.dart`
- `apps/mobile/test/core/spatial_state_test.dart`
- `apps/mobile/test/features/ai/ai_integration_test.dart`
- `apps/mobile/test/presentation/routing_test.dart`

---

## 3. Multi-Floor Graph Integration Status

### Finding: Does the app construct one building-wide graph or only load individual floor graphs?
**The application only loads individual floor graphs.** It never constructs a building-wide `SpatialGraph` in live application state or UI.

### Detailed Checklist

| Check | Status | Evidence |
|---|---|---|
| Nodes from different floors can coexist in one `SpatialGraph` | **Complete and verified** (Engine) / **Missing** (App state) | `SpatialGraph` stores nodes keyed by `node.id` across any `floorId` (`multi_floor_navigation_test.dart:68-96`). However, `SpatialController` (`spatial_state.dart:133-420, 538-573`) replaces `availableNodes`/`availableEdges` on every `selectFloor()` call, and `MappingController.loadMockDataset()` (`mapping_controller.dart:75-90`) loads single-floor `vit_floor_1.json`. |
| `floorId` values are retained | **Complete and verified** | `NodeModel.floorId` is preserved in `SpatialGraph`, `SpatialState`, `MappingState`, and `IndoorDataset`. |
| Elevator connectors are correctly represented | **Complete and verified** (Engine & `vit_two_floors.json`) / **Missing** (App fixtures & state) | `vit_two_floors.json` defines `lift-f1` ↔ `lift-f2` with `metadata.connectorType: "elevator"` and `accessible: true`. By contrast, `SpatialController._getEdgesForFloor()` (`spatial_state.dart:397-420`) only links nodes sequentially within one floor and creates **zero** vertical edges between `node-elevator-01`, `node-f2-elevator-01`, and `node-f3-elevator-01`. |
| Staircase connectors are correctly represented | **Complete and verified** (Engine & `vit_two_floors.json`) / **Missing** (App fixtures & state) | `vit_two_floors.json` defines `stairs-f1` ↔ `stairs-f2` with `metadata.connectorType: "stairs"` and `accessible: false`. `SpatialController._getEdgesForFloor()` creates **zero** vertical edges between `node-stairs-01`, `node-f2-stairs-01`, and `node-f3-stairs-01`. |
| Connector metadata is preserved | **Complete and verified** | `EdgeModel.metadata` (`viaType` / `connectorType`) and `NodeModel.metadata` are preserved verbatim in `SpatialGraph` and inspected by `TraversalPolicy` and `PathfindingService`. |
| Directed / undirected edge semantics are correct | **Complete and verified** | `SpatialGraph` enforces strict directed edges (`addEdge` appends only to `_adjacencyList[edge.startNodeId]`). Bidirectional corridors/elevators/stairs require explicit paired edges (present in `vit_two_floors.json`, **missing** in `SpatialController._getEdgesForFloor` which only generates one-way sequential edges!). |
| Floor transitions are returned correctly | **Complete and verified** (Engine) / **Missing** (UI) | `PathfindingService._buildFloorTransitions` emits `FloorTransitionModel(fromFloorId, toFloorId, viaType, nodeId)`. `NavigationScreen` never accesses `currentRoute.floorTransitions`. |
| Route reconstruction works across multiple floors | **Complete and verified** (Engine) / **Missing** (App state & UI) | `DijkstraEngine`, `AStarEngine`, `YenAlgorithmEngine`, `PathfindingService`, and `TurnInstructionGenerator` reconstruct and validate multi-floor paths (`multi_floor_navigation_test.dart`). `IndoorDataset.fromJson` (`json_utils.dart:25-46`) only parses singular `json['floor']` (ignoring `floors`), `NavigationScreen._buildSpatialGraph()` (`navigation_screen.dart:36-46`) only reads single-floor `mappingState`, and `IndoorCanvas` (`indoor_canvas.dart`) has no floor filtering or cross-floor route rendering. |

**Additional App-Level Gaps Found:**
- `BuildingOverviewScreen` (`building_overview_screen.dart:161-167`) passes `spatialState.availableNodes` (current floor only) to `MultiFloorVisualizer.allNodes`, so non-selected floor cards display `0` elevators, `0` stairs, and `0` emergency exits.
- `HomeScreen.initState()` (`home_screen.dart:32`) calls `mappingProvider.notifier.loadMockDataset()`, loading single-floor `vit_floor_1.json` (`vit-ce`, `floor-1`), while `SpatialController` defaults to `bld-vit-cc-01` (`flr-vit-ab1-01`..`03`) if `loadMockDatasetFromAsset()` fails or after `selectBuilding`/`selectFloor`. Even when `loadMockDatasetFromAsset()` succeeds, `SpatialController.initialize()` (`spatial_state.dart:428-442`) mixes `dataset.building` (`vit-ce`) with `_defaultAb1Floors` (`flr-vit-ab1-01`..`03`), causing a building/floor ID mismatch if the user switches floors in `MapViewScreen`!

---

## 4. Accessibility Preference Integration Status

End-to-end flow trace:

```text
Flutter Preference UI (SettingsScreen / NavigationScreen / AiChatScreen)
  ──[DISCONNECTED]──▶ NavigationController (NavigationState)
  ──[DEFAULT ONLY]──▶ NavigationRequestModel (NavigationPreferencesModel)
  ──[CONNECTED]─────▶ PathfindingService.computeRoute / computeEmergencyRoute / computeAlternativeRoutes
  ──[CONNECTED]─────▶ TraversalPolicy.fromPreferences
  ──[CONNECTED]─────▶ DijkstraEngine / AStarEngine (activePolicy.canTraverse)
  ──[CONNECTED]─────▶ NavigationResponseModel
```

| Layer / Preference | Status | Finding |
|---|---|---|
| Engine (`NavigationPreferencesModel` → `PathfindingService` → `TraversalPolicy` → `DijkstraEngine` / `AStarEngine` → `NavigationResponseModel`) | **Complete and verified** | All 4 fields (`accessible`, `avoidStairs`, `avoidBlockedEdges`, `emergencyMode`) are enforced identically across Dijkstra, A*, Yen's algorithm, and Emergency routing (`accessibility_routing_test.dart`, `emergency_routing_test.dart`). |
| `accessible` in Flutter App | **Implemented but not integrated** | `SettingsScreen` (`settings_screen.dart:24, 82-91`) has a local `bool _preferAccessibleRoutes = false` switch that is never persisted or read outside `SettingsScreen`. `NavigationController` (`navigation_controller.dart:54-73`) and `NavigationScreen` have no `accessible` state or UI control. `AiChatScreen` ignores `constraints['accessible']` and `navigationRequest['preferences']['accessible']`. |
| `avoidStairs` in Flutter App | **Implemented but not integrated** | Not exposed in `SettingsScreen`, `NavigationScreen`, `NavigationController`, or `AiChatScreen`. |
| `avoidBlockedEdges` in Flutter App | **Partially integrated** | Defaults to `true` via `const NavigationPreferencesModel()` in `NavigationRequestModel`, so `NavigationController` implicitly skips blocked edges, but there is no preference state or UI toggle/diagnostic for it. |
| `emergencyMode` in Flutter App | **Implemented but not integrated** | Neither `NavigationController`, `NavigationScreen`, `VisitorScreen`, `HomeScreen`, nor `AiChatScreen` invokes `computeEmergencyRoute` or sets `emergencyMode: true`. |

---

## 5. Navigation UI Integration Status

Evaluation of `NavigationScreen` (`navigation_screen.dart`), `IndoorCanvas` (`indoor_canvas.dart`), `MapViewScreen` (`map_view_screen.dart`), and `MultiFloorVisualizer` (`multi_floor_visualizer.dart`):

| UI Feature | Engine Status | UI Status | Observed Behaviour & Gap |
|---|---|---|---|
| **Route polyline** | **Complete and verified** | **Partially integrated** | `IndoorCanvas` (`indoor_canvas.dart:338-361`) highlights edges whose endpoints are sequential in `highlightedPathNodeIds`, rather than matching `currentRoute.edgeIds`. Works for single-floor routes; cannot isolate per-floor segments of a multi-floor route because `IndoorCanvas` has no floor filter. |
| **Source and destination** | **Complete and verified** | **Partially integrated** | `NavigationScreen` (`navigation_screen.dart:65-117`) renders start/destination dropdowns and passes `visitorNodeId` / `selectedNodeId` to `IndoorCanvas`. Bug: dropdowns fall back to `spatialState.availableNodes` if `mappingState.nodes` is empty, while `_buildSpatialGraph()` reads only `mappingState.nodes`/`mappingState.edges`. Also `NavigationScreen`'s local `_startNodeId`/`_destNodeId` can drift from `NavigationController` when navigated to from `AiChatScreen`. |
| **Distance** | **Complete and verified** | **Partially integrated** | `NavigationScreen:170` renders raw `'Distance: ${navState.currentRoute!.totalDistance}m'`; displays `0.0m` even when `currentRoute.success == false`. |
| **Estimated time** | **Complete and verified** | **Partially integrated** | `NavigationScreen:171` renders raw seconds `'Est: ${navState.currentRoute!.estimatedTimeSeconds}s'`; displays `0.0s` even when `currentRoute.success == false`. |
| **Turn instructions** | **Complete and verified** | **Partially integrated** | `NavigationScreen:176-195` renders `turnInstructions` (`step`, `instruction`, `distance`, `bearing`). Does not format distance cleanly (raw double) or visually differentiate turn types / floor transitions / arrival steps. |
| **Floor transitions** | **Complete and verified** | **Missing** | `NavigationScreen` never reads `navState.currentRoute!.floorTransitions` (no transition cards, chips, or elevator/stairs/ramp badges). |
| **Alternative routes** | **Complete and verified** | **Missing** | `NavigationController` and `NavigationScreen` do not call `computeAlternativeRoutes` / `findAlternativeRoutes`, store `AlternativeRoutesResult`, render route comparisons, or allow switching between candidate routes. |
| **No-route errors** | **Complete and verified** | **Missing** | `NavigationScreen` ignores `currentRoute.success == false`, `currentRoute.routeStatus` (`noRoute`, `startNodeNotFound`, `destinationNodeNotFound`, `invalidRequest`), `currentRoute.message`, and `navState.errorMessage`. A failed route silently displays `Distance: 0.0m • Est: 0.0s` and an empty step list. |
| **Floor switching during cross-floor navigation** | **Complete and verified** (Engine) | **Missing** | `MapViewScreen` has a `LEVEL` floor switcher for browsing `SpatialController` single-floor fixtures, and `BuildingOverviewScreen` has `MultiFloorVisualizer`, but `NavigationScreen` has **no** floor switcher, no active-floor filtering for `IndoorCanvas`, and no step-linked or transition-triggered floor switching. |

---

## 6. AI Handoff Status

Inspection of `ai.controller.js`, `navigation_request.service.js`, `semantic_graph.service.js`, `HttpSlmQueryService`, `AiController`, `AiChatScreen`, and `NavigationController`:

| Handoff Step | Status | Evidence & Gap |
|---|---|---|
| 1. AI returns a valid destination node ID | **Partially integrated** | Backend `AiController` + `SemanticGraphService` resolves deterministic `targetNodeId` against static `test_data/vit_floor_1.json` (ignores `buildingId`, cannot spatially rank `FIND_NEAREST` across multiple matches so returns `FALLBACK` on ambiguity). On Flutter, `HttpSlmQueryService` (`http_slm_query_service.dart:24`) defaults to `ApiConstants.localhostBaseUrl` (`http://localhost:3000`), which fails on Android emulators (`10.0.2.2` required). |
| 2. Building ID and floor information are preserved | **Partially integrated** | Backend `NavigationRequestService.buildNavigationRequest` populates `buildingId` and `resolvedTarget` (`nodeId`, `name`, `category`, `floorNumber`, `floorName`, `buildingId`, `accessible`). However, `AiController` does not filter `SemanticGraphService` by `buildingId`, and Flutter `AiChatScreen` (`ai_chat_screen.dart:73-84, 342`) only checks if `targetNodeId` exists in the active single-floor `allNodes` list (`Target node "..." not on active floor.`), discarding `resolvedTarget` floor metadata. |
| 3. A structured navigation request is created | **Partially integrated** | Backend `NavigationRequestService` builds and schema-validates `navigationRequest` (with `preferences.accessible`, `avoidStairs`, `avoidBlockedEdges`, `emergencyMode`, and `startNodeId` nullable). However, Flutter `AiResponseModel` keeps `navigationRequest` as an untyped `Map<String, dynamic>?`, `AiChatScreen` never reads it, and `NavigationRequestModel.fromJson` (`navigation_request_model.dart:51-52`) crashes with `TypeError` if `startNodeId` is `null`. |
| 4. The routing service receives that request | **Partially integrated** | `AiChatScreen._handleNavigateToDestination` (`ai_chat_screen.dart:89-101`) only forwards `targetNodeId` (and `startNodeId` if already selected) to `NavigationController.calculateRoute`, creating a fresh `NavigationRequestModel` with default preferences—**dropping** AI-derived `accessible`, `avoidStairs`, and `emergencyMode` preferences. If `startNodeId == null`, no route is computed. |
| 5. The resulting route is displayed | **Partially integrated** | Pushes `AppRouter.navigation`, which displays single-floor routes when `startNodeId` and `targetNodeId` are both on the active floor, but fails to display cross-floor routes, emergency routes, or structured `noRoute` errors. |

---

## 7. Backend and Database Dependencies

### What Navigation Currently Receives
- **Static JSON fixtures:** `MappingController.loadMockDataset()` and `SpatialController.initialize()` load `apps/mobile/assets/test_data/vit_floor_1.json` (single floor). Backend `SemanticGraphService` reads `test_data/vit_floor_1.json`. (`vit_two_floors.json` exists in `assets/test_data/` and `test_data/` but is only used by unit tests.)
- **In-memory / hardcoded Flutter state:** `SpatialController` falls back to hardcoded `_defaultBuildings`, `_defaultAb1Floors`, `_getNodesForFloor`, `_getEdgesForFloor` (no cross-floor edges). `creatorUseMockProvider` defaults to `true` (`MockCreatorMappingRepository`).
- **Real backend data:** **None.**
  - `backend/src/config/database.js` is a stub (`pg` is not in `backend/package.json`); `VersioningRepository.isLivePostgres()` is always `false`.
  - `MappingController` (`backend/src/features/mapping/mapping.controller.js`) returns hardcoded `vit-ce` in `getBuildings`, empty `nodes: [], edges: []` in `getFloorGraph`, and echoes `req.body` without persistence in `createNode` / `createEdge`.
  - `backend/src/features/navigation/navigation.controller.js` (`POST /api/v1/navigation/route`) is a hardcoded 15 m stub and is unused by the Flutter client (routing executes deterministically on-device in Dart).
  - `ApiEndpoints.buildings`, `ApiEndpoints.floorGraph`, and `ApiEndpoints.computeRoute` have no callers in Flutter `lib/`.

### Exact Interface Required from Piyush for Building-Wide Graph Construction
Note that `backend/sql/001_initial_schema.sql` already models building-wide topology cleanly: `floors` links to `buildings`, `nodes` links to `floors`, and `edges` (`start_node_id`, `end_node_id`) links any two `nodes` regardless of `floor_id`. Similarly, `VersioningRepository.getActiveMapState(buildingId)` (`versioning.repository.js:323-359`) queries across all floors of a building.

To enable building-wide multi-floor routing from live PostgreSQL data, Piyush needs to provide:

1. **Live PostgreSQL Pool & Fixed Versioning/Mapping Persistence:**
   - Install `pg` and implement real `pg.Pool` in `backend/src/config/database.js`.
   - Execute `001_initial_schema.sql` and `002_versioning_audit_and_indexes.sql`.
   - Fix existing bugs in `versioning.repository.js` / `versioning.service.js` (mutex release on `connect`/`ROLLBACK` failure, `versionTag` reference, transactional reads, node/edge `semantic_metadata` cleanup on rollback).
   - Replace `MappingController` stubs with PostgreSQL CRUD, and allow cross-floor edge creation (e.g., `POST /api/v1/mapping/buildings/:buildingId/edges` or permitting cross-floor `startNodeId`/`endNodeId` in `POST .../floors/:floorId/edges`).

2. **Building-Wide Graph Read Endpoint (Missing from `mapping.router.js` and `API_CONTRACT.md`):**
   - **Endpoint:** `GET /api/v1/mapping/buildings/:buildingId/graph` (and `GET /api/v1/mapping/buildings` returning full `BuildingModel` fields: `id`, `name`, `address`, `category`, `latitude`, `longitude`, `metadata`).
   - **Required Response Payload (camelCase, strictly matching `contracts/*.schema.json`):**
     ```json
     {
       "building": {
         "id": "vit-ce",
         "name": "VIT Computer Engineering",
         "address": "...",
         "category": "college",
         "latitude": 18.4636,
         "longitude": 73.8682,
         "metadata": {}
       },
       "floors": [
         {
           "id": "floor-1",
           "buildingId": "vit-ce",
           "floorNumber": 1,
           "name": "First Floor",
           "elevation": 4.0,
           "metadata": {}
         }
       ],
       "nodes": [
         {
           "id": "lift-f1",
           "name": "Elevator 1 Floor 1",
           "category": "elevator",
           "floorId": "floor-1",
           "x": 10.0,
           "y": 25.0,
           "accessible": true,
           "metadata": {}
         }
       ],
       "edges": [
         {
           "id": "edge-lift1-lift2",
           "startNodeId": "lift-f1",
           "endNodeId": "lift-f2",
           "distance": 4.0,
           "bearing": 0.0,
           "accessible": true,
           "blocked": false,
           "metadata": { "connectorType": "elevator" }
         }
       ],
       "semanticMetadata": []
     }
     ```
   - **Critical Invariants for SpatialGraph Compatibility:**
     1. **CamelCase row mapping:** `VersioningRepository.getActiveMapState()` currently returns raw `pg` snake_case rows (`floor_id`, `start_node_id`, `end_node_id`, `floor_number`, `building_id`) when `isLivePostgres()` is true. All endpoints consumed by Flutter and `SemanticGraphService` must map columns to camelCase matching `contracts/*.schema.json`.
     2. **All floors & inter-floor edges included:** `edges` must return every edge whose `start_node_id` or `end_node_id` belongs to any floor in `buildingId`, including both directions where bidirectional travel is allowed.
     3. **Connector metadata preserved:** Cross-floor edges must retain `metadata.connectorType` / `metadata.viaType` (`'stairs'`, `'elevator'`, or `'ramp'`) or connect nodes whose `category` identifies `'stairs'`, `'elevator'`/`'lift'`, or `'ramp'`, otherwise `SpatialGraph.validate()` flags `WARN_MALFORMED_FLOOR_CONNECTOR` and `_buildFloorTransitions` throws `UNKNOWN_FLOOR_TRANSITION_TYPE`.
     4. **404 on unknown `buildingId`** using the standard `{ error: { code, message } }` envelope in `API_CONTRACT.md`.

---

## 8. Tests and Results

All commands were executed on `main` from `apps/mobile/` after full codebase inspection:

| Command | Exit Code | Actual Output / Result |
|---|---|---|
| `flutter test test/features/navigation/` | `0` | **280 / 280 tests passed** (`00:15 +280: All tests passed!`). Covers Dijkstra, A*, `SpatialGraph`, `TurnInstructionGenerator`, `PathfindingService`, `accessibility_routing_test.dart`, `emergency_routing_test.dart`, `alternative_routes_test.dart`, `multi_floor_navigation_test.dart`, `graph_quality_validation_test.dart`, `engine_integration_test.dart`, and `navigation_performance_benchmark_test.dart`. |
| `flutter analyze` | `0` | **0 issues** (`No issues found! (ran in 16.1s)`). |
| `flutter test` | `0` | **515 / 515 tests passed** (`00:42 +515: All tests passed!`). Full mobile unit + widget test suite. |

*(Note: Backend Jest tests were not part of Task 7 and were not run during this audit.)*

---

## 9. Missing Functionality (Integration & Wiring Gaps)

1. **Building-wide graph storage & loading in Flutter (`SpatialState` / `MappingController` / `JsonUtils`):**
   - **Status:** **Missing**
   - `IndoorDataset` only parses a single `floor`; `SpatialController` discards other floors' nodes/edges on `selectFloor()` and lacks inter-floor edges in its built-in fixtures; `SpatialState` has no building-wide `SpatialGraph` builder or `getNodesForFloor(floorId)` selector.
2. **Preferences & Routing Mode State in `NavigationController`:**
   - **Status:** **Implemented but not integrated**
   - `NavigationState` / `NavigationController` do not hold `NavigationPreferencesModel` (`accessible`, `avoidStairs`, `avoidBlockedEdges`, `emergencyMode`), `NavigationAlgorithm` (`dijkstra` / `aStar`), or `AlternativeRoutesResult`, nor do they expose `computeEmergencyRoute` or `computeAlternativeRoutes`.
3. **Preference UI Wiring (`SettingsScreen` & `NavigationScreen`):**
   - **Status:** **Implemented but not integrated** / **Missing**
   - `SettingsScreen._preferAccessibleRoutes` is unpersisted local state; `NavigationScreen` lacks toggles for wheelchair accessible, avoid stairs, emergency exit mode, and alternative routes.
4. **Navigation Error, Transition, & Multi-Floor UI (`NavigationScreen` & `IndoorCanvas`):**
   - **Status:** **Missing**
   - `NavigationScreen` does not handle `currentRoute.success == false` / `routeStatus`, does not show `floorTransitions`, does not support floor switching or per-floor route filtering on `IndoorCanvas`, and does not show alternative routes.
5. **Typed AI Handoff Consumption (`AiChatScreen` & `NavigationRequestModel`):**
   - **Status:** **Partially integrated**
   - `AiChatScreen` ignores `AiResponseModel.navigationRequest` (dropping `preferences` and `resolvedTarget` floor metadata) and blocks cross-floor targets. `NavigationRequestModel.fromJson` crashes on `startNodeId: null` and lacks optional AI fields (`intent`, `resolvedTarget`, etc.).
6. **Stale Route Cleanup on Map Rollback (`VersioningController`):**
   - **Status:** **Missing**
   - `VersioningController._refreshActiveMapState` updates `spatialStateProvider` and `mappingProvider`, leaving stale `navigationProvider` routes referencing deleted nodes/edges.
7. **Live Building-Wide Backend Graph API & Persistence (`MappingController` / `Database`):**
   - **Status:** **Blocked by another team member** (Piyush)
   - No `GET /api/v1/mapping/buildings/:buildingId/graph` endpoint; `MappingController` and `Database` are stubs; backend `/api/v1/navigation/route` is an unused stub.
8. **Navigation UI Widget & Integration Tests:**
   - **Status:** **Missing**
   - `test/features/navigation/` has 280 engine tests, but there are no widget/provider tests covering `NavigationController` + `NavigationScreen` with preferences, `noRoute` error display, emergency mode, alternative routes, or multi-floor transitions.

---

## 10. Prioritized Implementation Plan (Next Phases)

### P0 — Client-Side Multi-Floor Graph Assembly & Shared Preferences State (No External Blockers)
1. **Extend `IndoorDataset` & `JsonUtils` (`json_utils.dart`):**
   - Parse `floors: List<FloorModel>` (with backward-compatible fallback to `[floor]`), preserving all building floors, nodes, and cross-floor edges (supporting `assets/test_data/vit_two_floors.json`).
2. **Enable Building-Wide Graph in `SpatialController` (`spatial_state.dart`):**
   - Store building-wide `allBuildingNodes` and `allBuildingEdges` alongside the active `selectedFloor`, keeping `availableNodes`/`availableEdges` filtered to `selectedFloor` for existing single-floor screens (backward-compatible) while exposing building-wide `SpatialGraph` construction and per-floor lookup helpers.
   - Add bidirectional inter-floor elevator and stair edges (with proper `connectorType` metadata) to `_defaultAb1Floors` fallback fixtures, and fix the `initialize()` `vit-ce` vs `_defaultAb1Floors` ID mismatch.
3. **Create Shared Routing Preferences Provider & Extend `NavigationController` (`navigation_controller.dart`):**
   - Store `NavigationPreferencesModel`, `NavigationAlgorithm`, `AlternativeRoutesResult?`, and `GraphValidationResult?` in `NavigationState` (or a dedicated `navigationPreferencesProvider`).
   - Add methods: `setPreferences(...)`, `toggleAccessible(...)`, `toggleAvoidStairs(...)`, `setAlgorithm(...)`, `calculateRouteFromRequest(SpatialGraph, NavigationRequestModel)`, `calculateEmergencyRoute(SpatialGraph, String buildingId)`, and `calculateAlternativeRoutes(SpatialGraph, String buildingId, {int maxRoutes = 3})`.
   - Wire `SettingsScreen` ("Prefer Accessible Routes") to the shared preference provider.

### P1 — Navigation UI Presentation & Error Handling
4. **Upgrade `NavigationScreen` & `IndoorCanvas` (`navigation_screen.dart`, `indoor_canvas.dart`):**
   - Build `SpatialGraph` from building-wide nodes/edges (with fallback to `spatialState` when `mappingState` is empty) and validate via `graph.validate()` without crashing UI.
   - Render explicit error banner/empty-state when `currentRoute.success == false` (mapped by `RouteStatus`) and when `navState.errorMessage != null`, hiding `0.0m` / `0.0s` metrics on failure.
   - Add accessibility/stairs/emergency quick-toggles and an alternative-routes selector (`RouteComparisonModel` cards showing distance/time/floor deltas).
   - Add active floor switcher on `NavigationScreen`, filter `IndoorCanvas` to the currently viewed floor, draw `edgeIds`-matched route segments with cross-floor transition indicators (`FloorTransitionModel`), and allow tapping a floor-transition step to switch the displayed floor.
   - Update `BuildingOverviewScreen` to pass all building nodes to `MultiFloorVisualizer` so all floor cards display accurate connector counts.

### P1 — AI & Versioning Integration Fixes
5. **Upgrade AI-to-Navigation Handoff (`ai_chat_screen.dart` + contract alignment):**
   - Consume `AiResponseModel.navigationRequest` (preserving `preferences.accessible`, `avoidStairs`, `emergencyMode`, `resolvedTarget` floor metadata) and allow cross-floor destinations present in the building-wide graph (auto-switching start/view floor as needed).
   - Handle `startNodeId == null` cleanly (prompt user to pick/confirm current node or use `spatialState.selectedCurrentLocation` before routing).
6. **Reset Navigation on Version Rollback (`versioning_controller.dart`):**
   - Call `ref.read(navigationProvider.notifier).clearRoute()` inside `VersioningController._refreshActiveMapState`.

### P2 — Backend Graph Sync & Documentation Alignment
7. **Integrate Building-Wide Backend API (once Piyush completes DB persistence):**
   - Add `BuildingGraphRepository` / `ApiMappingGraphService` consuming `GET /api/v1/mapping/buildings/:buildingId/graph` with fallback to bundled fixtures.
   - Decide team-wide whether `POST /api/v1/navigation/route` should be retired (client-only routing) or backed by a real server-side graph engine.
8. **Align `NAVIGATION_ENGINE_HANDOFF.md`:**
   - Update Section 5 diagnostic code table to reflect actual `ERR_*` / `WARN_*` constants in `graph_diagnostic.dart`, and track Proposals 1 & 2 for nullable `destinationNodeId` in emergency mode and `startNodeId` in AI handoff.
9. **Add Integration & Widget Tests:**
   - Add Riverpod + widget tests for multi-floor `NavigationScreen`, preference toggles, `noRoute` error display, alternative route selection, emergency exit button, and cross-floor AI handoff.

---

## 11. Tasks Requiring Coordination with Nishant, Surabhi, and Piyush

### Coordination with Nishant (Flutter UI, State, Mapping, & Versioning Client)
1. **`SpatialState` & `MappingState` Multi-Floor Ownership:** Align on storing building-wide `nodes`/`edges` in `SpatialState` (and `floors` in `MappingState` / `MapDraft`) while preserving single-floor `availableNodes`/`availableEdges` compatibility for `MapViewScreen` and `CreatorEditorScreen`.
2. **`IndoorCanvas` & `MultiFloorVisualizer` Enhancements:** Coordinate adding floor-filtered rendering, `edgeIds`-based route highlighting, and active-route floor badges on `MultiFloorVisualizer` without breaking existing Creator walkthrough overlays (`creatorMappingPosition`, `creatorWalkedPath`).
3. **`SettingsScreen` & `NavigationScreen` UX:** Connect `SettingsScreen._preferAccessibleRoutes` to a shared Riverpod preference provider and agree on UI placement for accessibility, stair-avoidance, emergency-exit, and alternative-route controls.
4. **Rollback State Hygiene:** Coordinate calling `navigationProvider.notifier.clearRoute()` in `VersioningController._refreshActiveMapState` (and loading all building floors on rollback).

### Coordination with Surabhi (Semantic AI & Knowledge Graph)
1. **`NavigationRequest` Contract Alignment (`contracts/navigation-request.schema.json` & `NavigationRequestModel`):**
   - Agree on `startNodeId` nullability (`startNodeId: null` from AI vs required `String` in `NavigationRequestModel.fromJson`) and `destinationNodeId` nullability/optionality in `EMERGENCY_EXIT` / `emergencyMode: true` (Proposals 1 & 2 in `NAVIGATION_ENGINE_HANDOFF.md` Section 8).
   - Align on adding optional AI handoff fields (`intent`, `operation`, `semanticTarget`, `resolvedTarget`, `constraints`, `requiresNearest`) to `NavigationRequestModel` or a clean adapter in Flutter.
2. **Cross-Floor & `FIND_NEAREST` AI Resolution:**
   - `SemanticGraphService` currently loads static `vit_floor_1.json` and ignores `buildingId`. Coordinate switching it to the shared building-wide multi-floor graph so cross-floor queries (e.g., `"Take me to Lab 201"`) resolve `targetNodeId` on Floor 2+.
   - Coordinate how `FIND_NEAREST` interacts with Pratik's engine (either Surabhi ranks single target or passes candidate IDs / `requiresNearest` to `PathfindingService`).
3. **Android Emulator Base URL:** Coordinate fixing `HttpSlmQueryService` default `_baseUrl` (`localhostBaseUrl` → configurable / `defaultBaseUrl`) so live AI-to-navigation E2E testing works on Android emulators.

### Coordination with Piyush (PostgreSQL Persistence, Mapping API, & Versioning)
1. **New Building-Wide Graph Endpoint (`GET /api/v1/mapping/buildings/:buildingId/graph`):**
   - Agree on the endpoint path and camelCase JSON contract returning `{ building, floors, nodes, edges, semanticMetadata }` across all floors (including inter-floor edges) and add it to `docs/API_CONTRACT.md`.
2. **PostgreSQL Driver & Snake-to-Camel Mapping:**
   - Blocked until Piyush installs `pg`, implements `Database` pool, fixes `versioning.repository.js` transaction/SQL bugs, and implements real PostgreSQL CRUD in `MappingController` with camelCase field normalization.
3. **Cross-Floor Edge Persistence:**
   - Agree on how creators/backend persist inter-floor edges (whose `startNodeId` and `endNodeId` are on different `floorId`s) and guarantee `metadata.connectorType` (`'stairs'`, `'elevator'`, `'ramp'`) is preserved.
4. **Backend `/api/v1/navigation/route` Disposition:**
   - Decide with the team whether to formally document client-side Dart routing as authoritative in `docs/API_CONTRACT.md` (and deprecate/remove the stub) or implement server-side graph routing once PostgreSQL graph reads are live.
