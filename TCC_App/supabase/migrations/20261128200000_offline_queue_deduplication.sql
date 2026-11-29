alter table public.sensor_readings
  add column if not exists source_id text;

alter table public.irrigation_events
  add column if not exists source_id text;

create unique index if not exists sensor_readings_device_source_uidx
  on public.sensor_readings(device_id, source_id);

create unique index if not exists irrigation_events_device_source_uidx
  on public.irrigation_events(device_id, source_id);
