-- Permite armazenar fotos das plantas em um bucket privado.
-- O caminho usado pelo app é: <user_id>/<plant_id>/<timestamp>.<ext>

drop policy if exists plant_photos_select_own on storage.objects;
create policy plant_photos_select_own
on storage.objects
for select to authenticated
using (
  bucket_id = 'plant-photos'
  and (storage.foldername(name))[1] = auth.uid()::text
  and exists (
    select 1
    from public.plants p
    where p.id = ((storage.foldername(name))[2])::uuid
      and p.user_id = auth.uid()
  )
);

drop policy if exists plant_photos_insert_own on storage.objects;
create policy plant_photos_insert_own
on storage.objects
for insert to authenticated
with check (
  bucket_id = 'plant-photos'
  and (storage.foldername(name))[1] = auth.uid()::text
  and exists (
    select 1
    from public.plants p
    where p.id = ((storage.foldername(name))[2])::uuid
      and p.user_id = auth.uid()
  )
);

drop policy if exists plant_photos_update_own on storage.objects;
create policy plant_photos_update_own
on storage.objects
for update to authenticated
using (
  bucket_id = 'plant-photos'
  and (storage.foldername(name))[1] = auth.uid()::text
  and exists (
    select 1
    from public.plants p
    where p.id = ((storage.foldername(name))[2])::uuid
      and p.user_id = auth.uid()
  )
)
with check (
  bucket_id = 'plant-photos'
  and (storage.foldername(name))[1] = auth.uid()::text
  and exists (
    select 1
    from public.plants p
    where p.id = ((storage.foldername(name))[2])::uuid
      and p.user_id = auth.uid()
  )
);

drop policy if exists plant_photos_delete_own on storage.objects;
create policy plant_photos_delete_own
on storage.objects
for delete to authenticated
using (
  bucket_id = 'plant-photos'
  and (storage.foldername(name))[1] = auth.uid()::text
  and exists (
    select 1
    from public.plants p
    where p.id = ((storage.foldername(name))[2])::uuid
      and p.user_id = auth.uid()
  )
);
