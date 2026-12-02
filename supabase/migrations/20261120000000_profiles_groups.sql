-- Caught Ya! · profiles and friend groups.
--
-- Profile: one per login. Name and selfie are set once and reused in every
-- room (the room still gets its own copy of the selfie, so room photo rules
-- and cleanup are unchanged).
--
-- Group: a saved crew with an invite code. Any member can start a game for
-- the group; the other members see it straight away and join with one tap.
--
-- Profile selfies live in the private "profiles" bucket at <user_id>.jpg.
-- People can see a profile only if they share a group or a room with it.

-- ---------------------------------------------------------------- tables

create table public.profiles (
  id          uuid primary key default auth.uid() references auth.users on delete cascade,
  name        text check (length(name) between 1 and 24),
  selfie_path text,
  updated_at  timestamptz not null default now()
);

create table public.groups (
  id             uuid primary key default gen_random_uuid(),
  name           text not null check (length(name) between 1 and 40),
  invite_code    text not null unique check (invite_code ~ '^[A-HJ-NP-Z2-9]{8}$'),
  created_by     uuid not null default auth.uid() references auth.users on delete cascade,
  created_at     timestamptz not null default now(),
  active_room_id uuid references public.rooms on delete set null
);

create table public.group_members (
  group_id  uuid not null references public.groups on delete cascade,
  user_id   uuid not null references auth.users on delete cascade,
  role      text not null default 'member' check (role in ('owner', 'member')),
  joined_at timestamptz not null default now(),
  primary key (group_id, user_id)
);

create index on public.group_members (user_id);

alter table public.rooms add column group_id uuid references public.groups on delete set null;

-- --------------------------------------------------------------- helpers

create function public.is_group_member(p_group uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (
    select 1 from public.group_members where group_id = p_group and user_id = auth.uid()
  )
$$;

-- True if the signed-in user shares a group or a room with p_user.
create function public._shares_with(p_user uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select p_user = auth.uid()
    or exists (
      select 1 from public.group_members a
      join public.group_members b on b.group_id = a.group_id
      where a.user_id = auth.uid() and b.user_id = p_user
    )
    or exists (
      select 1 from public.players a
      join public.players b on b.room_id = a.room_id
      where a.user_id = auth.uid() and b.user_id = p_user
    )
$$;

create function public._new_invite_code() returns text
language plpgsql volatile set search_path = '' as $$
declare
  v_alphabet constant text := 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
  v_code text;
begin
  loop
    v_code := '';
    for i in 1..8 loop
      v_code := v_code || substr(v_alphabet, 1 + floor(random() * length(v_alphabet))::int, 1);
    end loop;
    exit when not exists (select 1 from public.groups where invite_code = v_code);
  end loop;
  return v_code;
end $$;

revoke execute on function public._new_invite_code() from public, anon, authenticated;

-- ------------------------------------------------------------------- RLS

alter table public.profiles      enable row level security;
alter table public.groups        enable row level security;
alter table public.group_members enable row level security;

create policy "read shared profiles" on public.profiles
  for select using (public._shares_with(id));
create policy "create own profile" on public.profiles
  for insert with check (id = auth.uid());
create policy "edit own profile" on public.profiles
  for update using (id = auth.uid()) with check (id = auth.uid());

create policy "members read group" on public.groups
  for select using (public.is_group_member(id));
create policy "members read members" on public.group_members
  for select using (public.is_group_member(group_id));

-- Groups and memberships change only through the RPCs below.

-- ------------------------------------------------------- profile photos

insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('profiles', 'profiles', false, 2097152, array['image/jpeg'])
on conflict (id) do nothing;

create function public._profile_path_user(p_name text) returns uuid
language plpgsql immutable as $$
begin
  return (split_part(p_name, '.', 1))::uuid;
exception when others then
  return null;
end $$;

create policy "read shared profile photos" on storage.objects for select using (
  bucket_id = 'profiles' and public._shares_with(public._profile_path_user(name))
);
create policy "upload own profile photo" on storage.objects for insert with check (
  bucket_id = 'profiles' and name = auth.uid()::text || '.jpg'
);
create policy "replace own profile photo" on storage.objects for update using (
  bucket_id = 'profiles' and name = auth.uid()::text || '.jpg'
);
create policy "delete own profile photo" on storage.objects for delete using (
  bucket_id = 'profiles' and name = auth.uid()::text || '.jpg'
);

-- ------------------------------------------------------------------- RPCs

create function public.save_profile(p_name text, p_selfie_path text default null)
returns public.profiles
language plpgsql security definer set search_path = '' as $$
declare
  v public.profiles;
begin
  if auth.uid() is null then raise exception 'not_signed_in'; end if;
  if p_selfie_path is not null and p_selfie_path <> auth.uid()::text || '.jpg' then
    raise exception 'bad_path';
  end if;
  insert into public.profiles (id, name, selfie_path)
  values (auth.uid(), trim(p_name), p_selfie_path)
  on conflict (id) do update
    set name = excluded.name,
        selfie_path = coalesce(excluded.selfie_path, public.profiles.selfie_path),
        updated_at = now()
  returning * into v;
  return v;
end $$;

create function public.create_group(p_name text) returns public.groups
language plpgsql security definer set search_path = '' as $$
declare
  v public.groups;
begin
  if auth.uid() is null then raise exception 'not_signed_in'; end if;
  if (select count(*) from public.group_members where user_id = auth.uid()) >= 50 then
    raise exception 'too_many_groups';
  end if;
  insert into public.groups (name, invite_code)
  values (trim(p_name), public._new_invite_code())
  returning * into v;
  insert into public.group_members (group_id, user_id, role) values (v.id, auth.uid(), 'owner');
  return v;
end $$;

-- What an invite link shows before you join: the group's name and size.
create function public.group_preview(p_code text)
returns table (name text, members int, already_in boolean)
language sql stable security definer set search_path = '' as $$
  select g.name,
         (select count(*)::int from public.group_members m where m.group_id = g.id),
         public.is_group_member(g.id)
  from public.groups g where g.invite_code = upper(trim(p_code))
$$;

create function public.join_group(p_code text) returns public.groups
language plpgsql security definer set search_path = '' as $$
declare
  v public.groups;
begin
  if auth.uid() is null then raise exception 'not_signed_in'; end if;
  select * into v from public.groups where invite_code = upper(trim(p_code));
  if v.id is null then raise exception 'group_not_found'; end if;
  if (select count(*) from public.group_members where group_id = v.id) >= 30 then
    raise exception 'group_full';
  end if;
  insert into public.group_members (group_id, user_id) values (v.id, auth.uid())
  on conflict do nothing;
  return v;
end $$;

-- Leaving as the owner hands the group to the longest-standing member.
-- The last person out deletes it.
create function public.leave_group(p_group uuid) returns void
language plpgsql security definer set search_path = '' as $$
declare
  v_role text;
begin
  delete from public.group_members where group_id = p_group and user_id = auth.uid()
  returning role into v_role;
  if v_role is null then return; end if;
  if not exists (select 1 from public.group_members where group_id = p_group) then
    delete from public.groups where id = p_group;
  elsif v_role = 'owner' then
    update public.group_members set role = 'owner'
    where (group_id, user_id) = (
      select group_id, user_id from public.group_members
      where group_id = p_group order by joined_at limit 1
    );
  end if;
end $$;

create function public.rename_group(p_group uuid, p_name text) returns void
language plpgsql security definer set search_path = '' as $$
begin
  if not exists (
    select 1 from public.group_members
    where group_id = p_group and user_id = auth.uid() and role = 'owner'
  ) then raise exception 'not_owner'; end if;
  update public.groups set name = trim(p_name) where id = p_group;
end $$;

-- The signed-in user's groups, with the live game if there is one.
create function public.my_groups()
returns table (id uuid, name text, invite_code text, role text, members int,
               live_code text, live_status text)
language sql stable security definer set search_path = '' as $$
  select g.id, g.name, g.invite_code, m.role,
         (select count(*)::int from public.group_members x where x.group_id = g.id),
         r.code, r.status
  from public.group_members m
  join public.groups g on g.id = m.group_id
  left join public.rooms r on r.id = g.active_room_id and r.status <> 'finished'
  where m.user_id = auth.uid()
  order by g.created_at
$$;

-- Starts a game for the group, or returns the one already running so the
-- group never has two at once. The starter hosts it.
create function public.start_group_game(p_group uuid, p_is_minor boolean)
returns public.rooms
language plpgsql security definer set search_path = '' as $$
declare
  v_room public.rooms;
  v_name text;
begin
  if not public.is_group_member(p_group) then raise exception 'not_in_group'; end if;
  select r.* into v_room from public.groups g
  join public.rooms r on r.id = g.active_room_id
  where g.id = p_group and r.status <> 'finished'
  for update of g;
  if v_room.id is not null then
    if v_room.status = 'playing' and not public.is_room_member(v_room.id) then
      raise exception 'game_in_progress';
    end if;
    return v_room;
  end if;

  select name into v_name from public.profiles where id = auth.uid();
  if v_name is null then raise exception 'no_profile'; end if;
  v_room := public.create_room(v_name, p_is_minor);
  update public.rooms set group_id = p_group where id = v_room.id returning * into v_room;
  update public.groups set active_room_id = v_room.id where id = p_group;
  return v_room;
end $$;

-- Members' names and selfies for the group screen.
create function public.group_members_list(p_group uuid)
returns table (user_id uuid, name text, selfie_path text, role text)
language sql stable security definer set search_path = '' as $$
  select m.user_id, p.name, p.selfie_path, m.role
  from public.group_members m
  left join public.profiles p on p.id = m.user_id
  where m.group_id = p_group and public.is_group_member(p_group)
  order by m.joined_at
$$;

-- --------------------------------------------------------------- realtime

-- Members hear when a game starts (active_room_id changes).
alter publication supabase_realtime add table public.groups, public.group_members;
