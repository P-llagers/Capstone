-- ============================================================================
-- Migration 003 — Access mode setting + DHT room temperature
-- Use this if you already ran schema.sql / 001 / 002 before these existed.
-- If starting fresh, run schema.sql (which already includes everything below).
-- Safe to re-run.
-- ============================================================================

-- 1. Latest DHT reading on device_state
alter table public.device_state
  add column if not exists temperature_c  real,
  add column if not exists humidity       real,
  add column if not exists env_updated_at timestamptz;

-- 2. Device settings (access mode: which credentials can open the door)
create table if not exists public.device_settings (
  device_id   text primary key,
  access_mode text not null default 'BOTH'
              check (access_mode in ('RFID_ONLY', 'KEYPAD_ONLY', 'BOTH')),
  updated_at  timestamptz not null default now(),
  updated_by  text
);

-- No seed row: the app upserts it the first time an admin picks an access mode
-- (until then the app and the ESP32 both default to BOTH).

alter table public.device_settings enable row level security;

drop policy if exists "Authenticated admins manage device_settings" on public.device_settings;

create policy "Authenticated admins manage device_settings"
  on public.device_settings for all to authenticated
  using (true) with check (true);

do $$ begin
  alter publication supabase_realtime add table public.device_settings;
exception when duplicate_object then null; end $$;
