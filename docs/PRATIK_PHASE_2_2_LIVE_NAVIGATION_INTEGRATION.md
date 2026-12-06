# MapLess AI — Pratik Phase 2.2: Live Navigation Building-Graph Integration

**Date:** 2026-12-06  
**Branch:** `main`  
**Owner:** Pratik (Spatial Intelligence & Navigation Subsystem)  
**Prerequisite Audits / Phases:**
- [PRATIK_NAVIGATION_INTEGRATION_AUDIT.md](file:///e:/College/Third%20Year/ERI/Code%20Repository/docs/PRATIK_NAVIGATION_INTEGRATION_AUDIT.md)
- [PRATIK_PHASE_2_MULTI_FLOOR_INTEGRATION.md](file:///e:/College/Third%20Year/ERI/Code%20Repository/docs/PRATIK_PHASE_2_MULTI_FLOOR_INTEGRATION.md)
- [PRATIK_PHASE_2_1_ROUTING_VERIFICATION.md](file:///e:/College/Third%20Year/ERI/Code%20Repository/docs/PRATIK_PHASE_2_1_ROUTING_VERIFICATION.md)

---

## 1. Objective & Scope

Connect the normal live application navigation flow (`NavigationScreen` and `NavigationController`) to the authoritative building-wide graph (`SpatialState.buildingGraph`) built in Phase 2, without modifying Dijkstra, A*, `PathfindingService`, `IndoorCanvas`, Nishant's sensor/PDR code, Surabhi's semantic AI pipeline, or Piyush's database layer.

---

## 2. Actual Graph Data Flow

### 2.1 Authoritative Graph Resolution (`NavigationScreen`)

`NavigationScreen` now treats `SpatialState` (`spatialStateProvider`) as the single authoritative source when a building or building-wide nodes exist in `SpatialState`, falling back to `MappingState` (`mappingProvider`) only when `SpatialState` has neither `buildingNodes`/`availableNodes` nor a `selectedBuilding`:

1. **Authoritative Source Check:**
   `final useSpatialAuthoritative = spatialState.effectiveBuildingNodes.isNotEmpty || spatialState.selectedBuilding != null;`
2. **Graph & Collection Resolution:**
   - **Building ID:** `spatialState.selectedBuilding?.id ?? mappingState.building?.id ?? 'vit-ce'`
   - **Nodes / Edges / Floors:** Resolved from `spatialState.effectiveBuildingNodes`, `spatialState.effectiveBuildingEdges`, and `spatialState.availableFloors` (falling back to `mappingState` creator/mock snapshots only when `SpatialState` is unpopulated).
   - **Pre-Built `SpatialGraph`:** `_resolveAuthoritativeGraph` returns `spatialState.buildingGraph` directly (no duplicate graph construction inside `NavigationScreen`), or `mappingState.buildingGraph` on fallback.
3. **Route Computation (`NavigationController`):**
   - `NavigationScreen` invokes `NavigationController.calculateRouteFromBuilding(...)` passing `buildingGraph: authoritativeGraph`, `buildingId`, `fallbackNodes: allNodes`, `fallbackEdges: allEdges`, `startNodeId`, and `destinationNodeId`.
   - `calculateRouteFromBuilding` executes `PathfindingService.computeRoute(resolvedGraph, NavigationRequestModel(...))` directly on `buildingGraph` when non-empty (only calling `SpatialGraph.fromNodesAndEdges` inside a guarded `try/catch` on `GraphException` if a pre-built graph is absent and fallback nodes are provided).
4. **Building / Graph Invalidation (`navigationProvider`):**
   - `navigationProvider` attaches `ref.listen<SpatialState>(spatialStateProvider, controller.handleSpatialStateChange)`.
   - When `selectedBuilding?.id` changes or `buildingGraph` changes for the active building (`state.routeBuildingId == prevBuildingId`), `handleSpatialStateChange` clears `NavigationState` (`clearRoute()`), preventing stale routes across building switches or dataset reloads.
   - Inside `NavigationScreen.build`, `ref.listen<SpatialState>(spatialStateProvider, ...)` resets `_startNodeId`, `_destNodeId`, and `_viewedFloorId` on building switches, and updates `_viewedFloorId` when `spatialState.selectedFloor` changes.
5. **Single-Floor 2D Presentation (`IndoorCanvas` Unmodified):**
   - `NavigationScreen` filters `allNodes` and `allEdges` strictly by `effectiveViewedFloorId` (`canvasNodes`, `canvasEdges`) before passing them to `IndoorCanvas`.
   - Floors are never stacked or overlapped in 2D; `visitorNodeId` and `selectedNodeId` are only passed to `IndoorCanvas` when `startNode.floorId` / `destNode.floorId` match `effectiveViewedFloorId`, while `highlightedPathNodeIds` preserves the full cross-floor `activeRoute.pathNodeIds` across floor switches.
   - Horizontal `ChoiceChip` bar (`SingleChildScrollView` + `Row`) switches `_viewedFloorId` and calls `SpatialController.selectFloor(...)` (marking floors visited by the active route with a route icon).
   - `SpatialController.selectFloor` preserves `selectedCurrentLocation` and `selectedDestination` whenever they belong to `state.effectiveBuildingNodes` (even when on another floor).

---

## 3. Files Changed

| File | Summary of Changes |
| :--- | :--- |
| [spatial_state.dart](file:///e:/College/Third%20Year/ERI/Code%20Repository/apps/mobile/lib/core/state/spatial_state.dart) | Added `FloorModel? floorById(String floorId)` on `SpatialState` and updated `SpatialController.selectFloor()` so switching floors preserves cross-floor `selectedCurrentLocation` and `selectedDestination` when those nodes exist in `state.effectiveBuildingNodes`. |
| [navigation_controller.dart](file:///e:/College/Third%20Year/ERI/Code%20Repository/apps/mobile/lib/features/navigation/state/navigation_controller.dart) | Added `routeBuildingId` to `NavigationState`; added `setStartNode`, `setDestinationNode`, `calculateRouteFromBuilding`, and `handleSpatialStateChange`; wired `ref.listen<SpatialState>(spatialStateProvider, controller.handleSpatialStateChange)` in `navigationProvider`; handled `GraphException` cleanly on fallback paths. |
| [navigation_screen.dart](file:///e:/College/Third%20Year/ERI/Code%20Repository/apps/mobile/lib/features/mapping/presentation/screens/navigation_screen.dart) | Removed duplicate in-widget `_buildSpatialGraph()`; connected dropdowns and routing to `SpatialState.buildingGraph`; labeled nodes with floor context in multi-floor buildings (`Name (Floor)`); added horizontal floor-switcher `ChoiceChip`s; filtered `IndoorCanvas` to `_viewedFloorId`; added `_RouteErrorCard` for controller errors and `!route.success` states (never showing `0.0m` / `0s`); added route floor summary (`From: ... → To: ...`) and clickable `FloorTransitionModel` `ActionChip`s (`... via Stairs/Elevator/Ramp`) inside a `CustomScrollView` bottom panel. |
| [live_navigation_integration_test.dart](file:///e:/College/Third%20Year/ERI/Code%20Repository/apps/mobile/test/features/navigation/live_navigation_integration_test.dart) | Added 7 widget & controller integration tests verifying live end-to-end single-floor, stairs, elevator, floor switching, disconnected floors, building switching, error handling, and `360x800` responsive rendering. |

---

## 4. Before / After Integration Behavior

| Behavior | Before Phase 2.2 | After Phase 2.2 |
| :--- | :--- | :--- |
| Graph Source in `NavigationScreen` | Constructed a duplicate `SpatialGraph` inside `NavigationScreen` from `mappingState.nodes` and `mappingState.edges`. | Reads `SpatialState.buildingGraph` as authoritative source (falls back to `MappingState` only when `SpatialState` has no nodes/building). |
| Multi-Floor Node Selection & Routing | Dropdowns saw only `mappingState.nodes` (typically single-floor or disconnected from `SpatialState` building selection). | Dropdowns list all building nodes across floors with floor labels; `NavigationController` routes over `SpatialState.buildingGraph`. |
| Building Switch During Active Route | `NavigationController` retained stale `currentRoute` from the previous building; dropdowns/floor state desynchronized. | `handleSpatialStateChange` clears stale route (`currentRoute: null`, `routeBuildingId: null`) and `NavigationScreen` resets node/floor selections cleanly. |
| Floor Switching While Navigating | Selecting another floor overwrote `selectedCurrentLocation` / `selectedDestination`; no floor switcher or route floor indicator in `NavigationScreen`. | `ChoiceChip` floor bar and `ActionChip` transition chips switch the viewed floor while preserving cross-floor start/destination and full `highlightedPathNodeIds`. |
| 2D Floor Rendering (`IndoorCanvas`) | Would overlap multiple floors if building-wide nodes were passed unfiltered. | `NavigationScreen` filters `canvasNodes`/`canvasEdges` strictly to `_viewedFloorId`; `IndoorCanvas` itself remained untouched. |
| Floor Transition Metadata (`floorTransitions`) | Ignored in `NavigationScreen`. | Displays `From: <Floor> → To: <Floor>` (or `Same floor`) and interactive transition chips showing `via Stairs`, `via Elevator`, or `via Ramp`. |
| Disconnected / Failed Routes | Risk of surfacing metrics like `0.0m • 0s` when `route.success == false`. | Failed `NavigationResponseModel` (`noRoute`, `startNodeNotFound`, `destinationNodeNotFound`, `invalidRequest`) and controller `errorMessage` render explicit `_RouteErrorCard` feedback with no `0.0m` / `Distance:` metrics. |

---

## 5. Verification & Actual Test Results

All three verification commands were executed from `apps/mobile` after the final edits on `main`:

| Check | Command | Outcome | Observed Result |
| :--- | :--- | :--- | :--- |
| Navigation Integration Tests (Targeted) | `flutter test test/features/navigation/live_navigation_integration_test.dart` | **Passed** | **7/7** passed (`00:02 +7: All tests passed!`). |
| Static Analysis | `flutter analyze` | **Passed** | **0 issues** (`No issues found! (ran in 3.7s)`). |
| Navigation Feature Suite | `flutter test test/features/navigation/` | **Passed** | **298/298** passed (`00:10 +298: All tests passed!`). |
| Full Application Test Suite | `flutter test` | **Passed** | **533/533** passed (`00:27 +533: All tests passed!`). |

### Covered Phase 2.2 Integration Cases ([live_navigation_integration_test.dart](file:///e:/College/Third%20Year/ERI/Code%20Repository/apps/mobile/test/features/navigation/live_navigation_integration_test.dart))
1. Same-floor route uses `SpatialState.buildingGraph` and renders a single floor on `IndoorCanvas`.
2. Cross-floor stairs route computes end-to-end (`33.0m`) and displays stairs transition metadata (`via Stairs`).
3. Cross-floor elevator route on `vit_two_floors.json` computes (`69.0m`, `lift-f2`, `via Elevator`) with empty `MappingController`, and tapping the transition chip switches canvas to Floor 2 while preserving cross-floor selections and `highlightedPathNodeIds`.
4. Disconnected floors render `'No Route Available'` (`RouteStatus.noRoute`) and never render `'Distance:'` or `'0.0m'`.
5. Switching from `vit-ce` to `bld-vit-tt-02` while navigation is active clears the stale `currentRoute` (`routeBuildingId == null`) and updates the 5 floor switcher chips (`G • Ground Floor (Lobby)` through `F5 • Level 5`).
6. `NavigationController.calculateRouteFromBuilding` handles missing endpoints (`RouteStatus.startNodeNotFound` / `RouteStatus.destinationNodeNotFound`), empty graphs, and invalid fallback edges (`GraphException` -> `'Invalid building graph: ...'`).
7. Responsive layout check confirms `NavigationScreen` with an active multi-floor route renders without overflow at `360x800`.

---

## 6. Remaining Team Dependencies & Boundaries Preserved

- **Surabhi (AI Navigation Integration — intentionally deferred):**
  `AiNavigationScreen` / AI query routing (`AiNavigationService`) was not modified in Phase 2.2 and still relies on active-floor `availableNodes` / `availableEdges` rather than `SpatialState.buildingGraph` / `effectiveBuildingNodes`. Connecting AI intent resolution to building-wide nodes and preferences is the natural next integration step with Surabhi.
- **UI & Preferences Integration (Nishant / Navigation UI):**
  `NavigationController` still submits default `NavigationPreferencesModel` when computing routes because accessibility (`accessible`, `avoidStairs`, `avoidBlockedEdges`) and emergency routing toggles have not yet been wired into `NavigationScreen` UI controls. Full 2D/AR multi-floor walkthrough handoff across floor transitions on shared presentation components (`IndoorCanvas`, `MapViewScreen`, `ArPlaceholderScreen`) remains coordinated with Nishant.
- **PostgreSQL Persistence Backend (Piyush):**
  Live runtime building selection currently loads the bundled `vit_two_floors.json` fixture (`JsonUtils.loadBuildingDatasetFromAsset()`) and built-in in-memory campus fixtures (`SpatialController`) cleanly via the `BuildingGraphAssembler` boundary; server-backed multi-floor building/connector persistence awaits Piyush's PostgreSQL API endpoints.
