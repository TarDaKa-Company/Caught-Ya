-- Caught Ya! · session titles for the album cover (PRD "Titles").
-- Champion is worked out on the phone from the scores (same tie-breaks as
-- lib/game/scoring.dart rankStandings). The rest need data players can't
-- see directly (everyone's guesses), so the server computes them.
--
-- Ties share a player title. A title with nobody qualifying (e.g. no wrong
-- guesses all night) is left out.

create function public.session_titles(p_room uuid)
returns table (title text, player_id uuid, snap_id uuid, count int)
language plpgsql stable security definer set search_path = '' as $$
begin
  if not public.is_room_member(p_room) then raise exception 'not_in_room'; end if;
  if (select status from public.rooms where id = p_room) <> 'finished' then
    raise exception 'not_finished';
  end if;

  return query
  with players as (
    select id from public.players where room_id = p_room
  ),
  rounds as (
    select id, type, author_player_id from public.rounds where room_id = p_room
  ),
  -- Ghost: snapped the fewest times (every snap event counts).
  snapped as (
    select p.id, count(s.id)::int as n
    from players p
    left join public.snaps s on s.tagged_id = p.id and s.round_id in (select id from rounds)
    group by p.id
  ),
  -- Wrong Who Wrote It guesses: who was wrongly named, and which author fooled them.
  wrong as (
    select g.target_id, r.author_player_id
    from rounds r, public._guesses(r.id) g
    where r.type = 'who_wrote_it'
      and g.player_id <> r.author_player_id
      and g.target_id <> r.author_player_id
  ),
  fall_guy as (
    select target_id as id, count(*)::int as n from wrong group by target_id
  ),
  mastermind as (
    select author_player_id as id, count(*)::int as n from wrong group by author_player_id
  ),
  -- Photo of the Night: the snap still in the album with the most votes.
  photo_votes as (
    select v.snap_id as id, count(*)::int as n
    from public.votes v
    join public.snaps s on s.id = v.snap_id and not s.removed
    join public.players tp on tp.id = s.tagged_id and not tp.is_minor
    where v.round_id in (select id from rounds)
    group by v.snap_id
  )
  select 'ghost', id, null::uuid, n from snapped where n = (select min(n) from snapped)
  union all
  select 'fall_guy', id, null, n from fall_guy where n = (select max(n) from fall_guy)
  union all
  select 'mastermind', id, null, n from mastermind where n = (select max(n) from mastermind)
  union all
  -- One photo wins: most votes, then the earliest snap. (Player titles can
  -- be shared; a photo title can't sensibly go to six photos.)
  (select 'photo_of_the_night', s.snapper_id, pv.id, pv.n
   from photo_votes pv join public.snaps s on s.id = pv.id
   order by pv.n desc, s.taken_at asc
   limit 1);
end $$;

revoke execute on function public.session_titles from public, anon;
