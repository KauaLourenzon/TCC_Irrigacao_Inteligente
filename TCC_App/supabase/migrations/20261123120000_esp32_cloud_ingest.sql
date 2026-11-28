-- Etapa 4: ingestao segura de telemetria e eventos enviados pelo ESP32.

create table if not exists public.esp32_devices (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users(id) on delete cascade,
  plant_id uuid references public.plants(id) on delete set null,
  device_id text not null unique,
  token_hash text not null unique,
  name text,
  active boolean not null default true,
  last_seen_at timestamptz,
  created_at timestamptz not null default timezone('utc', now()),
  updated_at timestamptz not null default timezone('utc', now())
);

alter table public.sensor_readings
  add column if not exists client_id text;

alter table public.irrigation_events
  add column if not exists client_id text;

create unique index if not exists sensor_readings_client_id_key
  on public.sensor_readings(client_id);
create unique index if not exists irrigation_events_client_id_key
  on public.irrigation_events(client_id);

create table if not exists public.device_events (
  id uuid primary key default gen_random_uuid(),
  client_id text not null unique,
  device_id text not null,
  plant_id uuid not null references public.plants(id) on delete cascade,
  event_name text not null,
  event_id bigint,
  occurred_at timestamptz not null default timezone('utc', now()),
  payload jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default timezone('utc', now())
);

create index if not exists esp32_devices_user_id_idx
  on public.esp32_devices(user_id);
create index if not exists device_events_plant_occurred_idx
  on public.device_events(plant_id, occurred_at desc);

drop trigger if exists esp32_devices_set_updated_at on public.esp32_devices;
create trigger esp32_devices_set_updated_at
before update on public.esp32_devices
for each row execute function public.set_updated_at();

alter table public.esp32_devices enable row level security;
alter table public.device_events enable row level security;

create policy esp32_devices_select_own on public.esp32_devices
for select to authenticated
using (user_id = auth.uid());

create policy esp32_devices_insert_own on public.esp32_devices
for insert to authenticated
with check (user_id = auth.uid());

create policy esp32_devices_update_own on public.esp32_devices
for update to authenticated
using (user_id = auth.uid())
with check (user_id = auth.uid());

create policy esp32_devices_delete_own on public.esp32_devices
for delete to authenticated
using (user_id = auth.uid());

create policy device_events_select_own on public.device_events
for select to authenticated
using (exists (
  select 1 from public.plants p
  where p.id = device_events.plant_id
    and p.user_id = auth.uid()
    and p.deleted_at is null
));
