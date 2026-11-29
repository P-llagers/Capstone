-- ============================================================================
-- Migration 004 — Remove DHT room temperature (sensor dropped from the project)
-- Run this in the Supabase SQL Editor if you already ran schema.sql or 003.
-- If starting fresh, schema.sql no longer creates these columns.
-- Safe to re-run.
-- ============================================================================

alter table public.device_state
  drop column if exists temperature_c,
  drop column if exists humidity,
  drop column if exists env_updated_at;
