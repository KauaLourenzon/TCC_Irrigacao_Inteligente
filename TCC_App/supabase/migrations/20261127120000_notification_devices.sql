-- Dispositivos que recebem notificacoes push do usuario autenticado.

create table if not exists public.notification_devices (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users(id) on delete cascade,
  fcm_token text not null unique,
  platform text not null default 'android',
  app_id text,
  active boolean not null default true,
  last_seen_at timestamptz not null default timezone('utc', now()),
  created_at timestamptz not null default timezone('utc', now()),
  updated_at timestamptz not null default timezone('utc', now()),
  constraint notification_devices_platform_check
    check (platform in ('android', 'ios', 'web'))
);

create index if not exists notification_devices_user_active_idx
  on public.notification_devices(user_id, active);

drop trigger if exists notification_devices_set_updated_at
  on public.notification_devices;
create trigger notification_devices_set_updated_at
before update on public.notification_devices
for each row execute function public.set_updated_at();

alter table public.notification_devices enable row level security;

create policy notification_devices_select_own on public.notification_devices
for select to authenticated
using (user_id = auth.uid());

create policy notification_devices_insert_own on public.notification_devices
for insert to authenticated
with check (user_id = auth.uid());

create policy notification_devices_update_own on public.notification_devices
for update to authenticated
using (user_id = auth.uid())
with check (user_id = auth.uid());

create policy notification_devices_delete_own on public.notification_devices
for delete to authenticated
using (user_id = auth.uid());
