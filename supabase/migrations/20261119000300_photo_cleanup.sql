-- Caught Ya! · photo file cleanup (R27, R28).
--
-- Storage files can only be deleted through the Storage API (direct deletes
-- from storage.objects are blocked so files are never orphaned). So:
--   1. photos_to_delete() lists the files that must go;
--   2. the cleanup-photos Edge Function deletes them via the Storage API;
--   3. pg_cron calls it every 15 minutes, and _end_session calls it at once.
--
-- The function URL and its shared secret live in Vault, set per environment:
--   select vault.create_secret('<functions url>/cleanup-photos', 'cleanup_url');
--   select vault.create_secret('<random secret>', 'cleanup_secret');
-- (supabase/seed.sql sets them for local development.)

create extension if not exists pg_net;

-- Files to delete, oldest rooms first:
--   * every file of a temporary room 24 h after it finished (R28)
--   * every file of a room abandoned for 36 h without finishing
--   * every file whose room no longer exists (orphans)
--   * in finished rooms, the selfie and every snap of a 16/17-year-old (R27)
--   * files of snaps that were removed (R13) but whose delete didn't land
create function public.photos_to_delete(p_limit int default 500)
returns table (name text, reason text)
language sql stable security definer set search_path = '' as $$
  with f as (
    select o.name,
           public._path_room(o.name) as room_id,
           -- Snap paths have no second folder, so compare with coalesce:
           -- a NULL here would silently drop every snap file from the list.
           coalesce((storage.foldername(o.name))[2] = 'selfies', false) as is_selfie,
           -- "<id>.jpg" → snap id or player id
           nullif(regexp_replace(storage.filename(o.name), '\.jpg$', ''), '') as file_id
    from storage.objects o
    where o.bucket_id = 'snaps'
  )
  select f.name,
         case
           when r.id is null then 'orphan'
           when r.status = 'finished' and r.ended_at < now() - interval '24 hours' then 'expired'
           when r.status <> 'finished' and r.created_at < now() - interval '36 hours' then 'abandoned'
           when s.removed then 'removed'
           else 'minor'
         end
  from f
  left join public.rooms r on r.id = f.room_id
  left join public.snaps s on not f.is_selfie and s.id::text = f.file_id
  left join public.players tagged on tagged.id = s.tagged_id
  left join public.players selfie_of on f.is_selfie and selfie_of.id::text = f.file_id
  where r.id is null
     or (r.status = 'finished' and r.ended_at < now() - interval '24 hours')
     or (r.status <> 'finished' and r.created_at < now() - interval '36 hours')
     or s.removed
     or (r.status = 'finished' and (tagged.is_minor or selfie_of.is_minor))
  order by r.ended_at nulls first
  limit p_limit
$$;

revoke execute on function public.photos_to_delete from public, anon, authenticated;
grant execute on function public.photos_to_delete to service_role;

-- Room rows go once their files are gone (files first, so nothing is orphaned).
create function public.delete_expired_rooms() returns int
language sql security definer set search_path = '' as $$
  with gone as (
    delete from public.rooms r
    where ((r.status = 'finished' and r.ended_at < now() - interval '24 hours')
        or (r.status <> 'finished' and r.created_at < now() - interval '36 hours'))
      and not exists (select 1 from storage.objects o
                      where o.bucket_id = 'snaps' and o.name like r.id::text || '/%')
    returning 1
  )
  select count(*)::int from gone
$$;

revoke execute on function public.delete_expired_rooms from public, anon, authenticated;
grant execute on function public.delete_expired_rooms to service_role;

-- Fire-and-forget call to the cleanup function. Does nothing until Vault is set.
create function public._kick_cleanup() returns void
language plpgsql security definer set search_path = '' as $$
declare
  v_url text;
  v_secret text;
begin
  select decrypted_secret into v_url from vault.decrypted_secrets where name = 'cleanup_url';
  select decrypted_secret into v_secret from vault.decrypted_secrets where name = 'cleanup_secret';
  if v_url is null or v_secret is null then return; end if;
  perform net.http_post(
    url := v_url,
    headers := jsonb_build_object('Content-Type', 'application/json', 'x-cleanup-secret', v_secret),
    body := '{}'::jsonb,
    timeout_milliseconds := 30000
  );
end $$;

revoke execute on function public._kick_cleanup from public, anon, authenticated;

-- Replace the rows-only job from the first migration.
select cron.unschedule('delete-expired-temporary-rooms');
select cron.schedule('cleanup-photos', '*/15 * * * *', $$ select public._kick_cleanup() $$);

-- Session end now also kicks the cleanup, so minors' photos go within seconds.
create or replace function public._end_session(p_room uuid) returns void
language plpgsql security definer set search_path = '' as $$
begin
  update public.snaps s set photo_path = null, removed = true
  from public.players p, public.rounds r
  where s.tagged_id = p.id and p.is_minor and s.round_id = r.id and r.room_id = p_room;
  update public.players set selfie_path = null where room_id = p_room and is_minor;
  update public.rooms set status = 'finished', ended_at = now() where id = p_room;
  perform public._kick_cleanup();
end $$;
