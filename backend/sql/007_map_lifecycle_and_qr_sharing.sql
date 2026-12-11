-- MapLess AI Database Schema Migration
-- Migration 007: Map Lifecycle Management (Unpublish, Archive) & Public QR Sharing

ALTER TABLE buildings
    ADD COLUMN IF NOT EXISTS is_published BOOLEAN NOT NULL DEFAULT FALSE,
    ADD COLUMN IF NOT EXISTS is_archived BOOLEAN NOT NULL DEFAULT FALSE,
    ADD COLUMN IF NOT EXISTS archived_at TIMESTAMPTZ,
    ADD COLUMN IF NOT EXISTS archived_by UUID REFERENCES users(id) ON DELETE SET NULL,
    ADD COLUMN IF NOT EXISTS public_map_id VARCHAR(64),
    ADD COLUMN IF NOT EXISTS qr_enabled BOOLEAN NOT NULL DEFAULT FALSE,
    ADD COLUMN IF NOT EXISTS qr_floor_id VARCHAR(64);

CREATE UNIQUE INDEX IF NOT EXISTS idx_buildings_public_map_id
    ON buildings(public_map_id)
    WHERE public_map_id IS NOT NULL;

CREATE INDEX IF NOT EXISTS idx_buildings_published_active
    ON buildings(is_published, is_archived);

-- Backfill existing published buildings that already have active map_versions
UPDATE buildings b
SET is_published = TRUE
WHERE COALESCE(b.is_archived, FALSE) = FALSE
  AND EXISTS (
    SELECT 1 FROM map_versions mv
    WHERE mv.building_id = b.id
      AND COALESCE(mv.is_deleted, FALSE) = FALSE
  );

