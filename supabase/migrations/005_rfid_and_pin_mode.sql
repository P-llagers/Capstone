-- ============================================================================
-- Migration 005 — "RFID + PIN" access mode (card, then that user's PIN)
-- Run this in the Supabase SQL Editor if you already ran schema.sql or 003.
-- If starting fresh, schema.sql already allows RFID_AND_PIN.
-- Safe to re-run.
-- ============================================================================

-- BOTH keeps its meaning (card OR PIN); RFID_AND_PIN requires both factors.
alter table public.device_settings
  drop constraint if exists device_settings_access_mode_check;

alter table public.device_settings
  add constraint device_settings_access_mode_check
  check (access_mode in ('RFID_ONLY', 'KEYPAD_ONLY', 'BOTH', 'RFID_AND_PIN'));
