-- ============================================================================
-- Migration 002 — Unique PINs + one active fire alert per device
-- Use this if you already ran schema.sql / 001 before these indexes existed.
-- If starting fresh, run schema.sql (which already includes everything below).
-- Safe to re-run.
-- ============================================================================

-- 1. A keypad PIN must identify exactly one user.
--    This fails if duplicate PINs already exist. Find them first with:
--      select pin, array_agg(name) from public.allowed_users
--      group by pin having count(*) > 1;
create unique index if not exists allowed_users_pin_idx
  on public.allowed_users (pin);

-- 2. At most one active (uncleared) fire alert per device, so several open app
--    instances receiving the same MQTT alert cannot create duplicate rows.
create unique index if not exists fire_alerts_one_active_idx
  on public.fire_alerts (device_id)
  where cleared_at is null;
