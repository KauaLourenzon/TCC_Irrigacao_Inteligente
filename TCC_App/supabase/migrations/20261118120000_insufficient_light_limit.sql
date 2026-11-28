alter table public.plant_notification_preferences
  add column if not exists insufficient_light_limit numeric(5, 2) not null default 100;

alter table public.plant_notification_preferences
  drop constraint if exists notification_insufficient_light_limit_check;

alter table public.plant_notification_preferences
  add constraint notification_insufficient_light_limit_check
  check (insufficient_light_limit between 0 and 100);
