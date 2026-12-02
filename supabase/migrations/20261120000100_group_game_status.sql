-- When a group's game starts or ends, touch the group row so members'
-- screens (listening to public.groups) refresh straight away. A finished
-- game is cleared, so the group can start a new one.

create function public._group_room_status() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if new.group_id is not null and new.status is distinct from old.status then
    update public.groups
    set active_room_id = case when new.status = 'finished' then null else new.id end
    where id = new.group_id and active_room_id = new.id;
  end if;
  return new;
end $$;

revoke execute on function public._group_room_status() from public, anon, authenticated;

create trigger group_room_status after update of status on public.rooms
for each row execute function public._group_room_status();

-- Two members tapping "Start a game" at once: the second joins the first's
-- room instead of landing in a room they aren't in.
create or replace function public.start_group_game(p_group uuid, p_is_minor boolean)
returns public.rooms
language plpgsql security definer set search_path = '' as $$
declare
  v_room public.rooms;
  v_name text;
begin
  if not public.is_group_member(p_group) then raise exception 'not_in_group'; end if;
  select name into v_name from public.profiles where id = auth.uid();
  if v_name is null then raise exception 'no_profile'; end if;

  select r.* into v_room from public.groups g
  join public.rooms r on r.id = g.active_room_id
  where g.id = p_group and r.status <> 'finished'
  for update of g;
  if v_room.id is not null then
    if not public.is_room_member(v_room.id) then
      if v_room.status <> 'lobby' then raise exception 'game_in_progress'; end if;
      perform public.join_room(v_room.code, v_name, p_is_minor);
    end if;
    return v_room;
  end if;

  v_room := public.create_room(v_name, p_is_minor);
  update public.rooms set group_id = p_group where id = v_room.id returning * into v_room;
  update public.groups set active_room_id = v_room.id where id = p_group;
  return v_room;
end $$;
