-- Permite configurar a finalizacao individualmente em cada horario.

alter table public.irrigation_schedule_times
  add column if not exists finish_mode text not null default 'duration';

alter table public.irrigation_schedule_times
  add column if not exists soil_trigger numeric(5, 2);

alter table public.irrigation_schedule_times
  add column if not exists soil_humidity_target numeric(5, 2);

alter table public.irrigation_schedule_times
  drop constraint if exists irrigation_schedule_times_finish_mode_check;

alter table public.irrigation_schedule_times
  add constraint irrigation_schedule_times_finish_mode_check
  check (finish_mode in ('duration', 'soil_humidity'));

alter table public.irrigation_schedule_times
  drop constraint if exists irrigation_schedule_times_soil_trigger_check;

alter table public.irrigation_schedule_times
  add constraint irrigation_schedule_times_soil_trigger_check
  check (soil_trigger is null or soil_trigger between 0 and 100);

alter table public.irrigation_schedule_times
  drop constraint if exists irrigation_schedule_times_soil_target_check;

alter table public.irrigation_schedule_times
  add constraint irrigation_schedule_times_soil_target_check
  check (soil_humidity_target is null or soil_humidity_target between 0 and 100);
