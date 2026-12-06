# MapLess AI — Pratik Phase 2: Building-Wide Multi-Floor Graph Integration

**Branch:** `main`  
**Owner:** Pratik (Spatial Intelligence & Navigation)  
**Date:** 2026-12-06  
**Status:** Implemented & verified (`291/291` navigation tests passed, `526/526` full Flutter tests passed, `flutter analyze` `0` issues).

---

## 1. Files Changed

| File | Action | Purpose |
|---|---|---|
| `apps/mobile/lib/features/navigation/services/building_graph_assembler.dart` | **Created** | Building-wide multi-floor graph input models (`FloorGraphInput`, `InterFloorConnector`, `BuildingGraphInput`), assembly output (`BuildingGraphAssemblyResult`), and immutable `BuildingGraphAssembler`. |
| `apps/mobile/lib/core/utils/json_utils.dart` | **Modified** | Extended `IndoorDataset` with multi-floor `floors` parsing, `effectiveFloors`, `isMultiFloor`, `nodesForFloor`, `intraFloorEdgesForFloor`, `interFloorEdges`, and `JsonUtils.loadBuildingDatasetFromAsset` (`vit_two_floors.json`) while keeping `loadMockDatasetFromAsset` backward-compatible. |
| `apps/mobile/lib/core/state/spatial_state.dart` | **Modified** | Added building-wide `buildingNodes`, `buildingEdges`, `buildingGraph`, `graphValidation`, and explicit `dataSource` to `SpatialState`; updated `SpatialController` (`initialize`, `loadFromDataset`, `selectBuilding`, `selectFloor`, `setActiveGraph`, `setCurrentLocationById`, `setDestinationById`, `reset`) to assemble and retain building-wide multi-floor graphs across floor switches, with bidirectional intra-floor and inter-floor connector edges in built-in fallback fixtures. |
| `apps/mobile/lib/features/mapping/state/mapping_controller.dart` | **Modified** | Added `floors`, `buildingGraph`, `graphValidation`, `dataSource`, `nodesForFloor`, `edgesForFloor`, `buildSpatialGraph`, `loadBuildingDataset`, `loadDataset`, and `assembleCurrentBuildingGraph` to `MappingState` / `MappingController`; updated `loadMockDataset` and `updateMapState` to assemble building-wide graphs without mutating sources or breaking partial snapshot updates. |
| `apps/mobile/test/features/navigation/building_graph_assembler_test.dart` | **Created** | 11 comprehensive integration/unit tests covering single-floor compatibility, two-floor assembly (`vit_two_floors.json`), stairs & elevator cross-floor routing, directed/bidirectional connector semantics, invalid connector rejections, duplicate node IDs, missing/unknown floor IDs, disconnected floors, deep immutability, accessibility constraints, and `SpatialController` / `MappingController` integration. |
| `docs/PRATIK_PHASE_2_MULTI_FLOOR_INTEGRATION.md` | **Created** | Phase 2 implementation & handoff report. |

*(No pathfinding algorithms, Nishant's sensor/PDR files, Surabhi's semantic AI files, Piyush's database files, or UI/presentation screens were modified in this phase.)*

---

## 2. Graph Input Contract

Building-wide graph assembly accepts two equivalent input forms via `BuildingGraphInput` (`building_graph_assembler.dart`):

1. **Unified Building Payload (`BuildingGraphInput.fromJson` / `BuildingGraphInput.fromIndoorDataset`):**
   Matches `assets/test_data/vit_two_floors.json`, `vit_floor_1.json`, and the future building graph backend endpoint:
   ```json
   {
     "building": { "id": "vit-ce", "name": "...", "address": "...", "category": "...", "latitude": 18.4636, "longitude": 73.8682, "metadata": {} },
     "floor": { "id": "floor-1", "buildingId": "vit-ce", "floorNumber": 1, "name": "First Floor", "elevation": 4.0 },
     "floors": [
       { "id": "floor-1", "buildingId": "vit-ce", "floorNumber": 1, "name": "First Floor", "elevation": 4.0 },
       { "id": "floor-2", "buildingId": "vit-ce", "floorNumber": 2, "name": "Second Floor", "elevation": 8.0 }
     ],
     "nodes": [ ... ],
     "edges": [ ... ],
     "semanticMetadata": [ ... ]
   }
   ```
   - `floors` is optional for single-floor payloads (falls back to `[floor]`).
   - `floor` is optional for multi-floor payloads (falls back to `floors.first`).

2. **Floor-by-Floor + Connector Payload (`BuildingGraphInput.fromFloorInputs` / `BuildingGraphAssembler.assembleFromFloors`):**
   - `building`: `BuildingModel`
   - `floorGraphs`: `List<FloorGraphInput>` where each item holds `{ FloorModel floor, List<NodeModel> nodes, List<EdgeModel> edges }`
   - `interFloorEdges`: optional pre-built directed `List<EdgeModel>`
   - `connectors`: optional `List<InterFloorConnector>` declarative vertical links
   - `semanticMetadata`: optional `List<SemanticMetadataModel>`

---

## 3. Graph Assembly Design

`BuildingGraphAssembler.assemble(BuildingGraphInput input, ...)` executes a deterministic, non-mutating 5-stage pipeline:

1. **Floor Normalization & Validation:**
   - Rejects empty floor IDs (`MISSING_FLOOR_ID`), duplicate floor IDs (`DUPLICATE_FLOOR_ID`), and `floor.buildingId != building.id` (`FLOOR_BUILDING_MISMATCH` when `strictFloorValidation` is `true`).
   - Deep-clones floor metadata and sorts floors deterministically by `(floorNumber, id)` into an unmodifiable list without mutating caller inputs.
2. **Node Ingestion & Floor Verification:**
   - Rejects empty `node.floorId` (`MISSING_FLOOR_ID`) and unknown `node.floorId` not present in `floors` (`MISSING_FLOOR_ID` when `strictFloorValidation` is `true` and `floors` is non-empty).
   - Deep-clones node metadata into `Map.unmodifiable`, inserts into `SpatialGraph.addNode` (rejecting duplicates with `DUPLICATE_NODE_ID`), and indexes `nodesByFloor`.
3. **Inter-Floor Connector Expansion:**
   - Validates that every `InterFloorConnector`'s `fromNodeId` and `toNodeId` exist in the assembled node set and reside on **different** floors (`INVALID_CONNECTOR_REFERENCE`).
   - Normalizes `viaType` (`'stairs'`, `'elevator'`, `'ramp'`) via `InterFloorConnector.normalizeViaType` (throwing `UNKNOWN_FLOOR_TRANSITION_TYPE` for unknown types).
   - Expands `bidirectional: true` into paired forward (`id`) and reverse (`'${id}_rev'`) directed `EdgeModel`s, preserving all metadata and computing reverse bearing `(bearing + 180) % 360`.
4. **Edge Ingestion & Partitioning:**
   - Deep-clones edge metadata and inserts all intra-floor and inter-floor `EdgeModel`s into `SpatialGraph.addEdge` (enforcing `DUPLICATE_EDGE_ID`, `MISSING_START_NODE`, `MISSING_END_NODE`, `INVALID_DISTANCE`, and strict directed edge semantics).
   - Partitions edges into `intraFloorEdgesByFloor` and `interFloorEdges`.
5. **Graph Quality Validation:**
   - Runs `graph.validate` with `checkFloorTransitions: true` and `strictFloorTransitions: strictConnectorValidation`.
   - Throws `GraphException(code: 'GRAPH_VALIDATION_FAILED')` when `validate == true` and structural errors exist (e.g., `ERR_MALFORMED_FLOOR_CONNECTOR`).
   - Disconnected floors produce advisory `WARN_DISCONNECTED_COMPONENTS` (`isValid` remains `true`; cross-floor routing returns `RouteStatus.noRoute`).

### State & Data-Source Boundary
- **Explicit data-source tracking:** Both `SpatialState.dataSource` and `MappingState.dataSource` explicitly record the origin (`'bundled_fixture:assets/test_data/vit_two_floors.json'`, `'in_memory_fixture:bld-vit-cc-01'`, `'explicit_state'`, or `'uninitialized'`). No fake backend responses are introduced.
- **View vs. Routing Separation in `SpatialController`:** `availableNodes` and `availableEdges` continue to hold the **active floor** (`selectedFloor`) so existing single-floor UI widgets (`MapViewScreen`, `VisitorScreen`) remain backward-compatible, while `buildingNodes`, `buildingEdges`, `buildingGraph`, and `buildSpatialGraph()` hold the complete building-wide multi-floor graph across floor switches.
- **Safe Partial Snapshot Handling:** `SpatialController.setActiveGraph` and `MappingController.updateMapState` safely handle partial test/rollback snapshots (setting `buildingGraph: null` if a partial snapshot omits an edge endpoint rather than crashing rollback state refresh).

---

## 4. Connector Representation

Vertical connectors are represented in two compatible ways:

1. **Contract `EdgeModel` (used in `vit_two_floors.json` & backend snapshots):**
   - `startNodeId` and `endNodeId` reference nodes on different `floorId`s.
   - `metadata['connectorType']` or `metadata['viaType']` (and/or endpoint `NodeModel.category`) specifies `'elevator'` (or `'lift'`), `'stairs'` (or `'staircase'`), or `'ramp'`.
   - `accessible`: `true` for elevators/ramps, `false` for stairs.
   - Directed pairs represent two-way vertical shafts (`edge-lift1-lift2` and `edge-lift2-lift1`).
2. **Declarative `InterFloorConnector` (used when assembling separate floor graphs):**
   - Fields: `id`, `fromNodeId`, `toNodeId`, `distance`, `bearing`, `viaType`, `accessible` (defaults to `viaType != 'stairs'`), `blocked`, `bidirectional` (default `true`), `metadata`.
   - Expands to contract-compliant `EdgeModel`s with `metadata['connectorType']` guaranteed and caller metadata deep-cloned.

---

## 5. Tests and Actual Results

All commands were executed in `apps/mobile/` after the final edit:

| Command | Exit Code | Result |
|---|---|---|
| `flutter analyze` | `0` | **0 issues** (`No issues found! (ran in 6.8s)`) |
| `flutter test test/features/navigation/` | `0` | **291 / 291 passed** (`00:10 +291: All tests passed!`) — includes all 280 existing engine/benchmark tests + 11 new tests in `building_graph_assembler_test.dart`. |
| `flutter test` | `0` | **526 / 526 passed** (`00:31 +526: All tests passed!`) |

### New Test Coverage (`building_graph_assembler_test.dart`)
1. Single-floor graph compatibility (`vit_floor_1.json`).
2. Two-floor graph assembly (`vit_two_floors.json`: 2 floors, 8 nodes, 16 edges, 4 inter-floor connectors).
3. Cross-floor route through stairs (`Dijkstra` & `A*`, `FloorTransitionModel.viaType == 'stairs'`).
4. Cross-floor route through elevator & directed one-way connector semantics (`up-only` succeeds forward and returns `RouteStatus.noRoute` in reverse).
5. Invalid connector references (nonexistent node -> `INVALID_CONNECTOR_REFERENCE`, same-floor connector -> `INVALID_CONNECTOR_REFERENCE`, unknown `viaType` -> `UNKNOWN_FLOOR_TRANSITION_TYPE`, raw cross-floor edge without metadata -> `GRAPH_VALIDATION_FAILED`, dangling edge endpoint -> `MISSING_END_NODE`).
6. Duplicate node IDs across floors (`DUPLICATE_NODE_ID`).
7. Missing and unknown `floorId`s (`MISSING_FLOOR_ID`).
8. Disconnected floors (`WARN_DISCONNECTED_COMPONENTS`, same-floor route succeeds, cross-floor returns `RouteStatus.noRoute`).
9. Deep graph immutability (mutating source `floors`, `nodes`, `edges`, `connectors`, and nested `metadata` leaves assembled graph untouched; output collections are unmodifiable).
10. Existing accessibility constraints (`accessible: true`, `avoidStairs: true`, blocked elevator -> `RouteStatus.noRoute`) enforced on assembled multi-floor graph.
11. `SpatialController` (3-floor `bld-vit-cc-01` fallback + `selectFloor` preservation + `loadFromDataset`) & `MappingController` (`loadDataset` + `buildSpatialGraph`) end-to-end multi-floor routing.

---

## 6. Backend Dependencies for Piyush

To replace the bundled fixture/in-memory boundary (`dataSource: bundled_fixture:...`) with live PostgreSQL persistence:
1. Implement real `pg.Pool` in `backend/src/config/database.js` and apply `001_initial_schema.sql` + `002_versioning_audit_and_indexes.sql`.
2. Provide a building-wide graph read endpoint (e.g., `GET /api/v1/mapping/buildings/:buildingId/graph`) returning `{ building, floors, nodes, edges, semanticMetadata }` in **camelCase** matching `contracts/*.schema.json` (which feeds directly into `BuildingGraphInput.fromJson`).
3. Ensure cross-floor edges (`startNodeId` and `endNodeId` on different floors) can be created and persisted with `metadata.connectorType` (`'stairs'`, `'elevator'`, `'ramp'`).

---

## 7. UI Dependencies for Nishant (Out of Scope for Phase 2)

1. **`NavigationScreen` (`navigation_screen.dart`):** Currently calls `_buildSpatialGraph()` using `mappingState.nodes`/`edges` without `spatialState` fallback, and does not yet render floor transitions (`FloorTransitionModel`), floor-by-floor `IndoorCanvas` filtering, floor switcher during cross-floor navigation, `noRoute` error banners, or accessibility/emergency/alternative-route controls.
2. **`BuildingOverviewScreen` (`building_overview_screen.dart`):** Currently passes `spatialState.availableNodes` (active floor only) to `MultiFloorVisualizer.allNodes`; switching to `spatialState.effectiveBuildingNodes` will populate elevator/stair/exit counts across all floor cards.
3. **`VersioningController._refreshActiveMapState` (`versioning_controller.dart`):** Should pass `floors` (when present in snapshot) to `spatialStateProvider.notifier.setActiveGraph` / `mappingProvider.notifier.updateMapState`, and clear `navigationProvider` on rollback.

---

## 8. Remaining Limitations

1. **No Live Backend Graph Fetch Yet:** Building-wide graph loading uses bundled `assets/test_data/vit_two_floors.json` (or `SpatialController`'s in-memory multi-floor fallback in non-asset environments) until Piyush's PostgreSQL mapping API is implemented.
2. **Presentation, Accessibility UI, & AI Handoff Unchanged (Planned Next Phases):** `NavigationController`, `NavigationScreen`, `IndoorCanvas`, `SettingsScreen`, and `AiChatScreen` were intentionally left untouched in Phase 2 per scope boundaries.
3. **`MapDraft` Single-Floor Creator Scope:** `MapDraft` (`map_draft_model.dart`) still models one `FloorModel` per draft; multi-floor creator authoring and inter-floor edge creation UI remain future work with Nishant.
