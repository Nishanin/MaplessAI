# MapLess AI — Complete Team Integration Audit & Remaining Work Handover

**Project:** MapLess AI — Crowdsourced AI Platform for Indoor Mapping and Navigation Without Blueprints  
**Audited & Integrated Branch:** `main` (merged from `feature/nishant-mapping-ui` and `origin/main` PR #5)  
**Finalization Date:** 2026-12-06  
**Status:** Merged to `main` (Backend: 265/265 Jest tests passing; Mobile: 515/515 Flutter tests passing, `flutter analyze` 0 issues)

---

## Git & Repository State Baseline

- **Active Branch for Continuation:** `main` (`6be2fd3` — `Merge branch 'feature/nishant-mapping-ui'`)
- **Feature Branch State:** `feature/nishant-mapping-ui` (`24bb717` — synced with `origin/main` and pushed; `2096f2d` finalized sensor diagnostics and mapping integration)
- **Integrated `main` Commits (Pratik PR #5 `ef9dca6`):**
  - `747ff42` `feat(navigation): add accessibility-aware routing` (`TraversalPolicy`)
  - `775bfa9` `feat(navigation): add emergency exit routing`
  - `1b00e7c` `feat(navigation): add alternative route generation` (`YenAlgorithmEngine`, `AlternativeRoutesResult`)
  - `e35ec93` `feat(navigation): add graph quality diagnostics` (`GraphDiagnostic`)
  - `8760da2` `test(navigation): add engine integration coverage`
  - `956c943` `test(navigation): add performance and scalability benchmarks`
  - `86a9f2b` `docs(navigation): add integration handoff` (`docs/NAVIGATION_ENGINE_HANDOFF.md`)
- **Note on Engine vs. UI Status:** Following the merge of PR #5 (`ef9dca6`), Pratik's navigation **engine** now includes accessibility-aware routing, emergency exit routing, alternative routes, and graph diagnostics (raising Flutter test coverage from 394 to **515 passing tests**). However, the **UI/controller wiring** (`NavigationController`, `SpatialController`, `NavigationScreen`) still needs to expose these preferences and multi-floor graphs.

---

## Classification Key

- **A. Integrated and verified:** Complete integration path inspected and successfully executed.
- **B. Integrated but not E2E verified:** Required code connections exist, but complete live E2E execution has not been demonstrated.
- **C. Partially integrated:** Some components are connected, but important steps are missing.
- **D. Implemented but disconnected:** Implementation exists but is not called or connected to the application workflow.
- **E. Mock/stub only:** Apparent functionality depends on mock data, placeholders, or stub endpoints.
- **F. Missing:** Functionality or required integration is absent.
- **G. Blocked / pending physical validation:** Cannot be conclusively verified without hardware, credentials, or environment setup.

---

## Part 1 — Executive Summary

### Current Integration Status
All four team members' codebases are present on `feature/nishant-mapping-ui` and pass isolated unit/widget test suites (**265 backend Jest tests** across 15 suites; **394 Flutter tests** with `0` analyzer issues). However, **end-to-end full-stack integration is incomplete**. The system currently operates primarily as a **client-heavy prototype with in-memory/hardcoded backend data** rather than a persistent, authenticated multi-user platform.

### What Is Working
- **Client-side Same-Floor Pathfinding (Pratik):** `DijkstraEngine` and `AStarEngine` are genuinely implemented in Dart with binary min-heaps, deterministic tie-breaking, and `TurnInstructionGenerator` turn-by-turn instructions.
- **Sensor Engine & Creator Walkthrough (Nishant):** `RealSensorDataSource` (`sensors_plus` + `pedometer`), gravity-aligned yaw projection, stationary zero-rate gyro bias calibration/deadband, magnetic interference decoupling, batch step interpolation, `WalkthroughController`, `CreatorEditorScreen`, and `SensorDiagnosticsScreen` (with CSV export) are implemented and wired together.
- **AI Intent/Contract Pipeline (Surabhi):** Flutter `AiChatScreen` -> `HttpSlmQueryService` -> `POST /api/v1/ai/query` -> `QueryExtractorService` -> `GraphQueryGeneratorService` -> `SemanticGraphService` -> contract validation -> `AiResponseModel` -> `NavigationScreen` handoff works structurally for single-floor active nodes.
- **Versioning Diff & Snapshot Logic (Piyush):** `VersioningService` and `VersioningRepository` implement snapshot creation, structural diffing (`computeSnapshotDiff`), and rollback logic in memory, and Flutter `VersionHistoryScreen` + `VersionDiffDialog` + `VersioningController` refresh `SpatialState` and `MappingState` on rollback.

### What Is Incomplete
- **Authentication:** 100% client-side mock (`AuthController`); zero backend auth endpoints, zero JWT/session validation, zero `users` DB table, and self-service role escalation in `ProfileScreen`.
- **PostgreSQL Persistence:** `pg` is not installed in `backend/package.json`; `backend/src/config/database.js` is a stub returning `{ rows: [], rowCount: 0 }`; all backend versioning state lives in JS memory (`_inMemoryVersions`), and mapping endpoints (`MappingController`) are hardcoded placeholders.
- **Creator Publishing Default:** `creatorUseMockProvider` defaults to `true` in `creator_controller.dart`, and `ApiCreatorMappingRepository` only calls the backend on `publishMap()`, storing drafts in memory.
- **Live Multi-Floor Routing UI:** Algorithm supports cross-floor edges, but `SpatialController` only loads single-floor graphs with no inter-floor edges, and `NavigationScreen` / `IndoorCanvas` / `MultiFloorVisualizer` do not render cross-floor routes.
- **AI Base URL & Dynamic Graph:** `HttpSlmQueryService` defaults to `localhost:3000` (fails on Android Emulator without `10.0.2.2`), and backend `SemanticGraphService` reads static `test_data/vit_floor_1.json` instead of live DB/mapping data.

### Major Blockers
1. **No PostgreSQL driver or live DB wiring** (`backend/src/config/database.js` stub + `pg` missing) blocks all durable persistence across restarts.
2. **No backend authentication or route protection** blocks secure creator-only publishing, versioning, and audit trails.
3. **Hardcoded/disconnected data sources** (`MappingController` stub, `SemanticGraphService` static JSON, `creatorUseMockProvider = true`, `navigation.controller.js` stub) prevent the modules from sharing one live building graph.
4. **Physical hardware walkthroughs** have not yet been executed on Android or iOS devices.

### Overall Project Readiness
**Not production-ready / Not E2E complete.** Suitable for controlled single-floor local demos using mock/in-memory state, but requires P0/P1 backend persistence, auth, and cross-module graph wiring before full-stack completion.

---

## Part 2 — Team Contribution Matrix

| Module | Owner | Implementation Status | Integration Status | Verification Status | Remaining Work |
|---|---|---|---|---|---|
| **Authentication** | Nishant (UI/client mock); Backend owner unassigned | Client UI + in-memory mock (`AuthController`); Backend missing | **E. Mock/stub only** (client) / **F. Missing** (backend) | Unit/widget tests only; no real auth tests | Build backend `/api/v1/auth/*`, `users` table, JWT/bcrypt, middleware, Flutter token storage & `Authorization` header |
| **AI Chatbot & SLM** | Surabhi | Rule-based `QueryExtractorService` (`MockSlmProvider`), optional `LocalSlmProvider` (Ollama), `HttpSlmQueryService` | **C. Partially integrated** (calls backend on localhost, but `localhost` fails on emulator; static JSON) | Backend Jest tests + Flutter widget/unit tests | Fix Android emulator base URL (`defaultBaseUrl`), support `FIND_NEAREST` spatial ranking, connect live SLM if required |
| **Semantic Knowledge Graph** | Surabhi | Implemented in `semantic_graph.service.js` & Dart `SemanticKnowledgeGraph` | **C. Partially integrated** (backend reads static `vit_floor_1.json`, ignores `buildingId`) | Backend Jest tests | Sync `SemanticGraphService` with PostgreSQL/mapping graph instead of static JSON; filter by `buildingId` |
| **Routing & Pathfinding (Same-Floor)** | Pratik | `DijkstraEngine`, `AStarEngine`, `PathfindingService`, `TurnInstructionGenerator` | **B. Integrated but not E2E verified** (100% client-side; backend `/route` is a stub) | Flutter unit tests | Surface `routeStatus` / `noRoute` errors in `NavigationScreen`; wire `preferences` (`accessible`, `avoidStairs`) |
| **Routing & Pathfinding (Multi-Floor)** | Pratik (engine) / Nishant (UI) | Engine supports cross-floor edges & `FloorTransitionModel`; UI/state does not | **C. Partially integrated** (engine ready, UI/state single-floor only) | Unit tests for engine only | Load full multi-floor graph + inter-floor edges in `SpatialController`; render floor transitions in `NavigationScreen`/`IndoorCanvas` |
| **Versioning** | Piyush | `VersioningController`, `VersioningService`, `VersionDiffDialog`, backend versioning routes | **C. Partially integrated** (works in-memory; `NavigationController` not refreshed on rollback) | Backend Jest + Flutter widget tests | Fix Postgres SQL bugs & mutex leak in `versioning.repository.js`; clear/refresh `NavigationController` on rollback |
| **PostgreSQL Persistence** | Piyush | SQL schemas (`001`, `002`) written; `Database` class is a stub; `pg` not installed | **E. Mock/stub only** (falls back to `_inMemoryVersions`) | Schema/repo tests run against in-memory fallback | Install `pg`, implement `Database` pool, wire `MappingController` & `VersioningRepository` to live Postgres |
| **Sensor Engine** | Nishant | `RealSensorDataSource`, `SensorService`, `SensorMath`, `SensorDiagnosticsScreen` | **G. Blocked / pending physical validation** (code integrated, real hardware unmeasured) | 52 sensor unit tests + 9 diagnostics widget tests (simulated) | Execute 7 physical Android walkthrough scenarios & iOS checklist; log ground-truth CSV |
| **Creator Mapping** | Nishant | `CreatorMappingScreen`, `CreatorEditorScreen`, `CreatorPublishScreen`, `WalkthroughController` | **C. Partially integrated** (`creatorUseMockProvider` defaults to `true`; drafts in memory; `MappingController` stub) | Flutter widget/unit tests | Default `creatorUseMockProvider` to `false` once backend mapping persistence is live; persist drafts/nodes/edges to backend |

---

## Part 3 — Detailed Technical Audit

### 1. Authentication (Owner: Client mock by Nishant; Backend Auth Unassigned)
- **Implemented Components:**
  - `LoginScreen` (`apps/mobile/lib/features/mapping/presentation/screens/login_screen.dart:34-45`), `RegisterScreen` (`register_screen.dart:36-49, 179-198`), `ProfileScreen` (`profile_screen.dart:30-33, 119-136`), `SplashScreen` (`splash_screen.dart:31-44`), `AuthController` (`apps/mobile/lib/core/state/auth_state.dart:46-216`).
- **Real API Connectivity:** **None.** `AuthController.login` and `AuthController.register` use `Future.delayed(400ms)`. Any email (except containing `'fail'`) + password `>= 6` chars succeeds. `RegisterScreen` lets users self-select `UserRole.creator` or `UserRole.visitor`. `ApiClient` (`apps/mobile/lib/core/networking/api_client.dart:16-50`) sends no `Authorization` header. `ApiEndpoints` (`api_endpoints.dart`) has no auth routes.
- **Database Persistence:** **Missing.** `backend/sql/001_initial_schema.sql` has no `users`, `roles`, or `sessions` tables. `map_versions.created_by` / `published_by` are unvalidated `VARCHAR(128)` strings.
- **Protected Route Coverage:** **None on backend.** `backend/src/app.js:29-32` mounts all routers with zero auth middleware. On mobile, `AppRouter.generateRoute` (`app_router.dart:64-193`) has no route guards; `CreatorMappingScreen` (`creator_mapping_screen.dart:28-59`) only blocks `UserRole.visitor` when `user != null` (unauthenticated `user == null` bypasses the guard), and `ProfileScreen` (`profile_screen.dart:119-136`) exposes `switchRole` allowing anyone to escalate to `UserRole.creator`.
- **Classification:** **E. Mock/stub only** (Mobile) / **F. Missing** (Backend).

### 2. AI Chatbot, SLM and Semantic Knowledge Graph (Owner: Surabhi)
- **Implemented Components:**
  - Mobile: `AiChatScreen` (`apps/mobile/lib/features/mapping/presentation/screens/ai_chat_screen.dart`), `AiController` (`apps/mobile/lib/features/ai/state/ai_controller.dart`), `HttpSlmQueryService` (`http_slm_query_service.dart`), `SlmQueryService` (`slm_query_service.dart`), `SemanticKnowledgeGraph` (`semantic_knowledge_graph.dart`).
  - Backend: `ai.controller.js`, `ai.router.js`, `slm_provider.js`, `mock_slm_provider.js`, `local_slm_provider.js`, `query_extractor.service.js`, `graph_query_generator.service.js`, `semantic_graph.service.js`, `navigation_request.service.js`.
- **Real API Connectivity & Base URL Issue:** `aiUseMockProvider` defaults to `false` (`ai_controller.dart:117`), so `AiChatScreen` uses `HttpSlmQueryService` (`POST /api/v1/ai/query`). However, `HttpSlmQueryService` defaults `_baseUrl` to `ApiConstants.localhostBaseUrl` (`http://localhost:3000`, `api_constants.dart:5`) instead of `defaultBaseUrl` (`http://10.0.2.2:3000`), which breaks Android Emulator connectivity.
- **SLM Reality:** `slm_provider.js:294-314` defaults `SLM_PROVIDER` to `'deterministic'`, returning `MockSlmProvider.getInstance()` (`mock_slm_provider.js:36-69`), which delegates to regex/keyword rules in `QueryExtractorService` (`query_extractor.service.js:47-458`). `LocalSlmProvider` (Ollama `llama3.2` at `http://localhost:11434`) is only active if `SLM_PROVIDER=local`.
- **Graph Data Source:** `SemanticGraphService` (`semantic_graph.service.js:18-21, 74-81, 462`) loads static `test_data/vit_floor_1.json` via `fs.readFileSync` at startup, ignoring live mapping/DB state and ignoring `req.body.buildingId` during candidate resolution (`ai.controller.js:154`).
- **Query Handling & Handoff:**
  - `"Where is the computer laboratory?"` / `"How do I reach the library?"` -> Resolves if matching node exists in `vit_floor_1.json` and active floor; `AiChatScreen._handleNavigateToDestination` (`ai_chat_screen.dart:58-101`) sets destination in `NavigationController` & `SpatialController` and pushes `AppRouter.navigation`.
  - `"Find the nearest washroom."` -> `SemanticGraphService` does not compute spatial distance; if >1 washroom exists, `matchCount > 1` triggers `ambiguous` -> `FALLBACK` (`ai.controller.js:198-206`).
  - `"Take me to the second-floor seminar hall."` -> `vit_floor_1.json` only has Floor 1, and `AiChatScreen` rejects targets not on the active floor (`"Target node ... not on active floor."`, `ai_chat_screen.dart:312`).
- **Classification:** **C. Partially integrated**.

### 3. Routing and Pathfinding (Owner: Pratik)
- **Implemented Components:**
  - `SpatialGraph` (`apps/mobile/lib/features/navigation/domain/spatial_graph.dart`), `DijkstraEngine` (`dijkstra_engine.dart`), `AStarEngine` (`astar_engine.dart`), `PathfindingService` (`pathfinding_service.dart`), `TurnInstructionGenerator` (`turn_instruction_generator.dart`), `NavigationController` (`navigation_controller.dart`).
- **Algorithm Verification:**
  - Both `DijkstraEngine` and `AStarEngine` are genuinely implemented with binary min-heaps and `edge.distance` weights. `NavigationController.calculateRoute` (`navigation_controller.dart:54-73`) calls `PathfindingService.computeRoute` without specifying `algorithm`, so **Dijkstra** is always used in the app.
  - `AStarEngine._isHeuristicAdmissible` (`astar_engine.dart:273-289`) falls back to `h(n)=0` if any edge violates 2D Euclidean admissibility.
  - **Missing Preference Filtering:** `NavigationPreferencesModel` defines `accessible`, `avoidStairs`, `emergencyMode`, but `PathfindingService.computeRoute` (`pathfinding_service.dart:121, 135`) only forwards `avoidBlockedEdges`. `accessible` and `avoidStairs` are ignored.
- **Client vs. Backend:** Routing runs **100% on the Flutter client**. Backend `POST /api/v1/navigation/route` (`backend/src/features/navigation/navigation.controller.js:8-48`) is a **hardcoded stub** returning `pathNodeIds: [startNodeId, destinationNodeId]`, `totalDistance: 15.0`, `floorTransitions: []`.
- **Multi-Floor Gap:** `PathfindingService._buildFloorTransitions` and `TurnInstructionGenerator` support cross-floor edges at the Dart service level, **but** `SpatialController` (`spatial_state.dart:122-409, 518-552`) only loads single-floor nodes/edges with no inter-floor edges, `NavigationScreen` (`navigation_screen.dart:36-46, 157-199`) has no floor switcher or transition display (and does not display an error banner when `currentRoute.success == false`), and `MultiFloorVisualizer` (`multi_floor_visualizer.dart`) is a static floor-plate summary card with no route awareness.
- **Classification:** Same-floor: **B. Integrated but not E2E verified**; Multi-floor: **C. Partially integrated**; Backend endpoint: **E. Mock/stub only**.

### 4. Versioning and PostgreSQL Persistence (Owner: Piyush)
- **PostgreSQL Reality:** **Not installed or connected.** `pg` is absent from `backend/package.json:12-18`. `backend/src/config/database.js:8-34` is a stub (`query()` returns `{ rows: [], rowCount: 0 }`, `this.pool` is `undefined`). `VersioningRepository.isLivePostgres()` (`versioning.repository.js:35-41`) always evaluates to `false`, forcing all calls into `_inMemoryVersions` and `_inMemoryCurrentMap`. Restarting the backend wipes all versions and map changes.
- **Mapping Backend Stubs:** `MappingController` (`backend/src/features/mapping/mapping.controller.js:7-82`) returns hardcoded `vit-ce` in `getBuildings`, empty `nodes: [], edges: []` in `getFloorGraph`, and echoes `req.body` in `createNode`/`createEdge` without persisting.
- **SQL & Transaction Bugs Found in `versioning.repository.js` / `versioning.service.js`:**
  1. `beginTransaction` (`versioning.repository.js:50-85`) acquires `_buildingMutex` before `pool.connect()` and fails to release mutex/client if `connect()` or `ROLLBACK` throws (deadlock risk).
  2. `insertVersion` (`versioning.repository.js:152`) references undeclared `versionTag` instead of `versionData.versionTag` (`ReferenceError` if Postgres is enabled).
  3. `createVersion` (`versioning.service.js:50`) and `rollbackVersion` (`versioning.service.js:156`) perform reads outside the transaction (`tx` omitted).
  4. `restoreActiveMapState` (`versioning.repository.js:384-433`) deletes `semantic_metadata` only for `building` and `floor`, not `node`/`edge`, risking unique constraint violations on `uq_entity_metadata`.
- **Flutter Rollback Refresh:** `VersioningController.rollback` (`versioning_controller.dart:88-185`) refreshes `spatialStateProvider` and `mappingProvider`, **but does NOT clear or refresh `navigationProvider`**, leaving stale routes referencing deleted nodes. Also `VersioningService` (`versioning_service.dart:41-175`) silently swallows network errors and returns mock data (`rollbackVersion` returns `true` on catch at line 173).
- **Classification:** Versioning: **C. Partially integrated**; PostgreSQL Persistence: **E. Mock/stub only**.

### 5. Sensor Engine and Creator Mapping (Owner: Nishant)
- **Real vs. Fake Sources:** `sensorServiceProvider` (`sensor_provider.dart:9-16`) injects `RealSensorDataSource` (`sensors_plus` + `pedometer` + `permission_handler`) in production; `FakeSensorDataSource` is isolated to tests.
- **Sensor-Fusion Hardening:** `SensorService` + `SensorMath` implement gravity-aligned yaw (`calculateGravityAlignedYawRate`), stationary zero-bias calibration + deadband (`calibrate()`, `_handleGyroscope`), magnetic reliability filtering (`evaluateMagneticReliability`, 20–70 μT), and pedometer batch heading interpolation + counter-reset recovery (`_handleHardwareStepCount`).
- **Creator Mapping Integration:** `WalkthroughController` (`walkthrough_controller.dart:40-69, 124-150`) streams live `(x, y)` coordinates to `CreatorEditorScreen` (`creator_editor_screen.dart:36-61`), populates `NodeFormDialog` with sensor coordinates, and generates `CandidateConnection` banners. Manual node/edge authoring remains functional when sensors are unavailable or denied.
- **Permissions & Platform:** Android `ACTIVITY_RECOGNITION` (`AndroidManifest.xml:2`) and iOS `NSMotionUsageDescription` (`Info.plist:41-42`) are configured.
- **Gap:** `creatorUseMockProvider` defaults to `true` (`creator_controller.dart:635`), so creator projects/drafts/publishing use `MockCreatorMappingRepository` unless toggled on `CreatorPublishScreen` (`creator_publish_screen.dart:327-332`). `ApiCreatorMappingRepository` (`api_creator_mapping_repository.dart:28-60`) only hits the backend on `publishMap()`, keeping drafts in memory. **Physical PDR accuracy on real Android/iOS hardware remains unmeasured.**
- **Classification:** Sensor Engine: **G. Blocked / pending physical validation**; Creator Mapping: **C. Partially integrated**.

---

## Part 4 — Cross-Module E2E Results

| Scenario | Classification | Execution Status & Failure Point | Evidence |
|---|---|---|---|
| **E2E Scenario A: Auth to Mapping** | **Not integrated / Mocked** | Auth is client-only mock (`AuthController`); `creatorUseMockProvider` defaults to `true`; backend `MappingController` does not persist nodes/edges; restarting backend loses published snapshots. | `auth_state.dart:86-188`, `creator_controller.dart:635`, `mapping.controller.js:24-81` |
| **E2E Scenario B: AI to Navigation** | **Partially verified** | Works only on single-floor active nodes when backend runs on `localhost` (Android emulator fails due to `localhostBaseUrl`). Backend AI reads static `vit_floor_1.json` instead of live DB/mapping graph. Multi-match `"nearest"` queries fall back to `FALLBACK`. | `http_slm_query_service.dart:29`, `semantic_graph.service.js:18-21`, `ai_chat_screen.dart:58-101` |
| **E2E Scenario C: Multi-Floor Navigation** | **Not integrated** | Engine supports cross-floor edges, but `SpatialController` only loads single-floor graphs with no inter-floor edges, and `NavigationScreen`/`IndoorCanvas` cannot render multi-floor transitions. | `spatial_state.dart:122-409`, `navigation_screen.dart:36-46, 157-199`, `multi_floor_visualizer.dart` |
| **E2E Scenario D: Version Rollback** | **Partially verified** | Rollback updates in-memory backend state and refreshes Flutter `SpatialState` and `MappingState`, but **not** persisted to PostgreSQL (lost on restart) and **does not** reset `NavigationController`. | `versioning.repository.js:35-41`, `versioning_controller.dart:138-185`, `navigation_controller.dart` |
| **E2E Scenario E: Sensor-to-Published-Map** | **Requires physical testing / Partially verified** | Sensor -> `WalkthroughController` -> `CreatorEditorScreen` node/edge placement works in simulated tests; physical Android/iOS walkthrough accuracy is unmeasured; publishing to durable DB is blocked by in-memory backend. | `sensor_engine_test.dart`, `pdr_validation_test.dart`, `database.js:8-34` |

---

## Part 5 — API Integration Matrix

| Method | Route | Owner | Frontend Caller | Backend Controller | Auth | Req / Res Schema | DB Interaction | Error Handling | Tests | Status |
|---|---|---|---|---|---|---|---|---|---|---|
| `GET` | `/health` | Platform | `ApiEndpoints.health` (unused in UI) | `app.js:21-26` | None | None / `{service, status}` | None | Express default | `health.test.js` | **B** |
| `GET` | `/api/v1/mapping/buildings` | Nishant | `ApiEndpoints.buildings` (unused) | `mapping.controller.js:8-22` | None | None / Array | Hardcoded `vit-ce` | `next(err)` | Backend test | **E** |
| `GET` | `/api/v1/mapping/buildings/:buildingId/floors/:floorId/graph` | Nishant | `ApiEndpoints.floorGraph` (unused) | `mapping.controller.js:24-37` | None | None / Empty stub | None (returns `[]`) | `next(err)` | Backend test | **E** |
| `POST` | `/api/v1/mapping/buildings/:buildingId/floors/:floorId/nodes` | Nishant | **Missing** | `mapping.controller.js:39-59` | None | `node` schema / Echoes body | None (no persist) | `validateContract` -> 400 | Contract test | **E / F** |
| `POST` | `/api/v1/mapping/buildings/:buildingId/floors/:floorId/edges` | Nishant | **Missing** | `mapping.controller.js:61-81` | None | `edge` schema / Echoes body | None (no persist) | `validateContract` -> 400 | Contract test | **E / F** |
| `POST` | `/api/v1/navigation/route` | Pratik | `ApiEndpoints.computeRoute` (**unused**, client routes locally) | `navigation.controller.js:8-48` | None | `navigation-request` / Stub | None (hardcoded 15m) | `validateContract` -> 400 | `navigation_request.test.js` | **E** |
| `POST` | `/api/v1/ai/query` | Surabhi | `HttpSlmQueryService.processQuery` (`localhost` default) | `ai.controller.js` | None | `ai-query` / `ai-response` | Static `vit_floor_1.json` | Fallback payload + 400/500 | AI Jest + Flutter tests | **C** |
| `POST` | `/api/v1/versioning/buildings/:buildingId/snapshots` (and `/versions`) | Piyush | `ApiCreatorMappingRepository.publishMap`, `VersioningService.createVersion` | `versioning.controller.js` | None | Snapshot JSON | In-memory fallback | `VersioningService` swallows errors | `versioning.test.js` | **C** |
| `GET` | `/api/v1/versioning/buildings/:buildingId/history` (and `/versions`) | Piyush | `VersioningService.getVersionHistory` | `versioning.controller.js` | None | History array | In-memory fallback | Returns mock fallback on error | `versioning.test.js` + Flutter | **C** |
| `POST`/`GET` | `/api/v1/versioning/buildings/:buildingId/compare` (and `/versions/diff`) | Piyush | `VersioningService.compareVersions` | `versioning.controller.js` | None | Diff summary | In-memory fallback | Returns empty diff on error | `versioning.test.js` + Flutter | **C** |
| `POST` | `/api/v1/versioning/buildings/:buildingId/rollback` | Piyush | `VersioningService.executeRollback` | `versioning.controller.js` | None | `{targetVersionId, restoredBy}` | In-memory fallback | `executeRollback` throws; `rollbackVersion` returns `true` | `versioning.test.js` + Flutter | **C** |
| `POST` | `/api/v1/auth/*` (login, register, logout, me) | Unassigned | **Missing** (`AuthController` is local mock) | **Missing** | N/A | **Missing** | **Missing** (`users` table absent) | N/A | None | **F** |

---

## Part 6 — Database and Persistence Findings

1. **PostgreSQL Driver & Pool Missing:** `backend/package.json` does not include `pg`. `backend/src/config/database.js` is a non-functional stub (`query()` returns `{ rows: [], rowCount: 0 }`).
2. **Schema Exists Only as Unexecuted SQL:** `backend/sql/001_initial_schema.sql` and `002_versioning_audit_and_indexes.sql` define `buildings`, `floors`, `nodes`, `edges`, `semantic_metadata`, and `map_versions`, but no migration runner or DB seed script executes them, and there is no `users` table.
3. **Zero Durability Across Restarts:** All versioning snapshots and rollbacks reside in `VersioningRepository._inMemoryVersions` / `_inMemoryCurrentMap`; all mapping endpoints (`MappingController`) do not store anything at all.
4. **Concurrency & Transaction Defects in `versioning.repository.js`:** Mutex leak on `pool.connect()`/`ROLLBACK` error, `ReferenceError` on `versionTag` in `insertVersion` (line 152), non-transactional reads in `createVersion`/`rollbackVersion`, and incomplete `semantic_metadata` cleanup in `restoreActiveMapState` (line 386).

---

## Part 7 — Security and Dependency Findings

### 1. Backend `npm audit` Summary (24 vulnerabilities: 20 moderate, 2 high, 2 critical)

| Package | Version | Severity | Direct / Transitive Path | Scope | Reachable in App? | Safe Remediation |
|---|---|---|---|---|---|---|
| `proxy-addr` | `2.0.7` | **Critical** | `express@4.22.2 -> proxy-addr@2.0.7` | **Prod** | Yes (if `trust proxy` enabled) | `npm audit fix` (updates within Express 4.x) |
| `cross-spawn` | `7.0.6` | **Critical** | `jest@29.7.0 -> @jest/core -> jest-changed-files -> execa -> cross-spawn` | Dev | No (test runner only) | `npm audit fix` |
| `body-parser` | `1.20.6` | **High** | `express@4.22.2 -> body-parser@1.20.6` | **Prod** | Yes (Express JSON body parsing) | `npm audit fix` |
| `brace-expansion` | `<=1.1.20` | **High** | `jest@29.7.0 -> glob -> minimatch -> brace-expansion` | Dev | No (test runner only) | `npm audit fix` |
| `qs` | `6.15.3` | **Moderate** | `express@4.22.2 -> qs@6.15.3` (also `body-parser`, `supertest`) | **Prod** | Yes (Express query parsing) | `npm audit fix` |
| `fast-uri` | `3.1.7` | **Moderate** | `ajv@8.20.0 -> fast-uri@3.1.7` | **Prod** | Yes (JSON schema validation) | `npm audit fix` |
| `glob` | `7.2.3` | **Moderate** | `jest@29.7.0 -> @jest/core / jest-config / jest-runtime -> glob` | Dev | No (test runner only) | **Do NOT run `npm audit fix --force`** (downgrades `jest` to `19.0.2`); wait for Jest 30 or use overrides if needed |

*(Recommendation: Run `npm audit fix` without `--force` when ready to patch production dependencies `body-parser`, `proxy-addr`, `qs`, and `fast-uri` cleanly.)*

### 2. Application Security Findings
- **Zero Backend Authentication/Authorization:** All mutating endpoints (`POST /mapping/...`, `POST /versioning/.../rollback`) are unauthenticated and trust client-supplied `createdBy`/`restoredBy`.
- **Self-Service Role Escalation:** `ProfileScreen` (`switchRole`) and `RegisterScreen` allow any user to become `UserRole.creator`.
- **Permissive CORS:** `backend/src/config/env.js:11` defaults `CORS_ORIGIN` to `'*'`.
- **Default DB Credentials in Source:** `env.js:10` defaults `DATABASE_URL` to `postgresql://postgres:postgres@localhost:5432/mapless_db`.
- **Missing Security Middleware:** No `helmet` headers or `express-rate-limit` on API routes.
- **Cleartext HTTP:** `ApiConstants` uses `http://` (acceptable for local dev only; requires HTTPS in production).

---

## Part 8 — Remaining Work by Team Member

### Nishant (Flutter Architecture, Frontend Integration, Creator Mapping, Sensors)
1. **[P0] Fix `HttpSlmQueryService` base URL for Android/Desktop**
   - **Problem:** `HttpSlmQueryService` defaults to `ApiConstants.localhostBaseUrl` (`http://localhost:3000`), failing on Android Emulators.
   - **Required:** Default to `ApiConstants.defaultBaseUrl` (or configurable environment provider).
   - **Files:** `apps/mobile/lib/features/ai/services/http_slm_query_service.dart`, `api_constants.dart`.
   - **Dependencies:** None.
   - **Acceptance & Test:** Android Emulator successfully hits `POST /api/v1/ai/query` against host backend.
2. **[P0] Switch Creator Mapping from Mock to Real Backend Repository**
   - **Problem:** `creatorUseMockProvider` defaults to `true`, and `ApiCreatorMappingRepository` keeps drafts in memory.
   - **Required:** Implement `getBuildings`, `getFloorGraph`, `createNode`, `createEdge`, and draft persistence in `ApiCreatorMappingRepository`; flip `creatorUseMockProvider` default to `false`.
   - **Files:** `creator_controller.dart`, `api_creator_mapping_repository.dart`.
   - **Dependencies:** Piyush completing PostgreSQL persistence in `MappingController`.
   - **Acceptance & Test:** Create building/floor/nodes/edges in Flutter, restart app and backend, and reload the saved map.
3. **[P1] Clear/Refresh `NavigationController` on Rollback**
   - **Problem:** `VersioningController._refreshActiveMapState` updates `SpatialState` and `MappingState`, leaving stale routes in `NavigationController`.
   - **Required:** Clear or recompute `navigationProvider` on rollback; fix missing version number in `statusMessage: 'Rolled back to v'` (`versioning_controller.dart:116,126`); stop `VersioningService` from returning `true`/mock data on network failure.
   - **Files:** `versioning_controller.dart`, `versioning_service.dart`.
   - **Dependencies:** None.
   - **Acceptance & Test:** Unit/widget test verifying `navigationProvider` resets on rollback and UI shows error on failed network rollback.
4. **[P1] Multi-Floor UI & `NavigationScreen` Error Surface**
   - **Problem:** `NavigationScreen` renders `0.0m` when `currentRoute.success == false`, and UI only displays single-floor graphs.
   - **Required:** Render explicit error state when `route.success == false`; display `FloorTransitionModel` steps and floor-switch prompts in `NavigationScreen` / `IndoorCanvas`.
   - **Files:** `navigation_screen.dart`, `indoor_canvas.dart`, `spatial_state.dart`.
   - **Dependencies:** Pratik providing multi-floor graph/edges in `SpatialController`.
   - **Acceptance & Test:** Multi-floor route renders floor-transition instructions and switches floors cleanly.
5. **[P1] Physical Android & iOS Sensor Validation**
   - **Problem:** Physical PDR accuracy is unmeasured.
   - **Required:** Run the 7 physical test scenarios on a physical Android device via `SensorDiagnosticsScreen` and complete the iOS checklist on an iPhone.
   - **Files:** `sensor_diagnostics_screen.dart` (execution + CSV export).
   - **Dependencies:** Physical Android/iOS hardware.
   - **Acceptance & Test:** Exported ground-truth CSV showing stationary drift `< 2°/3 min` and 80m loop closure error `<= 10%`.

### Pratik (Spatial Routing, Pathfinding, A* & Dijkstra)
1. **[P1] Wire `NavigationPreferencesModel` (`accessible`, `avoidStairs`) into Pathfinding**
   - **Problem:** `PathfindingService.computeRoute` ignores `preferences.accessible` and `preferences.avoidStairs`.
   - **Required:** Filter/reject non-accessible nodes/edges when `accessible == true` and stairs edges when `avoidStairs == true` in `DijkstraEngine` and `AStarEngine`; expose preferences in `NavigationController.calculateRoute`.
   - **Files:** `pathfinding_service.dart`, `dijkstra_engine.dart`, `astar_engine.dart`, `navigation_controller.dart`.
   - **Dependencies:** None.
   - **Acceptance & Test:** Unit tests proving `accessible: true` avoids `accessible: false` edges/stairs and returns `noRoute` when only stairs exist.
2. **[P1] Enable Multi-Floor Graph Assembly with Inter-Floor Edges**
   - **Problem:** `SpatialController` loads only single-floor nodes/edges and has no inter-floor elevator/stair edges linking floors.
   - **Required:** Support loading building-wide multi-floor `SpatialGraph` with inter-floor edges (`node-elevator-01` across floors, `node-stairs-01` across floors) so `PathfindingService` can compute cross-floor routes in the live app.
   - **Files:** `spatial_state.dart`, `pathfinding_service.dart` (harmonize `'lift'` vs `'elevator'` in `turn_instruction_generator.dart:437`).
   - **Dependencies:** Coordinate with Nishant on `SpatialController` / `NavigationScreen`.
   - **Acceptance & Test:** Route from Floor 1 to Floor 2/3 returns valid `floorTransitions` and `TurnType.floorTransition` instructions.
3. **[P2] Implement or Deprecate Backend `/api/v1/navigation/route`**
   - **Problem:** `backend/src/features/navigation/navigation.controller.js` is a hardcoded 15m stub.
   - **Required:** Either port/run real graph pathfinding on the backend reading persisted building graphs, or formally document client-only routing in `docs/API_CONTRACT.md` and remove the stub.
   - **Files:** `backend/src/features/navigation/navigation.controller.js`.
   - **Dependencies:** Piyush's DB persistence (if implemented on backend).
   - **Acceptance & Test:** Endpoint either returns real computed routes or is cleanly retired.

### Surabhi (Semantic Knowledge Graph, SLM, AI Chatbot)
1. **[P0] Connect `SemanticGraphService` to Live Building/Floor Data**
   - **Problem:** `semantic_graph.service.js` reads static `test_data/vit_floor_1.json` and ignores `req.body.buildingId`.
   - **Required:** Load building/floor nodes, edges, and `semantic_metadata` dynamically from PostgreSQL / mapping service filtered by `buildingId` (keeping `vit_floor_1.json` only as test fixture).
   - **Files:** `backend/src/features/ai/semantic_graph.service.js`, `ai.controller.js`.
   - **Dependencies:** Piyush's DB/mapping persistence.
   - **Acceptance & Test:** Querying a newly created/published building room resolves that room's `targetNodeId` without editing JSON files.
2. **[P1] Support `FIND_NEAREST` / `EMERGENCY_EXIT` Spatial Ranking**
   - **Problem:** Queries like `"Find the nearest washroom"` fail with `ambiguous -> FALLBACK` when >1 matching node exists because `SemanticGraphService` does not rank by distance from `currentNodeId`.
   - **Required:** When `requiresNearest: true` and `currentNodeId` is provided, rank matching candidates by Euclidean/graph distance and return the closest node.
   - **Files:** `backend/src/features/ai/semantic_graph.service.js`, `ai.controller.js`.
   - **Dependencies:** None (uses node coordinates in graph).
   - **Acceptance & Test:** `"Find the nearest washroom"` with 2+ washrooms returns `intent: FIND_NEAREST` with the closest `targetNodeId`.
3. **[P2] Configure & Verify Real Local SLM (`SLM_PROVIDER=local`)**
   - **Problem:** Default backend runs deterministic regex (`MockSlmProvider`) rather than an actual SLM.
   - **Required:** Document and verify `LocalSlmProvider` (`llama3.2` via Ollama) end-to-end with fallback to deterministic rules when Ollama is offline.
   - **Files:** `backend/src/features/ai/local_slm_provider.js`, `slm_provider.js`, `backend/.env.example`.
   - **Dependencies:** Local Ollama runtime.
   - **Acceptance & Test:** Natural-language paraphrases outside regex rules resolve accurately when `SLM_PROVIDER=local`.

### Piyush (Database, Persistence, Versioning and Snapshots)
1. **[P0] Wire Real PostgreSQL Driver & Database Pool**
   - **Problem:** `pg` is missing from `backend/package.json` and `backend/src/config/database.js` is a stub returning empty rows.
   - **Required:** Add `pg` dependency, implement real `pg.Pool` in `database.js`, add migration runner/script for `001_initial_schema.sql` & `002_versioning_audit_and_indexes.sql`, and verify `isLivePostgres() === true`.
   - **Files:** `backend/package.json`, `backend/src/config/database.js`, `backend/sql/`.
   - **Dependencies:** Local/hosted PostgreSQL 16+ instance.
   - **Acceptance & Test:** Restarting backend preserves all buildings, floors, nodes, edges, and versions in PostgreSQL.
2. **[P0] Fix Versioning Transaction, Mutex, and SQL Bugs**
   - **Problem:** `versioning.repository.js` has a mutex deadlock if `pool.connect()`/`ROLLBACK` throws, `ReferenceError` (`versionTag`) on line 152, non-transactional reads in `versioning.service.js`, and incomplete `semantic_metadata` deletion in `restoreActiveMapState` (line 386).
   - **Required:** Fix `try/finally` lock & client release, fix `versionData.versionTag`, pass `tx` to all reads inside transactions, and delete node/edge `semantic_metadata` before restore.
   - **Files:** `backend/src/features/versioning/versioning.repository.js`, `versioning.service.js`.
   - **Dependencies:** Task 1 (`pg` pool).
   - **Acceptance & Test:** Integration tests run against real PostgreSQL verifying snapshot, diff, and rollback without errors or deadlocks.
3. **[P0] Replace `MappingController` Stubs with Real DB Persistence**
   - **Problem:** `getBuildings`, `getFloorGraph`, `createNode`, `createEdge` return hardcoded/empty data and never write to DB.
   - **Required:** Implement PostgreSQL CRUD in `mapping.controller.js` (and building/floor creation endpoints if needed by `ApiCreatorMappingRepository`).
   - **Files:** `backend/src/features/mapping/mapping.controller.js`, `mapping.router.js`.
   - **Dependencies:** Task 1 (`pg` pool).
   - **Acceptance & Test:** `POST` node/edge persists to PostgreSQL and is returned by `GET .../graph` after server restart.

### Shared / Cross-Team Tasks (Unassigned Owner — Requires Team Agreement)
1. **[P0] Implement Real Authentication & RBAC (Backend + Mobile)**
   - **Problem:** Authentication is 100% mocked on Flutter; backend has no `users` table, no `/api/v1/auth/*` endpoints, no JWT/bcrypt, and no route protection.
   - **Required:** Add `users` migration, `auth` router/controller (register, login, JWT issue/verify, `bcrypt`/`argon2` hashing), auth/role middleware on mutating/versioning routes, and Flutter `AuthController` + `ApiClient` `Authorization: Bearer` integration (removing `ProfileScreen.switchRole` escalation).
2. **[P1] Security & Dependency Hardening**
   - **Problem:** 24 npm audit vulnerabilities (`body-parser`, `proxy-addr`, `qs`, `fast-uri` in prod; `jest` chain in dev), `CORS_ORIGIN=*`, missing `helmet` & rate limiting.
   - **Required:** Run `npm audit fix` (without `--force`) for prod deps, add `helmet` and `express-rate-limit`, and restrict `CORS_ORIGIN` in production.

---

## Part 9 — Recommended Execution Order

1. **Phase 1 (Foundation — Piyush):** Install `pg`, implement `Database` pool, apply SQL migrations (including `users` table), fix `versioning.repository.js` SQL/mutex bugs, and implement real DB CRUD in `MappingController`.
2. **Phase 2 (Security Boundary — Shared/Backend + Nishant):** Implement `/api/v1/auth/*`, JWT middleware on mapping/versioning routes, and wire Flutter `AuthController` + `ApiClient` headers; run `npm audit fix` (no `--force`).
3. **Phase 3 (Live Data Integration — Surabhi & Nishant):** Point `SemanticGraphService` to live PostgreSQL/mapping data + add `FIND_NEAREST` ranking; fix `HttpSlmQueryService` base URL; flip `creatorUseMockProvider` to `false` and wire `NavigationController` reset on rollback.
4. **Phase 4 (Multi-Floor & Preferences — Pratik & Nishant):** Wire `accessible`/`avoidStairs` preferences, assemble multi-floor graphs with inter-floor edges in `SpatialController`, and render multi-floor transitions/errors in `NavigationScreen`.
5. **Phase 5 (Physical & E2E Validation — All):** Execute Android/iOS physical PDR walkthroughs (7 scenarios) and re-run all 5 E2E scenarios against live PostgreSQL.

---

## Part 10 — Final Readiness Verdict

| Component / Capability | Readiness Status |
|---|---|
| **Authentication** | **Not Ready** (Client-side mock only; zero backend auth or DB users) |
| **AI Chatbot** | **Partially Ready** (Works locally with deterministic rules; `localhost` URL breaks emulator) |
| **Semantic Knowledge Graph** | **Partially Ready** (Working matcher, but locked to static `vit_floor_1.json`) |
| **Same-Floor Routing** | **Ready (Client-Side)** (A* & Dijkstra verified locally; `NavigationScreen` error display needs fix) |
| **Multi-Floor Routing** | **Not Ready (UI/State)** (Engine supports it, but `SpatialController` & UI are single-floor only) |
| **Versioning** | **Partially Ready** (Diff/rollback work in-memory; Postgres SQL bugs & `NavigationController` stale state) |
| **PostgreSQL Persistence** | **Not Ready** (`pg` not installed; `database.js` is a stub; all state in memory) |
| **Sensor Engine** | **Code Ready / Physically Unverified** (52 unit tests pass; real device accuracy pending) |
| **Creator Mapping** | **Partially Ready** (Walkthrough + canvas work; defaults to mock repo without backend DB persistence) |
| **Complete Application Integration** | **Not Ready** (Modules run on disconnected mock/static data instead of shared DB) |
| **Android Physical Validation** | **Pending Physical Testing** (7-scenario walkthrough not yet executed on device) |
| **iOS Physical Validation** | **Pending Physical Testing** (`NSMotionUsageDescription` configured; iPhone testing pending) |

---

## Part 11 — Handover Summary (Copyable Team Message)

> **MapLess AI — Integration Audit & Handover Summary (`feature/nishant-mapping-ui`)**
>
> **What is verified:**
> - Backend passes 265/265 Jest tests and Flutter passes 394/394 tests with `flutter analyze` clean (0 issues).
> - Core algorithms (Pratik's A*/Dijkstra), sensor fusion + walkthrough canvas (Nishant), AI contract pipeline (Surabhi), and in-memory versioning diff/rollback (Piyush) all work in isolation.
>
> **What is still incomplete (blocking full-stack E2E):**
> 1. **PostgreSQL is not connected:** `pg` is missing and `database.js` is a stub, so all versioning/mapping state is lost on restart.
> 2. **Authentication is mocked:** Login/register are client-only `Future.delayed` mocks with no backend `/auth` routes, no `users` table, and no route protection.
> 3. **Modules use disconnected data:** Backend AI reads static `vit_floor_1.json`, `MappingController` returns stubs, `creatorUseMockProvider` defaults to `true`, and `SpatialController` only loads single-floor graphs.
> 4. **Physical PDR accuracy is unmeasured:** Sensor tests are simulated; Android/iOS physical walkthroughs have not been run yet.
>
> **Who needs to do what:**
> - **Piyush (P0):** Install `pg`, implement real `database.js` pool, fix `versioning.repository.js` mutex/SQL bugs, and persist `MappingController` CRUD to PostgreSQL.
> - **Shared / Auth Owner (P0):** Implement backend `/api/v1/auth/*` + `users` table + JWT middleware, wire Flutter `AuthController`/`ApiClient`, and run `npm audit fix` (no `--force`).
> - **Surabhi (P0/P1):** Connect `SemanticGraphService` to live DB data (by `buildingId`) and add distance ranking for `FIND_NEAREST` queries.
> - **Pratik (P1):** Wire `accessible`/`avoidStairs` preferences into pathfinding and build multi-floor `SpatialGraph` loading with inter-floor edges.
> - **Nishant (P0/P1):** Fix `HttpSlmQueryService` emulator base URL, switch `creatorUseMockProvider` to `false` once DB is live, clear `NavigationController` on rollback, render multi-floor transitions/errors in `NavigationScreen`, and run the 7 physical Android PDR tests.
>
> **Required evidence upon completion:**
> - **Piyush:** `psql` / integration test output showing data survives a backend restart + rollback integration test against real Postgres.
> - **Auth Owner:** Curl/integration test showing 401 without JWT and 200/201 with valid Creator JWT (and 403 for Visitor).
> - **Surabhi:** Query test against a newly created DB building (not `vit_floor_1.json`) + `"Find the nearest washroom"` resolving to the closest node.
> - **Pratik:** Route test demonstrating multi-floor traversal + `accessible: true` avoiding stairs.
> - **Nishant:** Exported Android diagnostics ground-truth CSV + live E2E screen recording from login -> mapping -> AI -> multi-floor navigation -> rollback.

---

## Part 12 — Pratik Continuation Handover (Continue from `main`)

Pratik should branch off the updated `main` (`git checkout main && git pull origin main`).

### Completed Work Already on `main`
- **Nishant:** Sensor engine hardening (gravity-aligned yaw, stationary zero-bias calibration + deadband, magnetic interference rejection, pedometer batch interpolation & reset protection), `SensorDiagnosticsScreen` + CSV export, `HttpSlmQueryService`, `ApiCreatorMappingRepository` (publish), `VersionDiffDialog`, and rollback state refresh for `SpatialState`/`MappingState`.
- **Pratik (PR #5):** Accessibility-aware routing (`TraversalPolicy`), emergency exit routing, alternative route generation (`YenAlgorithmEngine`), graph quality diagnostics (`GraphDiagnostic`), integration/benchmark tests, and `docs/NAVIGATION_ENGINE_HANDOFF.md` (515/515 Flutter tests passing, `flutter analyze` 0 issues).
- **Surabhi:** Deterministic rule-based AI pipeline + `LocalSlmProvider` (Ollama) + contract validation + `SemanticGraphService` (265/265 backend Jest tests passing).
- **Piyush:** In-memory versioning snapshots, diffing, and rollback APIs + SQL schema migrations (`001`, `002`).

### Remaining Work (Not Yet Complete)
1. **Multi-Floor Routing Integration:** `SpatialController` currently loads single-floor graphs without inter-floor elevator/stair edges, and `NavigationScreen` / `IndoorCanvas` do not render `FloorTransitionModel` steps or `noRoute` error banners.
2. **Accessibility & Avoid-Stairs Preference Integration:** Wire `NavigationPreferencesModel` (`accessible`, `avoidStairs`, `emergencyMode`) from `NavigationScreen` and `NavigationController.calculateRoute` into `PathfindingService.computeRoute` so PR #5's `TraversalPolicy` is reachable from the UI.
3. **PostgreSQL Persistence & Database Integration (Piyush):** Install `pg`, implement `backend/src/config/database.js`, fix `versioning.repository.js` mutex/SQL bugs, and replace `MappingController` stubs with live DB CRUD.
4. **Authentication & RBAC Gaps (Shared):** Implement backend `/api/v1/auth/*`, `users` table, JWT/bcrypt middleware, and Flutter `ApiClient` `Authorization` headers; remove self-service `switchRole` escalation.
5. **AI Graph Integration (Surabhi + Nishant):** Connect `SemanticGraphService` to live PostgreSQL/mapping data by `buildingId`, add distance ranking for `FIND_NEAREST`, and switch `HttpSlmQueryService` default URL from `localhost` to `ApiConstants.defaultBaseUrl` for Android Emulator.
6. **Versioning Persistence & Rollback State Refresh:** Persist snapshots/rollbacks in PostgreSQL and clear/refresh `NavigationController` inside `VersioningController._refreshActiveMapState`.
7. **End-to-End & Physical PDR Validation:** Re-verify all 5 cross-module E2E scenarios against live PostgreSQL and execute the 7 physical Android PDR walkthrough scenarios + iOS checklist.
