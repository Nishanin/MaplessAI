-- MapLess AI Database Schema Migration
-- Migration 005: Building Creator Resource Ownership

ALTER TABLE buildings
    ADD COLUMN IF NOT EXISTS owner_id UUID REFERENCES users(id) ON DELETE SET NULL;

CREATE INDEX IF NOT EXISTS idx_buildings_owner_id ON buildings(owner_id);
