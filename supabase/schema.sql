-- ============================================================================
-- Smart Access Control System — Supabase PostgreSQL Schema
-- Run in Supabase Dashboard -> SQL Editor
-- ============================================================================

create extension if not exists pgcrypto;

-- 1. Authorized RFID / Keypad Users
create table if not exists public.allowed_users (
  id uuid primary key default gen_random_uuid(),
  name text not null,
  pin char(4) not null check (pin ~ '^[0-9]{4}$'),
  rfid_uid text not null default '',
  created_at timestamptz not null default now()
);

create unique index if not exists allowed_users_rfid_uid_idx
  on public.allowed_users (rfid_uid)
  where rfid_uid <> '';

-- 2. Latest Lock State per ESP32 Thing
create table if not exists public.device_state (
  device_id text primary key,
  state text not null default 'LOCKED' check (state in ('LOCKED', 'UNLOCKED', 'UNKNOWN')),
  last_method text,
  last_user text,
  updated_at timestamptz not null default now()
);

-- Seed initial row for the ESP32 Thing
insert into public.device_state (device_id, state, last_method, last_user)
values ('BEC039-Capstone-Thing-Alsonado', 'LOCKED', 'STARTUP', 'System')
on conflict (device_id) do nothing;

-- 3. Historical Access & Security Alert Logs
create table if not exists public.access_logs (
  id bigint generated always as identity primary key,
  device_id text not null,
  event text not null,
  method text not null,
  "user" text not null,
  detail text not null default '',
  created_at timestamptz not null default now()
);

create index if not exists access_logs_device_created_idx
  on public.access_logs (device_id, created_at desc);

-- 4. Row Level Security (authenticated admin users only)
alter table public.allowed_users enable row level security;
alter table public.device_state enable row level security;
alter table public.access_logs enable row level security;

create policy "Authenticated admins manage allowed_users"
  on public.allowed_users
  for all
  to authenticated
  using (true)
  with check (true);

create policy "Authenticated admins manage device_state"
  on public.device_state
  for all
  to authenticated
  using (true)
  with check (true);

create policy "Authenticated admins manage access_logs"
  on public.access_logs
  for all
  to authenticated
  using (true)
  with check (true);

-- 5. Enable Realtime streams for Flutter app
alter publication supabase_realtime add table public.allowed_users;
alter publication supabase_realtime add table public.device_state;
alter publication supabase_realtime add table public.access_logs;
