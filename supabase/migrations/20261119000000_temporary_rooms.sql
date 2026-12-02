-- Caught Ya! · temporary rooms (MVP build order: rooms first, groups later).
-- Clients never write game tables directly; they call the RPCs below, which
-- check membership and server-owned deadlines (R8).

create extension if not exists pg_cron;

-- ---------------------------------------------------------------- tables

create table public.rooms (
  id            uuid primary key default gen_random_uuid(),
  code          text not null unique check (code ~ '^[A-Z0-9]{4,6}$'),
  host_user_id  uuid not null default auth.uid() references auth.users on delete cascade,
  status        text not null default 'lobby' check (status in ('lobby', 'playing', 'finished')),
  round_number  int  not null default 0,
  paused        boolean not null default false,
  created_at    timestamptz not null default now(),
  ended_at      timestamptz
);

create table public.players (
  id          uuid primary key default gen_random_uuid(),
  room_id     uuid not null references public.rooms on delete cascade,
  user_id     uuid not null default auth.uid() references auth.users on delete cascade,
  name        text not null check (length(name) between 1 and 24),
  selfie_path text,
  is_minor    boolean not null default false, -- 16 or 17 (R27)
  agreed_at   timestamptz,                    -- rules and consent card (R3)
  joined_at   timestamptz not null default now(),
  unique (room_id, user_id)
);

create table public.rounds (
  id               uuid primary key default gen_random_uuid(),
  room_id          uuid not null references public.rooms on delete cascade,
  number           int  not null check (number between 1 and 7),
  type             text not null check (type in ('who_wrote_it', 'most_likely_to')),
  prompt           text not null,
  double_points    boolean not null default false,
  phase            text not null default 'intro'
                   check (phase in ('intro', 'answer', 'hunt', 'reveal', 'vote', 'scoreboard')),
  phase_ends_at    timestamptz,
  author_player_id uuid references public.players on delete set null, -- hidden until reveal (see view)
  anonymous_answer text,
  unique (room_id, number)
);

-- Secret per-round data. Each player sees only their own row until the reveal.
create table public.roles (
  round_id  uuid not null references public.rounds on delete cascade,
  player_id uuid not null references public.players on delete cascade,
  role      text not null check (role in ('author', 'innocent', 'decoy', 'detective', 'accomplice', 'bodyguard', 'star_snapper')),
  primary key (round_id, player_id)
);

create table public.answers (
  round_id  uuid not null references public.rounds on delete cascade,
  player_id uuid not null references public.players on delete cascade,
  body      text not null check (length(body) between 1 and 120),
  primary key (round_id, player_id)
);

create table public.snaps (
  id         uuid primary key default gen_random_uuid(),
  round_id   uuid not null references public.rounds on delete cascade,
  snapper_id uuid not null references public.players on delete cascade,
  tagged_id  uuid not null references public.players on delete cascade,
  taken_at   timestamptz not null default now(), -- server time decides order
  photo_path text,                               -- uploaded after the event (R8)
  unclear    boolean not null default false,     -- face hint found no face (R22)
  removed    boolean not null default false,     -- removed by the person in it (R13)
  check (snapper_id <> tagged_id),
  unique (round_id, snapper_id, tagged_id)       -- three different players
);

create table public.lock_ins (
  round_id  uuid not null references public.rounds on delete cascade,
  player_id uuid not null references public.players on delete cascade,
  target_id uuid not null references public.players on delete cascade,
  locked_at timestamptz not null default now(),  -- changing resets it
  primary key (round_id, player_id)
);

create table public.votes (
  round_id uuid not null references public.rounds on delete cascade,
  voter_id uuid not null references public.players on delete cascade,
  snap_id  uuid not null references public.snaps on delete cascade,
  primary key (round_id, voter_id)
);

create table public.scores (
  round_id        uuid not null references public.rounds on delete cascade,
  player_id       uuid not null references public.players on delete cascade,
  points          int not null default 0,
  correct_guesses int not null default 0,
  funny_votes     int not null default 0,
  primary key (round_id, player_id)
);

create index on public.players (room_id);
create index on public.rounds (room_id);
create index on public.snaps (round_id);

-- --------------------------------------------------------------- helpers

create function public.my_player_id(p_room uuid) returns uuid
language sql stable security definer set search_path = '' as $$
  select id from public.players where room_id = p_room and user_id = auth.uid()
$$;

create function public.is_room_member(p_room uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.players where room_id = p_room and user_id = auth.uid())
$$;

create function public.round_room(p_round uuid) returns uuid
language sql stable security definer set search_path = '' as $$
  select room_id from public.rounds where id = p_round
$$;

create function public.round_revealed(p_round uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select phase in ('reveal', 'vote', 'scoreboard') from public.rounds where id = p_round
$$;

-- ------------------------------------------------------------------- RLS

alter table public.rooms    enable row level security;
alter table public.players  enable row level security;
alter table public.rounds   enable row level security;
alter table public.roles    enable row level security;
alter table public.answers  enable row level security;
alter table public.snaps    enable row level security;
alter table public.lock_ins enable row level security;
alter table public.votes    enable row level security;
alter table public.scores   enable row level security;

create policy "members read room" on public.rooms
  for select using (public.is_room_member(id));
create policy "members read players" on public.players
  for select using (public.is_room_member(room_id));
create policy "members read scores" on public.scores
  for select using (public.is_room_member(public.round_room(round_id)));
create policy "members read votes after vote" on public.votes
  for select using (public.is_room_member(public.round_room(round_id)));

-- Snaps are visible to the snapper during the hunt, and to the room after it.
create policy "read snaps" on public.snaps
  for select using (
    snapper_id = public.my_player_id(public.round_room(round_id))
    or (public.round_revealed(round_id) and public.is_room_member(public.round_room(round_id)))
  );

-- Secrets: own row always, everyone's after the reveal.
create policy "read roles" on public.roles
  for select using (
    player_id = public.my_player_id(public.round_room(round_id))
    or (public.round_revealed(round_id) and public.is_room_member(public.round_room(round_id)))
  );
create policy "read own answer" on public.answers
  for select using (player_id = public.my_player_id(public.round_room(round_id)));
create policy "read lock-ins" on public.lock_ins
  for select using (
    player_id = public.my_player_id(public.round_room(round_id))
    or (public.round_revealed(round_id) and public.is_room_member(public.round_room(round_id)))
  );

-- Rounds: the author column must stay hidden until the reveal, so clients
-- read rounds through this view instead of the table.
create policy "no direct round reads" on public.rounds for select using (false);

create view public.rounds_public with (security_invoker = false) as
  select r.id, r.room_id, r.number, r.type, r.prompt, r.double_points,
         r.phase, r.phase_ends_at, r.anonymous_answer,
         case when r.phase in ('reveal', 'vote', 'scoreboard') then r.author_player_id end
           as author_player_id
  from public.rounds r
  where public.is_room_member(r.room_id);

grant select on public.rounds_public to authenticated;

-- ------------------------------------------------------------------- RPCs

create function public.create_room(p_name text, p_is_minor boolean) returns public.rooms
language plpgsql security definer set search_path = '' as $$
declare
  v_room public.rooms;
  v_code text;
begin
  loop
    v_code := upper(substr(translate(encode(extensions.gen_random_bytes(6), 'base64'), '+/=01OIl', ''), 1, 5));
    exit when length(v_code) = 5
      and not exists (select 1 from public.rooms where code = v_code and status <> 'finished');
  end loop;
  insert into public.rooms (code) values (v_code) returning * into v_room;
  insert into public.players (room_id, name, is_minor) values (v_room.id, p_name, p_is_minor);
  return v_room;
end $$;

create function public.join_room(p_code text, p_name text, p_is_minor boolean) returns public.players
language plpgsql security definer set search_path = '' as $$
declare
  v_room public.rooms;
  v_player public.players;
begin
  select * into v_room from public.rooms where code = upper(p_code) and status = 'lobby';
  if v_room.id is null then raise exception 'room_not_found'; end if;
  if (select count(*) from public.players where room_id = v_room.id) >= 10 then
    raise exception 'room_full';
  end if;
  insert into public.players (room_id, name, is_minor) values (v_room.id, p_name, p_is_minor)
  on conflict (room_id, user_id) do update set name = excluded.name
  returning * into v_player;
  return v_player;
end $$;

create function public.agree_to_rules(p_room uuid) returns void
language sql security definer set search_path = '' as $$
  update public.players set agreed_at = now() where room_id = p_room and user_id = auth.uid()
$$;

-- A snap event during the hunt. The photo uploads afterwards (R8).
create function public.take_snap(p_round uuid, p_tagged uuid, p_unclear boolean default false)
returns public.snaps
language plpgsql security definer set search_path = '' as $$
declare
  v_round public.rounds;
  v_me uuid;
  v_snap public.snaps;
begin
  select * into v_round from public.rounds where id = p_round;
  v_me := public.my_player_id(v_round.room_id);
  if v_me is null then raise exception 'not_in_room'; end if;
  if v_round.phase <> 'hunt' or now() > v_round.phase_ends_at then raise exception 'too_late'; end if;
  if (select count(*) from public.snaps where round_id = p_round and snapper_id = v_me) >= 3 then
    raise exception 'three_snaps_max';
  end if;
  insert into public.snaps (round_id, snapper_id, tagged_id, unclear)
  values (p_round, v_me, p_tagged, p_unclear) returning * into v_snap;
  return v_snap;
end $$;

-- Lock-in unlocks only after three snaps of three different players (R25).
create function public.lock_in(p_round uuid, p_target uuid) returns public.lock_ins
language plpgsql security definer set search_path = '' as $$
declare
  v_round public.rounds;
  v_me uuid;
  v_row public.lock_ins;
begin
  select * into v_round from public.rounds where id = p_round;
  v_me := public.my_player_id(v_round.room_id);
  if v_me is null then raise exception 'not_in_room'; end if;
  if v_round.phase <> 'hunt' or now() > v_round.phase_ends_at then raise exception 'too_late'; end if;
  if (select count(distinct tagged_id) from public.snaps where round_id = p_round and snapper_id = v_me) < 3 then
    raise exception 'need_three_snaps';
  end if;
  if not exists (select 1 from public.snaps where round_id = p_round and snapper_id = v_me and tagged_id = p_target) then
    raise exception 'not_one_of_your_snaps';
  end if;
  if exists (select 1 from public.roles where round_id = p_round and player_id = v_me and role = 'accomplice')
     and p_target = v_round.author_player_id then
    raise exception 'accomplice_cannot_pick_author';
  end if;
  insert into public.lock_ins (round_id, player_id, target_id) values (p_round, v_me, p_target)
  on conflict (round_id, player_id) do update set target_id = excluded.target_id, locked_at = now()
  returning * into v_row;
  return v_row;
end $$;

create function public.submit_answer(p_round uuid, p_body text) returns void
language plpgsql security definer set search_path = '' as $$
declare
  v_round public.rounds;
  v_me uuid;
begin
  select * into v_round from public.rounds where id = p_round;
  v_me := public.my_player_id(v_round.room_id);
  if v_me is null then raise exception 'not_in_room'; end if;
  if v_round.phase <> 'answer' or now() > v_round.phase_ends_at then raise exception 'too_late'; end if;
  insert into public.answers (round_id, player_id, body) values (p_round, v_me, p_body)
  on conflict (round_id, player_id) do update set body = excluded.body;
end $$;

create function public.vote_funniest(p_round uuid, p_snap uuid) returns void
language plpgsql security definer set search_path = '' as $$
declare
  v_round public.rounds;
  v_me uuid;
begin
  select * into v_round from public.rounds where id = p_round;
  v_me := public.my_player_id(v_round.room_id);
  if v_me is null then raise exception 'not_in_room'; end if;
  if v_round.phase <> 'vote' then raise exception 'not_voting'; end if;
  if exists (select 1 from public.snaps where id = p_snap and snapper_id = v_me) then
    raise exception 'no_self_vote';
  end if;
  insert into public.votes (round_id, voter_id, snap_id) values (p_round, v_me, p_snap)
  on conflict (round_id, voter_id) do update set snap_id = excluded.snap_id;
end $$;

-- R13: remove a photo of yourself, no vote needed.
create function public.remove_my_photo(p_snap uuid) returns void
language sql security definer set search_path = '' as $$
  update public.snaps s set removed = true, photo_path = null
  from public.players p
  where s.id = p_snap and p.id = s.tagged_id and p.user_id = auth.uid()
$$;

-- ---------------------------------------------------------- retention

-- R27: photos tagged to 16/17-year-olds are deleted when the session ends.
-- R28: temporary room photos are deleted 24 hours after the session.
-- Storage files are removed by the advance-phase function when it ends a
-- session; this job is the safety net for the database rows.
select cron.schedule(
  'delete-expired-temporary-rooms',
  '15 * * * *',
  $$ delete from public.rooms where status = 'finished' and ended_at < now() - interval '24 hours' $$
);

-- --------------------------------------------------------------- realtime

-- rooms and players stream through Postgres changes. Rounds do not (the
-- author column is secret), so advance-phase broadcasts each phase change
-- on the channel "room:<room_id>" and clients re-read rounds_public.
alter publication supabase_realtime add table public.rooms, public.players;

-- ---------------------------------------------------------------- storage

insert into storage.buckets (id, name, public) values ('snaps', 'snaps', false)
on conflict (id) do nothing;

-- Object paths are "<room_id>/<snap_id>.jpg" and "<room_id>/selfies/<player_id>.jpg".
create policy "room members read snaps" on storage.objects
  for select using (
    bucket_id = 'snaps' and public.is_room_member(((storage.foldername(name))[1])::uuid)
  );
create policy "room members upload snaps" on storage.objects
  for insert with check (
    bucket_id = 'snaps' and public.is_room_member(((storage.foldername(name))[1])::uuid)
  );
