-- Churchillion update 6: Dawg Party v2.
--   * host settings: starting lives (1-5), heart earning on/off, dawg timer (short / normal / long)
--   * host can kick players any time (kicked players can't rejoin that room)
--   * after a bark the dawg moves on to the next player; the prompt changes after 2 barks, when the dawg
--     gets back around to the player who got barked at, or after a long run with no barks
--   * hearts are much harder to earn (only Bedrock and rarer answers count, and each heart costs more)
--   * "hot" warning in the last 5 seconds before a bark, and live typing so everyone sees the holder type
-- Run AFTER 5-party-admin.sql: Supabase → SQL Editor → New query → paste this whole file → Run. Safe to run again.

alter table public.party_rooms add column if not exists cfg jsonb not null default '{"lives":2,"earn":true,"fuse":"normal"}'::jsonb;
alter table public.party_rooms add column if not exists p_pops int not null default 0;          -- barks on the current prompt
alter table public.party_rooms add column if not exists p_victim bigint;                         -- first player barked at on this prompt
alter table public.party_rooms add column if not exists p_answers int not null default 0;        -- answers on this prompt
alter table public.party_rooms add column if not exists p_started timestamptz;
alter table public.party_rooms add column if not exists typing text;
alter table public.party_rooms add column if not exists typing_at timestamptz;
alter table public.party_rooms add column if not exists kicked bigint[] not null default '{}';
alter table public.party_members add column if not exists earned int not null default 0;         -- hearts earned this game

------------------------------------------------------------------ rules
create or replace function public._party_rules() returns json language sql immutable as $$
  select json_build_object('max_players', 6, 'min_players', 2, 'max_hearts', 5, 'hot_secs', 5, 'break_secs', 3,
    'bone', json_build_array(0, 0, 10, 25, 50), 'heart_cost', 100, 'heart_cost_step', 50,
    'fuse', json_build_object(
      'short',  json_build_object('min', 6,  'max', 15, 'safety', 6),
      'normal', json_build_object('min', 10, 'max', 30, 'safety', 8),
      'long',   json_build_object('min', 20, 'max', 45, 'safety', 10)))
$$;
create or replace function public._party_cfg(p jsonb) returns jsonb language sql immutable as $$
  select jsonb_build_object(
    'lives', case when (p->>'lives') ~ '^[1-5]$' then (p->>'lives')::int else 2 end,
    'earn', coalesce((p->>'earn')::boolean, true),
    'fuse', case when p->>'fuse' in ('short', 'normal', 'long') then p->>'fuse' else 'normal' end)
$$;
create or replace function public._party_fuse(p_cfg jsonb) returns interval language sql volatile as $$
  select make_interval(secs => (f->>'min')::numeric + random() * ((f->>'max')::numeric - (f->>'min')::numeric))
  from (select public._party_rules()::jsonb->'fuse'->(public._party_cfg(p_cfg)->>'fuse') f) x
$$;
create or replace function public._party_safety(p_cfg jsonb) returns interval language sql immutable as $$
  select make_interval(secs => (public._party_rules()::jsonb->'fuse'->(public._party_cfg(p_cfg)->>'fuse')->>'safety')::numeric)
$$;
-- bones needed for the next heart: 100, then 150, 200…
create or replace function public._party_need(earned int) returns int language sql immutable as $$
  select 100 + 50 * coalesce(earned, 0)
$$;

------------------------------------------------------------------ state
create or replace function public._party_hot(r public.party_rooms) returns boolean language sql stable as $$
  select r.status = 'playing' and now() >= r.turn_started and r.fuse_ends - now() < interval '5 seconds'
$$;
create or replace function public._party_typing(r public.party_rooms) returns text language sql stable as $$
  select case when r.status = 'playing' and r.typing_at > now() - interval '6 seconds' then r.typing end
$$;

create or replace function public._party_state(p_code text, p_pid bigint) returns json
language sql stable security definer set search_path = public as $$
  select json_build_object(
    'code', r.code, 'host', (select username from players where id = r.host), 'status', r.status, 'ver', r.ver,
    'game_no', r.game_no, 'prompts', r.prompts, 'pidx', r.pidx,
    'turn', (select username from players where id = r.turn),
    'turn_started', (extract(epoch from r.turn_started) * 1000)::bigint,
    'public', r.public, 'cfg', public._party_cfg(r.cfg),
    'p_pops', r.p_pops, 'victim', (select username from players where id = r.p_victim),
    'hot', public._party_hot(r), 'typing', public._party_typing(r),
    'now', (extract(epoch from now()) * 1000)::bigint,
    'said', r.said, 'ev', r.ev,
    'winner', (select username from players where id = r.winner),
    'me', (select username from players where id = p_pid),
    'rules', public._party_rules(),
    'members', (select json_agg(json_build_object(
        'name', p.username, 'equipped', p.equipped, 'seat', m.seat, 'hearts', m.hearts, 'bone', m.bone,
        'need', public._party_need(m.earned), 'earned', m.earned,
        'alive', m.alive, 'playing', m.playing, 'out_order', m.out_order, 'answers', m.answers, 'points', m.points,
        'best_ti', m.best_ti, 'best_name', m.best_name, 'host', m.player_id = r.host)
      order by m.seat, m.joined_at)
      from party_members m join players p on p.id = m.player_id where m.code = r.code))
  from party_rooms r where r.code = p_code
$$;

create or replace function public._party_member(p_token text, p_code text) returns bigint
language plpgsql security definer set search_path = public as $$
declare pid bigint := public._pid(p_token);
begin
  if not exists (select 1 from party_members where code = upper(p_code) and player_id = pid) then
    if exists (select 1 from party_rooms where code = upper(p_code) and pid = any(kicked)) then
      raise exception 'The host removed you from that room';
    end if;
    raise exception 'You''re not in that room';
  end if;
  return pid;
end $$;

-- Starts a fresh prompt. p_turn gets the dawg after a short pause (p_wait).
create or replace function public._party_new_prompt(c text, p_turn bigint, p_wait interval, p_keep_fuse boolean) returns void
language plpgsql security definer set search_path = public as $$
declare r party_rooms;
begin
  select * into r from party_rooms where code = c;
  update party_rooms set pidx = pidx + 1, said = '[]'::jsonb, p_pops = 0, p_victim = null, p_answers = 0,
    p_started = now() + p_wait, turn = p_turn, turn_started = now() + p_wait, typing = null,
    fuse_ends = case when p_keep_fuse then greatest(fuse_ends, now() + p_wait + public._party_safety(r.cfg))
                     else now() + p_wait + public._party_fuse(r.cfg) end,
    ver = ver + 1, touched_at = now()
  where code = c;
  update party_rooms set turn_ends = fuse_ends where code = c;
end $$;

-- Takes a player out of the room (left or kicked). Mid-game that counts as being knocked out.
create or replace function public._party_drop(c text, pid bigint, why text) returns void
language plpgsql security definer set search_path = public as $$
declare r party_rooms; s int;
begin
  select * into r from party_rooms where code = c for update;
  if not found then return; end if;
  select seat into s from party_members where code = c and player_id = pid;
  if r.status = 'playing' and exists (select 1 from party_members where code = c and player_id = pid and alive) then
    update party_members set alive = false, hearts = 0,
      out_order = (select coalesce(max(out_order), 0) + 1 from party_members where code = c) where code = c and player_id = pid;
    perform public._party_ev(c, jsonb_build_object('k', why, 'who', (select username from players where id = pid)));
    if not public._party_check_win(c) then
      if r.turn = pid then
        update party_rooms set turn = public._party_next(c, s), typing = null,
          fuse_ends = greatest(fuse_ends, now() + public._party_safety(r.cfg)), turn_started = now() where code = c;
        update party_rooms set turn_ends = fuse_ends where code = c;
      end if;
      if r.p_victim = pid then update party_rooms set p_victim = null where code = c; end if;
    end if;
  elsif why = 'kick' then
    perform public._party_ev(c, jsonb_build_object('k', why, 'who', (select username from players where id = pid)));
  end if;
  delete from party_members where code = c and player_id = pid;
  update party_rooms set ver = ver + 1, touched_at = now() where code = c;
end $$;

create or replace function public.party_leave(p_token text, p_code text) returns void
language plpgsql security definer set search_path = public as $$
declare pid bigint := public._pid(p_token); c text := upper(p_code);
begin
  perform public._party_drop(c, pid, 'left');
  perform public._party_clean(c);
end $$;

-- Host removes someone, any time. They can't rejoin this room.
create or replace function public.party_kick(p_token text, p_code text, p_name text) returns json
language plpgsql security definer set search_path = public as $$
declare pid bigint := public._party_member(p_token, p_code); c text := upper(p_code); kid bigint;
begin
  if (select host from party_rooms where code = c) <> pid then raise exception 'Only the host can do that'; end if;
  select id into kid from players where username = lower(p_name);
  if kid is null or kid = pid or not exists (select 1 from party_members where code = c and player_id = kid) then
    raise exception 'Can''t kick that player';
  end if;
  update party_rooms set kicked = array_append(kicked, kid) where code = c and not (kid = any(kicked));
  perform public._party_drop(c, kid, 'kick');
  return public._party_state(c, pid);
end $$;

create or replace function public.party_join(p_token text, p_code text) returns json
language plpgsql security definer set search_path = public as $$
declare pid bigint := public._pid(p_token); c text := upper(btrim(coalesce(p_code, ''))); r party_rooms; old text;
begin
  select * into r from party_rooms where code = c for update;
  if not found then raise exception 'No room with that code'; end if;
  if pid = any(r.kicked) then raise exception 'The host removed you from that room'; end if;
  perform public._party_clean(c);
  select * into r from party_rooms where code = c;
  if not found then raise exception 'That room just closed'; end if;
  if exists (select 1 from party_members where code = c and player_id = pid) then return public._party_state(c, pid); end if;
  if (select count(*) from party_members where code = c) >= 6 then raise exception 'That room is full (6 players max)'; end if;
  select code into old from party_members where player_id = pid;
  if old is not null then perform public.party_leave(p_token, old); end if;
  insert into party_members(code, player_id, seat) values (c, pid, (select coalesce(max(seat), 0) + 1 from party_members where code = c));
  update party_rooms set ver = ver + 1, touched_at = now() where code = c;
  perform public._party_ev(c, jsonb_build_object('k', 'join', 'who', (select username from players where id = pid)));
  return public._party_state(c, pid);
end $$;

-- Quick play skips rooms you were kicked from.
create or replace function public.party_quick(p_token text) returns json
language plpgsql security definer set search_path = public as $$
declare pid bigint := public._pid(p_token); c text; st json;
begin
  select r.code into c from party_rooms r
  where r.public and r.status = 'lobby' and not (pid = any(r.kicked))
    and not exists (select 1 from party_members m where m.code = r.code and m.player_id = pid)
    and (select count(*) from party_members m where m.code = r.code and m.last_seen > now() - interval '25 seconds') between 1 and 5
  order by (select count(*) from party_members m where m.code = r.code) desc, r.created_at limit 1;
  if c is not null then return public.party_join(p_token, c); end if;
  st := public.party_create(p_token);
  update party_rooms set public = true where code = st->>'code';
  return public._party_state(st->>'code', pid);
end $$;

-- Host settings (between games only).
create or replace function public.party_settings(p_token text, p_code text, p_cfg jsonb) returns json
language plpgsql security definer set search_path = public as $$
declare pid bigint := public._party_member(p_token, p_code); c text := upper(p_code); r party_rooms;
begin
  select * into r from party_rooms where code = c for update;
  if r.host <> pid then raise exception 'Only the host can change the settings'; end if;
  if r.status = 'playing' then raise exception 'Settings can change once this game is over'; end if;
  update party_rooms set cfg = public._party_cfg(coalesce(r.cfg, '{}'::jsonb) || coalesce(p_cfg, '{}'::jsonb)), ver = ver + 1, touched_at = now()
  where code = c;
  return public._party_state(c, pid);
end $$;

create or replace function public.party_start(p_token text, p_code text, p_prompts jsonb) returns json
language plpgsql security definer set search_path = public as $$
declare pid bigint := public._party_member(p_token, p_code); c text := upper(p_code); r party_rooms; n int; first bigint; gid bigint; cf jsonb;
begin
  select * into r from party_rooms where code = c for update;
  if r.host <> pid then raise exception 'Only the host can start'; end if;
  if r.status = 'playing' then return public._party_state(c, pid); end if;
  perform public._party_clean(c);
  select count(*) into n from party_members where code = c;
  if n < 2 then raise exception 'You need at least 2 players'; end if;
  if jsonb_typeof(p_prompts) <> 'array' or jsonb_array_length(p_prompts) < 1 or jsonb_array_length(p_prompts) > 80
     or exists (select 1 from jsonb_array_elements(p_prompts) x where jsonb_typeof(x) <> 'string' or length(x #>> '{}') > 200) then
    raise exception 'Bad prompt list';
  end if;
  cf := public._party_cfg(r.cfg);
  update party_members m set seat = s.rn, hearts = (cf->>'lives')::int, bone = 0, earned = 0, alive = true, playing = true, out_order = null,
    answers = 0, points = 0, best_ti = -1, best_name = null, last_seen = now()
  from (select player_id, row_number() over (order by random()) rn from party_members where code = c) s
  where m.code = c and m.player_id = s.player_id;
  select player_id into first from party_members where code = c order by random() limit 1;
  insert into party_games(day, code, players) select public._today(), c, array_agg(player_id) from party_members where code = c returning id into gid;
  update party_rooms set status = 'playing', game_no = game_no + 1, game_id = gid, prompts = p_prompts, pidx = 0, said = '[]'::jsonb,
    p_pops = 0, p_victim = null, p_answers = 0, p_started = now() + interval '4 seconds', typing = null,
    turn = first, turn_started = now() + interval '4 seconds', fuse_ends = now() + interval '4 seconds' + public._party_fuse(cf),
    winner = null, ev = '[]'::jsonb, ver = ver + 1, touched_at = now()
  where code = c;
  update party_rooms set turn_ends = fuse_ends where code = c;
  perform public._party_ev(c, jsonb_build_object('k', 'start', 'who', (select username from players where id = first)));
  return public._party_state(c, pid);
end $$;

-- The holder names an answer (already checked by their browser). Passes the dawg on, maybe changes the prompt.
create or replace function public.party_answer(p_token text, p_code text, p_pidx int, p_name text, p_ti int) returns json
language plpgsql security definer set search_path = public as $$
declare pid bigint := public._party_member(p_token, p_code); c text := upper(p_code); r party_rooms; m party_members; cf jsonb;
  k text := lower(btrim(coalesce(p_name, ''))); pts int; nb int; need int; gained boolean := false; nxt bigint; alive_n int; why text;
begin
  select * into r from party_rooms where code = c for update;
  if r.status <> 'playing' or r.turn <> pid or r.pidx <> p_pidx then return json_build_object('ok', false, 'why', 'turn'); end if;
  if now() < r.turn_started then return json_build_object('ok', false, 'why', 'turn'); end if;
  if now() > r.turn_ends + interval '300 milliseconds' then return json_build_object('ok', false, 'why', 'late'); end if;
  if k = '' or length(k) > 80 or p_ti not between 0 and 4 then return json_build_object('ok', false, 'why', 'bad'); end if;
  if exists (select 1 from jsonb_array_elements(r.said) x where x->>'k' = k) then return json_build_object('ok', false, 'why', 'dup'); end if;
  cf := public._party_cfg(r.cfg);
  pts := (array[10, 30, 60, 85, 100])[p_ti + 1];
  select * into m from party_members where code = c and player_id = pid;
  nb := m.bone;
  if (cf->>'earn')::boolean and m.hearts < 5 then
    nb := m.bone + (array[0, 0, 10, 25, 50])[p_ti + 1];
    need := public._party_need(m.earned);
    if nb >= need then nb := nb - need; gained := true; end if;
  end if;
  update party_members set bone = nb, hearts = least(5, hearts + case when gained then 1 else 0 end),
    earned = earned + case when gained then 1 else 0 end,
    answers = answers + 1, points = points + pts,
    best_name = case when p_ti > best_ti then btrim(p_name) else best_name end,
    best_ti = greatest(best_ti, p_ti), last_seen = now()
  where code = c and player_id = pid;
  nxt := public._party_next(c, m.seat);
  select count(*) into alive_n from party_members where code = c and alive;
  update party_rooms set said = said || jsonb_build_array(jsonb_build_object('k', k, 'name', left(btrim(p_name), 80), 'ti', p_ti,
      'who', (select username from players where id = pid))),
    p_answers = p_answers + 1, typing = null,
    turn = nxt, turn_started = now(), fuse_ends = greatest(fuse_ends, now() + public._party_safety(cf)),
    ver = ver + 1, touched_at = now()
  where code = c;
  update party_rooms set turn_ends = fuse_ends where code = c;
  -- new prompt? (the dawg got back around to whoever was barked at, or a long run with no barks)
  select * into r from party_rooms where code = c;
  if r.p_victim is not null and r.p_victim = nxt then why := 'around';
  elsif r.p_answers >= greatest(10, 4 * alive_n) or now() - r.p_started > interval '75 seconds' then why := 'long';
  end if;
  perform public._party_ev(c, jsonb_build_object('k', 'pass', 'who', (select username from players where id = pid),
    'to', (select username from players where id = nxt), 'name', left(btrim(p_name), 80), 'ti', p_ti, 'heart', gained));
  if why is not null then
    perform public._party_new_prompt(c, nxt, interval '2 seconds', true);
    perform public._party_ev(c, jsonb_build_object('k', 'newp', 'why', why, 'who', (select username from players where id = nxt)));
  end if;
  return json_build_object('ok', true, 'state', public._party_state(c, pid));
end $$;

-- The fuse ran out: the dawg barks at the holder. They lose a heart and the dawg moves on to the next player.
-- The prompt changes after its 2nd bark (or right away if the bark knocked someone out).
create or replace function public._party_pop(c text) returns void
language plpgsql security definer set search_path = public as $$
declare r party_rooms; m party_members; nxt bigint; out_now boolean := false; pops int;
begin
  select * into r from party_rooms where code = c for update;
  if r.status <> 'playing' or now() < r.turn_ends then return; end if;
  select * into m from party_members where code = c and player_id = r.turn;
  if not found then
    if public._party_check_win(c) then return; end if;
    perform public._party_new_prompt(c, public._party_next(c, 0), interval '3 seconds', false);
    return;
  end if;
  out_now := m.hearts <= 1;
  update party_members set hearts = greatest(0, hearts - 1), alive = not out_now,
    out_order = case when out_now then (select coalesce(max(out_order), 0) + 1 from party_members where code = c) else out_order end
  where code = c and player_id = r.turn;
  pops := r.p_pops + 1;
  perform public._party_ev(c, jsonb_build_object('k', 'pop', 'who', (select username from players where id = r.turn), 'out', out_now,
    'newp', out_now or pops >= 2));
  if public._party_check_win(c) then return; end if;
  nxt := public._party_next(c, m.seat);
  if out_now or pops >= 2 then
    perform public._party_new_prompt(c, nxt, interval '3 seconds', false);
  else
    update party_rooms set p_pops = pops, p_victim = r.turn, turn = nxt, typing = null,
      turn_started = now() + interval '3 seconds', fuse_ends = now() + interval '3 seconds' + public._party_fuse(r.cfg),
      ver = ver + 1, touched_at = now()
    where code = c;
    update party_rooms set turn_ends = fuse_ends where code = c;
  end if;
end $$;

-- Live typing: the holder's browser sends what's in their box a few times a second.
create or replace function public.party_type(p_token text, p_code text, p_text text) returns void
language plpgsql security definer set search_path = public as $$
declare pid bigint := public._pid(p_token); c text := upper(p_code);
begin
  update party_rooms set typing = left(coalesce(p_text, ''), 40), typing_at = now()
  where code = c and status = 'playing' and turn = pid and now() >= turn_started;
end $$;

-- Polled a bit faster than once a second. When nothing changed it still sends the hot flag and live typing.
create or replace function public.party_state(p_token text, p_code text, p_ver int) returns json
language plpgsql security definer set search_path = public as $$
declare pid bigint := public._party_member(p_token, p_code); c text := upper(p_code); r party_rooms;
begin
  update party_members set last_seen = now() where code = c and player_id = pid and last_seen < now() - interval '4 seconds';
  if random() < 0.15 then perform public._party_clean(c); end if;
  if exists (select 1 from party_rooms where code = c and status = 'playing' and now() >= turn_ends) then perform public._party_pop(c); end if;
  select * into r from party_rooms where code = c;
  if not found then raise exception 'That room closed'; end if;
  if not exists (select 1 from party_members where code = c and player_id = pid) then raise exception 'You''re not in that room'; end if;
  if r.ver = p_ver then
    return json_build_object('same', true, 'now', (extract(epoch from now()) * 1000)::bigint,
      'hot', public._party_hot(r), 'typing', public._party_typing(r));
  end if;
  return public._party_state(c, pid);
end $$;

------------------------------------------------------------------ permissions
revoke execute on all functions in schema public from public, anon, authenticated;
grant execute on function
  public.sign_up(text,text), public.sign_in(text,text), public.sign_out(text),
  public.submit_score(text,date,int,int), public.get_leaderboard(date),
  public.get_profile(text), public.buy_item(text,text), public.equip(text,text,text),
  public.admin_check(text), public.admin_grant(text,text,int,text,boolean),
  public.account_info(text), public.rename(text,text), public.change_password(text,text,text),
  public.sign_out_all(text), public.delete_account(text,text),
  public.track(text,text), public.admin_stats(text,int),
  public.ping(text,text,text), public.suggest(text,text),
  public.party_create(text), public.party_join(text,text), public.party_leave(text,text), public.party_kick(text,text,text),
  public.party_start(text,text,jsonb), public.party_answer(text,text,int,text,int), public.party_tick(text,text),
  public.party_state(text,text,int), public.party_set_public(text,text,boolean), public.party_rooms_open(), public.party_quick(text),
  public.party_settings(text,text,jsonb), public.party_type(text,text,text),
  public.admin_players(text,text), public.admin_ban(text,text,boolean), public.admin_remove_score(text,text,date),
  public.admin_set_coins(text,text,int), public.admin_suggestions(text), public.admin_suggestion_del(text,bigint),
  public.admin_fx(text,text,int,text)
to anon, authenticated;
