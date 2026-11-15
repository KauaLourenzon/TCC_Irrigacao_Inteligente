create policy irrigation_events_delete_own on public.irrigation_events
for delete to authenticated
using (exists (
  select 1 from public.plants p
  where p.id = irrigation_events.plant_id
    and p.user_id = auth.uid()
    and p.deleted_at is null
));
