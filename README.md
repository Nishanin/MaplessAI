# MapLess AI

**Crowdsourced AI Platform for Indoor Mapping and Navigation Without Blueprints**

MapLess AI enables building creators to map indoor spaces using smartphone inertial sensors and pedestrian dead reckoning (PDR), publish versioned topological graphs to PostgreSQL, share maps via local-network QR codes, and let visitors navigate multi-floor spaces with graph-based routing and an AI assistant.

---

## Key Features

- **Creator Mapping & Sensor-Assisted Walkthrough:** Capture indoor nodes and edges using smartphone accelerometer, gyroscope, magnetometer, and hardware step counter (`sensors_plus`, `pedometer`), or author manually.
- **Multi-Floor Graph Navigation:** $A^*$ and Dijkstra indoor routing with multi-floor stair/elevator transitions, accessibility-aware routing, emergency exit routing, and blocked-edge avoidance.
- **AI Semantic Assistant:** Natural-language queries parsed into validated structured operations over the selected building and floor graph (never executing raw SQL), supporting `deterministic`, Google `gemini`, and local `ollama` backends.
- **QR Map Sharing & Visitor Scanner:** Generate, copy, export, regenerate, and revoke QR codes (`qr_flutter`) pointing to local-network map URLs (`/map/:publicMapId`), and scan/open shared maps directly into Visitor navigation (`mobile_scanner`).
- **Map Versioning & Lifecycle Management:** Immutable PostgreSQL map snapshots, version history, visual diffing, rollback, unpublishing, floor deletion, and building archiving.
- **Authentication & RBAC:** JWT access + rotating SHA-256 refresh tokens, bcrypt password hashing, `visitor` / `creator` / `admin` roles, and building-owner authorization.

---

## Architecture & Technology Stack

- **Mobile (`apps/mobile/`):** Flutter, Dart, Riverpod, `http`, `flutter_secure_storage`, `sensors_plus`, `pedometer`, `qr_flutter`, `mobile_scanner`, `permission_handler`.
- **Backend (`backend/`):** Node.js, Express.js (port `3000`), Ajv JSON Schema contract validation, `jsonwebtoken`, `bcryptjs`, `pg`.
- **Database:** PostgreSQL 15+ (`mapless_db` for application runtime, `mapless_test_db` for automated Jest integration tests).
- **Shared Contracts (`contracts/`):** JSON Schemas for buildings, floors, nodes, edges, semantic metadata, navigation requests/responses, and AI queries/responses.

### Repository Structure

```text
mapless_ai/
├── apps/
│   └── mobile/          # Flutter + Riverpod mobile application
├── backend/             # Node.js + Express REST API and SQL migrations
│   ├── sql/             # Ordered PostgreSQL migrations (001–007)
│   ├── src/             # Config, middleware, and feature modules (auth, mapping, navigation, ai, versioning)
│   └── test/            # Jest unit & PostgreSQL integration tests
├── contracts/           # Shared JSON Schema contracts
├── test_data/           # Sample indoor map datasets
└── README.md
```

---

## Prerequisites

- **Node.js** (v20+ / v24.x) and `npm`
- **PostgreSQL 15+** running locally (with two databases: `mapless_db` and `mapless_test_db`)
- **Flutter SDK** (3.41+ / Dart 3.11+) and Android Studio / Android device or emulator

---

## Setup & Configuration

### 1. PostgreSQL Setup

Create both databases in PostgreSQL:

```sql
CREATE DATABASE mapless_db;
CREATE DATABASE mapless_test_db;
```

### 2. Backend Environment Configuration

Copy `backend/.env.example` to `backend/.env` and set your local values (never commit `backend/.env`):

```powershell
cd backend
copy .env.example .env
```

Key variables in `backend/.env`:
- `PORT=3000`
- `DB_HOST`, `DB_PORT`, `DB_NAME=mapless_db`, `DB_USER`, `DB_PASSWORD`, `DB_TEST_NAME=mapless_test_db` (or `DATABASE_URL` / `TEST_DATABASE_URL`)
- `JWT_SECRET` — strong random secret for signing JWTs
- `SLM_PROVIDER` — `deterministic` (testing/offline), `gemini` (cloud), or `ollama` (local)
- `GEMINI_API_KEY`, `GEMINI_MODEL` — required when `SLM_PROVIDER=gemini`
- `OLLAMA_BASE_URL`, `OLLAMA_MODEL` — used when `SLM_PROVIDER=ollama`
- `MAP_PUBLIC_BASE_URL` — base URL encoded into generated QR codes (e.g., `http://localhost:3000` or `http://<YOUR_LAN_IP>:3000` for physical-device testing on a local network)

### 3. Install Dependencies & Run Migrations

```powershell
# Backend dependencies & schema migrations (applies sql/001..007 to mapless_db)
cd backend
npm install
npm run migrate
```

To apply migrations to `mapless_test_db` before running PostgreSQL integration tests, set `DB_NAME=mapless_test_db` (or `DATABASE_URL` pointing to `mapless_test_db`) and run `npm run migrate`.

```powershell
# Mobile dependencies
cd ..\apps\mobile
flutter pub get
```

---

## Running the Application

### Start Backend (`mapless_db`)

```powershell
cd backend
npm start
```

Verify health checks:
- `GET http://localhost:3000/health`
- `GET http://localhost:3000/health/db`

### Run Flutter Mobile App

```powershell
cd apps\mobile
flutter run
```

To override the backend URL at build/run time (for example on a physical Android phone over a local Wi-Fi/hotspot network):

```powershell
flutter run --dart-define=API_BASE_URL=http://<YOUR_LAN_IP>:3000
```

---

## Running Tests

### Backend Tests (`mapless_test_db`)

```powershell
cd backend
npm test
```

### Flutter Static Analysis & Tests

```powershell
cd apps\mobile
flutter analyze
flutter test
```

---

## Security Notes

- Never commit `.env`, API keys, JWT secrets, database passwords, keystores, or database backups (`mapless_db_backup_pre_reset.json`).
- All AI natural-language queries are parsed into schema-validated structured graph operations; the SLM layer has no direct SQL access.
- All building mutations, publishing, unpublishing, QR management, floor deletion, and building archiving enforce JWT authentication and creator-ownership/admin authorization on the backend.
