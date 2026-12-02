-- Caught Ya! · photos.
-- Object paths in the private "snaps" bucket:
--   <room_id>/selfies/<player_id>.jpg   lobby selfie, the player's tag (R24)
--   <room_id>/<snap_id>.jpg             snap photo, uploaded after the snap event (R8)
--
-- A snap photo is readable exactly when its snaps row is (row-level security
-- on public.snaps): the snapper during the hunt, the room after the reveal.

drop policy "room members read snaps" on storage.objects;
drop policy "room members upload snaps" on storage.objects;

-- Path helpers. Return null instead of failing on unexpected paths.
create function public._path_room(p_name text) returns uuid
language plpgsql immutable as $$
begin
  return ((storage.foldername(p_name))[1])::uuid;
exception when others then
  return null;
end $$;

create function public._is_my_selfie_path(p_name text) returns boolean
language sql stable security definer set search_path = '' as $$
  select (storage.foldername(p_name))[2] = 'selfies'
     and storage.filename(p_name) = public.my_player_id(public._path_room(p_name))::text || '.jpg'
$$;

create function public._is_my_snap_path(p_name text) returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (
    select 1 from public.snaps s
    join public.players p on p.id = s.snapper_id
    join public.rounds r on r.id = s.round_id
    where p.user_id = auth.uid()
      and p_name = r.room_id::text || '/' || s.id::text || '.jpg'
  )
$$;

create policy "read room photos" on storage.objects for select using (
  bucket_id = 'snaps' and (
    ((storage.foldername(name))[2] = 'selfies' and public.is_room_member(public._path_room(name)))
    or exists (select 1 from public.snaps s where s.photo_path = storage.objects.name)
  )
);

create policy "upload own photos" on storage.objects for insert with check (
  bucket_id = 'snaps' and (public._is_my_selfie_path(name) or public._is_my_snap_path(name))
);

-- Retaking a selfie overwrites it.
create policy "replace own selfie" on storage.objects for update using (
  bucket_id = 'snaps' and public._is_my_selfie_path(name)
);

-- R13: the person in a photo (or its snapper) can delete it.
create policy "delete photos of me" on storage.objects for delete using (
  bucket_id = 'snaps' and exists (
    select 1 from public.snaps s
    join public.players p on p.id in (s.snapper_id, s.tagged_id)
    where p.user_id = auth.uid() and s.photo_path = storage.objects.name
  )
);

create function public.set_selfie(p_room uuid, p_path text) returns void
language plpgsql security definer set search_path = '' as $$
declare
  v_me uuid := public.my_player_id(p_room);
begin
  if v_me is null then raise exception 'not_in_room'; end if;
  if p_path <> p_room::text || '/selfies/' || v_me::text || '.jpg' then raise exception 'bad_path'; end if;
  update public.players set selfie_path = p_path where id = v_me;
end $$;

create function public.set_snap_photo(p_snap uuid, p_path text) returns void
language plpgsql security definer set search_path = '' as $$
begin
  if not public._is_my_snap_path(p_path)
     or p_path not like '%/' || p_snap::text || '.jpg' then
    raise exception 'bad_path';
  end if;
  update public.snaps set photo_path = p_path where id = p_snap and not removed;
end $$;

revoke execute on function public._path_room, public._is_my_selfie_path, public._is_my_snap_path
  from public, anon;
