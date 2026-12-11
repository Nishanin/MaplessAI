-- MapLess AI Database Schema Migration
-- Migration 003: Users (Schema-ready) and Normalized Version Snapshots

-- 1. Users Table (Schema foundation for future authentication phase)
CREATE TABLE IF NOT EXISTS users (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    name VARCHAR(255) NOT NULL,
    email VARCHAR(255) NOT NULL UNIQUE,
    password_hash TEXT NOT NULL,
    role VARCHAR(32) NOT NULL DEFAULT 'visitor' CHECK (role IN ('visitor', 'creator', 'admin')),
    created_at TIMESTAMPTZ DEFAULT CURRENT_TIMESTAMP,
    updated_at TIMESTAMPTZ DEFAULT CURRENT_TIMESTAMP
);

CREATE INDEX IF NOT EXISTS idx_users_email ON users(email);

-- 2. Version Snapshots Table (Explicit relational link to map_versions and buildings)
CREATE TABLE IF NOT EXISTS version_snapshots (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    version_id UUID NOT NULL UNIQUE REFERENCES map_versions(id) ON DELETE CASCADE,
    building_id VARCHAR(64) NOT NULL REFERENCES buildings(id) ON DELETE CASCADE,
    snapshot_payload JSONB NOT NULL,
    node_count INTEGER NOT NULL DEFAULT 0 CHECK (node_count >= 0),
    edge_count INTEGER NOT NULL DEFAULT 0 CHECK (edge_count >= 0),
    floor_count INTEGER NOT NULL DEFAULT 0 CHECK (floor_count >= 0),
    created_at TIMESTAMPTZ DEFAULT CURRENT_TIMESTAMP
);

CREATE INDEX IF NOT EXISTS idx_version_snapshots_building ON version_snapshots(building_id, created_at DESC);
CREATE INDEX IF NOT EXISTS idx_version_snapshots_version ON version_snapshots(version_id);
