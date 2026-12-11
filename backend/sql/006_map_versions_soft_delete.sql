-- MapLess AI Database Schema Migration
-- Migration 006: Soft-Delete / Archival for Immutable Map Versions

ALTER TABLE map_versions
    ADD COLUMN IF NOT EXISTS is_deleted BOOLEAN NOT NULL DEFAULT FALSE;

ALTER TABLE map_versions
    ADD COLUMN IF NOT EXISTS deleted_at TIMESTAMPTZ;

ALTER TABLE map_versions
    ADD COLUMN IF NOT EXISTS deleted_by TEXT;

CREATE INDEX IF NOT EXISTS idx_map_versions_active
    ON map_versions(building_id, is_deleted, version_number DESC);
