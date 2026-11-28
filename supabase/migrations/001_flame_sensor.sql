-- ============================================================================
-- Migration 001 — Flame Sensor Support
-- Use this if you already ran the original schema.sql and only need to ADD
-- the flame-sensor columns/table/indexes. If starting fresh, run schema.sql
-- (which already includes everything below). Safe to re-run.
-- ============================================================================

-- 1. Add FIRE_ALERT and FIRE_CLEARED to device_state.state constraint
--    (drop and recreate the check constraint in-place)
alter table public.device_state
  drop constraint if exists device_state_state_check;

alter table public.device_state
  add constraint device_state_state_check
  check (state in ('LOCKED', 'UNLOCKED', 'FIRE_ALERT', 'UNKNOWN'));

-- 2. Add partial index for fire events on access_logs
create index if not exists access_logs_fire_events_idx
  on public.access_logs (device_id, created_at desc)
  where event in ('FIRE_ALERT', 'FIRE_CLEARED');

-- 3. Add dedicated fire_alerts table
create table if not exists public.fire_alerts (
  id              bigint generated always as identity primary key,
  device_id       text not null,
  detected_at     timestamptz not null default now(),
  cleared_at      timestamptz,
  acknowledged_at timestamptz,
  acknowledged_by text
);

create index if not exists fire_alerts_device_active_idx
  on public.fire_alerts (device_id, detected_at desc)
  where cleared_at is null;

-- 4. RLS for fire_alerts
alter table public.fire_alerts enable row level security;

drop policy if exists "Authenticated admins manage fire_alerts" on public.fire_alerts;

create policy "Authenticated admins manage fire_alerts"
  on public.fire_alerts for all to authenticated
  using (true) with check (true);

-- 5. Enable Realtime on fire_alerts
-- Wrapped in a DO block so re-running never errors on "already a member"
do $$ begin
  alter publication supabase_realtime add table public.fire_alerts;
exception when duplicate_object then null; end $$;
