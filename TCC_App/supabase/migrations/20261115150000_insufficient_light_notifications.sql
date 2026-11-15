alter table public.plant_notification_preferences
  add column if not exists insufficient_light boolean not null default true;

