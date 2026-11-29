alter table public.irrigation_schedules
  add column if not exists configuration_mode text not null default 'programmed';

do $$
begin
  if not exists (
    select 1
    from pg_constraint
    where conname = 'irrigation_schedules_configuration_mode_check'
  ) then
    alter table public.irrigation_schedules
      add constraint irrigation_schedules_configuration_mode_check
      check (configuration_mode in ('programmed', 'intelligent'));
  end if;
end $$;

create unique index if not exists irrigation_schedules_plant_mode_uidx
  on public.irrigation_schedules(plant_id, configuration_mode);
