-- Caught Ya! · server phase machine.
-- advance_phase() owns round order, deadlines, author picks, role deals and
-- scoring. It mirrors lib/game/rules.dart and lib/game/scoring.dart; the
-- Dart tests in test/game_rules_test.dart are the spec for both.

-- --------------------------------------------------------------- prompts

create table public.prompts (
  id   serial primary key,
  kind text not null check (kind in ('who_wrote_it', 'most_likely_to')),
  body text not null unique
);
alter table public.prompts enable row level security;

insert into public.prompts (kind, body) values
  ('who_wrote_it', 'What is your most useless talent?'),
  ('who_wrote_it', 'What food do you secretly think is overrated?'),
  ('who_wrote_it', 'What would you do with a free afternoon and no phone?'),
  ('who_wrote_it', 'What is the pettiest thing that still annoys you?'),
  ('who_wrote_it', 'Which fictional world would you move to?'),
  ('who_wrote_it', 'What song do you skip every single time?'),
  ('who_wrote_it', 'What is a hill you would die on?'),
  ('who_wrote_it', 'What is the worst gift you pretended to love?'),
  ('most_likely_to', 'Most likely to cry at a cartoon'),
  ('most_likely_to', 'Most likely to get lost in their own neighbourhood'),
  ('most_likely_to', 'Most likely to start a dance-off'),
  ('most_likely_to', 'Most likely to befriend a stranger''s dog'),
  ('most_likely_to', 'Most likely to forget why they walked into a room'),
  ('most_likely_to', 'Most likely to win a staring contest'),
  ('most_likely_to', 'Most likely to laugh at their own joke first'),
  ('most_likely_to', 'Most likely to survive a zombie movie');

-- ----------------------------------------------------------- role extras

-- Detective: a player who is cleared. Accomplice: the author.
alter table public.roles add column info uuid references public.players on delete set null;
-- Bodyguard: the player they protect.
alter table public.roles add column protects uuid references public.players on delete set null;

create function public.bodyguard_protect(p_round uuid, p_target uuid) returns void
language plpgsql security definer set search_path = '' as $$
declare
  v_round public.rounds;
  v_me uuid;
begin
  select * into v_round from public.rounds where id = p_round;
  v_me := public.my_player_id(v_round.room_id);
  if v_round.phase <> 'hunt' or now() > v_round.phase_ends_at then raise exception 'too_late'; end if;
  update public.roles set protects = p_target
  where round_id = p_round and player_id = v_me and role = 'bodyguard' and protects is null;
end $$;

-- ---------------------------------------------------------------- helpers

create function public._add_score(p_round uuid, p_player uuid, p_points int,
                                  p_correct int default 0, p_funny int default 0)
returns void language sql security definer set search_path = '' as $$
  insert into public.scores (round_id, player_id, points, correct_guesses, funny_votes)
  values (p_round, p_player, p_points, p_correct, p_funny)
  on conflict (round_id, player_id) do update set
    points          = public.scores.points + excluded.points,
    correct_guesses = public.scores.correct_guesses + excluded.correct_guesses,
    funny_votes     = public.scores.funny_votes + excluded.funny_votes
$$;

-- Phase lengths in seconds; null = the host moves on.
create function public._phase_seconds(p_type text, p_phase text) returns int
language sql immutable as $$
  select case p_phase
    when 'intro'  then 8
    when 'answer' then 45
    when 'hunt'   then case when p_type = 'who_wrote_it' then 90 else 30 end
    when 'vote'   then 20
    else null
  end
$$;

create function public._start_round(p_room uuid, p_number int) returns void
language plpgsql security definer set search_path = '' as $$
declare
  v_type text := case when p_number % 2 = 1 then 'who_wrote_it' else 'most_likely_to' end;
  v_prompt text;
begin
  select body into v_prompt from public.prompts p
  where p.kind = v_type
    and p.body not in (select prompt from public.rounds where room_id = p_room)
  order by random() limit 1;
  if v_prompt is null then
    select body into v_prompt from public.prompts where kind = v_type order by random() limit 1;
  end if;

  insert into public.rounds (room_id, number, type, prompt, double_points, phase, phase_ends_at)
  values (p_room, p_number, v_type, v_prompt, p_number = 7, 'intro',
          now() + make_interval(secs => public._phase_seconds(v_type, 'intro')));
  update public.rooms set status = 'playing', round_number = p_number where id = p_room;
end $$;

-- End of the answer phase: pick the author among players who answered,
-- preferring anyone not yet picked (R15), reveal their answer cleaned (R18),
-- then deal roles for the hunt.
create function public._pick_author_and_deal(p_round uuid) returns void
language plpgsql security definer set search_path = '' as $$
declare
  v_round public.rounds;
  v_author uuid;
  v_body text;
  v_count int;
  v_roles text[];
  v_player record;
  v_i int := 0;
begin
  select * into v_round from public.rounds where id = p_round;

  select a.player_id, a.body into v_author, v_body
  from public.answers a
  where a.round_id = p_round
  order by (a.player_id in (select r.author_player_id from public.rounds r
                            where r.room_id = v_round.room_id and r.author_player_id is not null)),
           random()
  limit 1;

  if v_author is null then
    -- Nobody answered: fall back to a random player with a stock answer.
    select id into v_author from public.players where room_id = v_round.room_id order by random() limit 1;
    v_body := 'i can whistle with my mouth closed';
  end if;

  v_body := regexp_replace(regexp_replace(lower(trim(v_body)), '\s+', ' ', 'g'), '[!?.]+$', '');
  update public.rounds set author_player_id = v_author, anonymous_answer = v_body where id = p_round;
  -- Only the author can read their own row, so this tells them privately.
  insert into public.roles (round_id, player_id, role) values (p_round, v_author, 'author');

  select count(*) into v_count from public.players where room_id = v_round.room_id;
  v_roles := array_remove(array[
    case when v_count >= 4 then 'decoy' end,
    case when v_count >= 5 then 'detective' end,
    case when v_count >= 6 then 'accomplice' end,
    case when v_count >= 7 then 'bodyguard' end,
    case when v_count >= 8 then 'star_snapper' end
  ], null);

  for v_player in
    select id from public.players where room_id = v_round.room_id and id <> v_author order by random()
  loop
    v_i := v_i + 1;
    insert into public.roles (round_id, player_id, role, info)
    values (
      p_round, v_player.id,
      coalesce(v_roles[v_i], 'innocent'),
      case v_roles[v_i]
        when 'accomplice' then v_author
        when 'detective' then (select p.id from public.players p
                               where p.room_id = v_round.room_id and p.id not in (v_author, v_player.id)
                               order by random() limit 1)
      end
    );
  end loop;
end $$;

-- Resolved guesses at the end of a hunt: needs three snaps of three players;
-- the lock-in if made, otherwise the last snap.
create function public._guesses(p_round uuid)
returns table (player_id uuid, target_id uuid, locked_at timestamptz)
language sql stable security definer set search_path = '' as $$
  select p.id,
         coalesce(li.target_id,
                  (select s.tagged_id from public.snaps s
                   where s.round_id = p_round and s.snapper_id = p.id
                   order by s.taken_at desc limit 1)),
         coalesce(li.locked_at, 'infinity'::timestamptz)
  from public.players p
  join public.rounds r on r.id = p_round and r.room_id = p.room_id
  left join public.lock_ins li on li.round_id = p_round and li.player_id = p.id
  where (select count(distinct s.tagged_id) from public.snaps s
         where s.round_id = p_round and s.snapper_id = p.id) >= 3
$$;

create function public._score_hunt(p_round uuid) returns void
language plpgsql security definer set search_path = '' as $$
declare
  v_round public.rounds;
  v_author uuid;
  v_bodyguard uuid;
  v_bodyguard_hit boolean;
  v_accomplice uuid;
  v_first uuid;
  v_wrong int := 0;
  v_top int;
  g record;
begin
  select * into v_round from public.rounds where id = p_round;
  v_author := v_round.author_player_id;

  -- Everyone gets a row so the scoreboard shows zeros.
  insert into public.scores (round_id, player_id)
  select p_round, id from public.players where room_id = v_round.room_id
  on conflict do nothing;

  if v_round.type = 'who_wrote_it' then
    select r.player_id, r.protects = v_author into v_bodyguard, v_bodyguard_hit
    from public.roles r where r.round_id = p_round and r.role = 'bodyguard';
    v_bodyguard_hit := coalesce(v_bodyguard_hit, false);
    select r.player_id into v_accomplice from public.roles r
    where r.round_id = p_round and r.role = 'accomplice';

    select gu.player_id into v_first from public._guesses(p_round) gu
    where gu.player_id <> v_author and gu.target_id = v_author order by gu.locked_at limit 1;

    for g in
      select gu.player_id, gu.target_id,
             coalesce((select r.role from public.roles r
                       where r.round_id = p_round and r.player_id = gu.player_id), 'innocent') as role,
             coalesce((select r.role from public.roles r
                       where r.round_id = p_round and r.player_id = gu.target_id), 'innocent') as target_role
      from public._guesses(p_round) gu
      where gu.player_id <> v_author
    loop
      if g.target_id = v_author then
        perform public._add_score(p_round, g.player_id,
          (case when v_bodyguard_hit then 1 else 3 end)
          + (case when g.role = 'detective' then 1 else 0 end)
          + (case when g.player_id = v_first then 1 else 0 end), 1);
      else
        v_wrong := v_wrong + 1;
        perform public._add_score(p_round, v_author, 2);
        if g.role = 'detective' then perform public._add_score(p_round, g.player_id, -1); end if;
        if g.target_role = 'decoy' then
          perform public._add_score(p_round, g.target_id, 2);
          perform public._add_score(p_round, g.player_id, -1);
        else
          perform public._add_score(p_round, g.target_id, 1);
        end if;
      end if;
    end loop;

    if v_bodyguard_hit then perform public._add_score(p_round, v_bodyguard, 2); end if;
    if v_accomplice is not null then perform public._add_score(p_round, v_accomplice, v_wrong); end if;
    if v_round.double_points then
      update public.scores set points = points * 2 where round_id = p_round;
    end if;

  else -- most_likely_to
    select max(c) into v_top from (
      select count(*) c from public._guesses(p_round) gu group by gu.target_id) t;
    if v_top is null then return; end if;

    -- +2 for picking a most-voted player
    perform public._add_score(p_round, gu.player_id, 2, 1)
    from public._guesses(p_round) gu
    where gu.target_id in (select g2.target_id from public._guesses(p_round) g2
                           group by g2.target_id having count(*) = v_top);
    -- +1 for not being picked at all
    perform public._add_score(p_round, p.id, 1)
    from public.players p
    where p.room_id = v_round.room_id
      and p.id not in (select g3.target_id from public._guesses(p_round) g3);
    -- Most voted score 0 for the round
    update public.scores set points = 0
    where round_id = p_round
      and player_id in (select g4.target_id from public._guesses(p_round) g4
                        group by g4.target_id having count(*) = v_top);
  end if;
end $$;

create function public._score_vote(p_round uuid) returns void
language plpgsql security definer set search_path = '' as $$
declare
  v_top int;
begin
  select max(c) into v_top from (
    select count(*) c from public.votes v
    join public.snaps s on s.id = v.snap_id and s.snapper_id <> v.voter_id
    where v.round_id = p_round group by v.snap_id) t;
  if v_top is null then return; end if;

  perform public._add_score(
    p_round, s.snapper_id,
    case when exists (select 1 from public.roles r where r.round_id = p_round
                      and r.player_id = s.snapper_id and r.role = 'star_snapper') then 4 else 2 end,
    0, 1)
  from public.snaps s
  where s.id in (select v.snap_id from public.votes v
                 join public.snaps s2 on s2.id = v.snap_id and s2.snapper_id <> v.voter_id
                 where v.round_id = p_round group by v.snap_id having count(*) = v_top);
end $$;

-- R27: at session end, photos of 16/17-year-olds are removed.
create function public._end_session(p_room uuid) returns void
language plpgsql security definer set search_path = '' as $$
begin
  update public.snaps s set photo_path = null, removed = true
  from public.players p, public.rounds r
  where s.tagged_id = p.id and p.is_minor and s.round_id = r.id and r.room_id = p_room;
  update public.rooms set status = 'finished', ended_at = now() where id = p_room;
end $$;

-- ------------------------------------------------------------ advance

-- Moves the room on one phase. The host may call it any time; anyone may
-- call it once the deadline has passed. p_expected_phase makes duplicate
-- calls (several phones hitting the same deadline) harmless.
create function public.advance_phase(p_room uuid, p_expected_phase text default null)
returns void language plpgsql security definer set search_path = '' as $$
declare
  v_room public.rooms;
  v_round public.rounds;
  v_is_host boolean;
  v_next text;
  v_order text[];
begin
  select * into v_room from public.rooms where id = p_room for update;
  if v_room.id is null or not public.is_room_member(p_room) then raise exception 'not_in_room'; end if;
  v_is_host := v_room.host_user_id = auth.uid();

  if v_room.status = 'lobby' then
    if not v_is_host then raise exception 'host_only'; end if;
    if (select count(*) from public.players where room_id = p_room) < 4 then
      raise exception 'need_four_players';
    end if;
    perform public._start_round(p_room, 1);
  elsif v_room.status = 'finished' then
    return;
  else
    if v_room.paused then raise exception 'paused'; end if;
    select * into v_round from public.rounds where room_id = p_room and number = v_room.round_number;
    if p_expected_phase is not null and v_round.phase <> p_expected_phase then return; end if;
    if not v_is_host and (v_round.phase_ends_at is null or now() < v_round.phase_ends_at) then
      raise exception 'not_yet';
    end if;

    v_order := case when v_round.type = 'who_wrote_it'
      then array['intro', 'answer', 'hunt', 'reveal', 'vote', 'scoreboard']
      else array['intro', 'hunt', 'reveal', 'vote', 'scoreboard'] end;
    v_next := v_order[array_position(v_order, v_round.phase) + 1];

    if v_next is null then
      if v_room.round_number >= 7 then
        perform public._end_session(p_room);
      else
        perform public._start_round(p_room, v_room.round_number + 1);
      end if;
    else
      if v_round.phase = 'answer' then perform public._pick_author_and_deal(v_round.id); end if;
      if v_round.phase = 'hunt'   then perform public._score_hunt(v_round.id); end if;
      if v_round.phase = 'vote'   then perform public._score_vote(v_round.id); end if;
      update public.rounds set
        phase = v_next,
        phase_ends_at = now() + make_interval(secs => public._phase_seconds(v_round.type, v_next))
      where id = v_round.id;
    end if;
  end if;

  -- Tell every phone to re-read. Public topic: the payload holds no secrets.
  perform realtime.send(jsonb_build_object('at', now()), 'phase', 'room:' || p_room, false);
end $$;

-- R17: any player can pause or resume for everyone. Resuming restarts the
-- current phase timer from full length.
create function public.set_paused(p_room uuid, p_paused boolean) returns void
language plpgsql security definer set search_path = '' as $$
declare
  v_room public.rooms;
begin
  if not public.is_room_member(p_room) then raise exception 'not_in_room'; end if;
  update public.rooms set paused = p_paused where id = p_room returning * into v_room;
  if not p_paused then
    update public.rounds set phase_ends_at =
      now() + make_interval(secs => public._phase_seconds(type, phase))
    where room_id = p_room and number = v_room.round_number and phase_ends_at is not null;
  end if;
  perform realtime.send(jsonb_build_object('at', now()), 'phase', 'room:' || p_room, false);
end $$;

-- Internal helpers are not callable by clients.
revoke execute on function public._add_score, public._phase_seconds, public._start_round,
  public._pick_author_and_deal, public._guesses, public._score_hunt, public._score_vote,
  public._end_session from public, anon, authenticated;
