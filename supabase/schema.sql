-- ============================================================================
-- Smart Access Control System — Supabase PostgreSQL Schema
-- Run this ENTIRE script in Supabase Dashboard → SQL Editor → New Query
-- ============================================================================

create extension if not exists pgcrypto;

-- ─── 1. Authorized RFID / Keypad Users ──────────────────────────────────────
create table if not exists public.allowed_users (
  id        uuid primary key default gen_random_uuid(),
  name      text not null,
  pin       char(4) not null check (pin ~ '^[0-9]{4}$'),
  rfid_uid  text not null default '',
  created_at timestamptz not null default now()
);

create unique index if not exists allowed_users_rfid_uid_idx
  on public.allowed_users (rfid_uid)
  where rfid_uid <> '';

-- A keypad PIN must identify exactly one user
create unique index if not exists allowed_users_pin_idx
  on public.allowed_users (pin);

-- ─── 2. Latest Lock / Device State ──────────────────────────────────────────
create table if not exists public.device_state (
  device_id   text primary key,
  state       text not null default 'LOCKED'
              check (state in ('LOCKED', 'UNLOCKED', 'FIRE_ALERT', 'UNKNOWN')),
  last_method text,
  last_user   text,
  updated_at  timestamptz not null default now(),
  -- Latest DHT room reading (from .../telemetry); updated separately from the lock state
  temperature_c  real,
  humidity       real,
  env_updated_at timestamptz
);

-- No seed row: device_id is the AWS IoT Thing name, and the app upserts this
-- row the first time it receives a message from the ESP32.

-- ─── 2b. Device Settings (set from the app, pushed to ESP32 via retained .../config) ─
create table if not exists public.device_settings (
  device_id   text primary key,
  access_mode text not null default 'BOTH'
              check (access_mode in ('RFID_ONLY', 'KEYPAD_ONLY', 'BOTH')),
  updated_at  timestamptz not null default now(),
  updated_by  text                             -- admin email
);

-- No seed row: the app upserts it the first time an admin picks an access mode
-- (until then the app and the ESP32 both default to BOTH).

-- ─── 3. Historical Access, Security & Fire Alert Logs ───────────────────────
create table if not exists public.access_logs (
  id          bigint generated always as identity primary key,
  device_id   text not null,
  event       text not null,       -- UNLOCKED | LOCKED | ACCESS_DENIED | FIRE_ALERT | FIRE_CLEARED
  method      text not null,       -- RFID | KEYPAD | APP | BUTTON | FLAME_SENSOR | AUTO_RELOCK | STARTUP
  "user"      text not null,
  detail      text not null default '',
  created_at  timestamptz not null default now()
);

create index if not exists access_logs_device_created_idx
  on public.access_logs (device_id, created_at desc);

-- Partial index to quickly query only fire events
create index if not exists access_logs_fire_events_idx
  on public.access_logs (device_id, created_at desc)
  where event in ('FIRE_ALERT', 'FIRE_CLEARED');

-- ─── 4. Fire Alerts Table (dedicated — for app banner / push notifications) ──
create table if not exists public.fire_alerts (
  id              bigint generated always as identity primary key,
  device_id       text not null,
  detected_at     timestamptz not null default now(),
  cleared_at      timestamptz,                -- null = still active
  acknowledged_at timestamptz,                -- null = not yet ack'd by admin
  acknowledged_by text                        -- admin email
);

create index if not exists fire_alerts_device_active_idx
  on public.fire_alerts (device_id, detected_at desc)
  where cleared_at is null;

-- At most one active (uncleared) fire alert per device, so several open app
-- instances receiving the same MQTT alert cannot create duplicate rows
create unique index if not exists fire_alerts_one_active_idx
  on public.fire_alerts (device_id)
  where cleared_at is null;

-- ─── 5. Row Level Security (authenticated admin users only) ──────────────────
alter table public.allowed_users enable row level security;
alter table public.device_state   enable row level security;
alter table public.access_logs    enable row level security;
alter table public.fire_alerts    enable row level security;
alter table public.device_settings enable row level security;

-- Drop first so this script is safe to re-run on an existing database
drop policy if exists "Authenticated admins manage allowed_users" on public.allowed_users;
drop policy if exists "Authenticated admins manage device_state"  on public.device_state;
drop policy if exists "Authenticated admins manage access_logs"   on public.access_logs;
drop policy if exists "Authenticated admins manage fire_alerts"   on public.fire_alerts;
drop policy if exists "Authenticated admins manage device_settings" on public.device_settings;

create policy "Authenticated admins manage allowed_users"
  on public.allowed_users for all to authenticated
  using (true) with check (true);

create policy "Authenticated admins manage device_state"
  on public.device_state for all to authenticated
  using (true) with check (true);

create policy "Authenticated admins manage access_logs"
  on public.access_logs for all to authenticated
  using (true) with check (true);

create policy "Authenticated admins manage fire_alerts"
  on public.fire_alerts for all to authenticated
  using (true) with check (true);

create policy "Authenticated admins manage device_settings"
  on public.device_settings for all to authenticated
  using (true) with check (true);

-- ─── 6. Enable Supabase Realtime on all tables ───────────────────────────────
-- Wrapped in DO blocks so re-running this script never errors on "already a member"
do $$ begin
  alter publication supabase_realtime add table public.allowed_users;
exception when others then null; end $$;

do $$ begin
  alter publication supabase_realtime add table public.device_state;
exception when others then null; end $$;

do $$ begin
  alter publication supabase_realtime add table public.access_logs;
exception when others then null; end $$;

do $$ begin
  alter publication supabase_realtime add table public.fire_alerts;
exception when others then null; end $$;

do $$ begin
  alter publication supabase_realtime add table public.device_settings;
exception when others then null; end $$;
