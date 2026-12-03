-- Churchillion update 5: Dawg Party (multiplayer), bans, leaderboard removal, server-wide effects,
-- question suggestions, live player counts, sign-up reward hat, and a one-time coin cleanup.
-- Run AFTER 4-stats.sql: Supabase → SQL Editor → New query → paste this whole file → Run. Safe to run again.
-- The admin password is NOT in this file (the repo is public).

------------------------------------------------------------------ bans
alter table public.players add column if not exists banned boolean not null default false;

-- Every signed-in action goes through _pid, so a banned account is locked out of everything.
create or replace function public._pid(p_token text) returns bigint
language plpgsql stable security definer set search_path = public as $$
declare pid bigint; b boolean;
begin
  select s.player_id, p.banned into pid, b from sessions s join players p on p.id = s.player_id where s.token = p_token;
  if pid is null then raise exception 'Please sign in again'; end if;
  if b then raise exception 'This account has been banned'; end if;
  return pid;
end $$;

create or replace function public.sign_in(p_username text, p_password text) returns json
language plpgsql security definer set search_path = public, extensions as $$
declare u text := lower(trim(p_username)); p players; t text;
begin
  select * into p from players where username = u;
  if not found or p.pass_hash <> crypt(p_password, p.pass_hash) then raise exception 'Wrong username or password'; end if;
  if p.banned then raise exception 'This account has been banned'; end if;
  t := encode(gen_random_bytes(24), 'hex');
  insert into sessions(token, player_id) values (t, p.id);
  return json_build_object('token', t, 'username', p.username);
end $$;

create or replace function public.submit_score(p_token text, p_day date, p_score int, p_depth int) returns json
language plpgsql security definer set search_path = public as $$
declare pid bigint := public._pid(p_token); n int;
begin
  if p_day <> public._today() then raise exception 'That dig has closed'; end if;
  insert into scores(player_id, day, score, depth) values (pid, p_day, p_score, p_depth)
  on conflict (player_id, day) do nothing;
  get diagnostics n = row_count;
  if n > 0 then update players set coins = coins + p_score where id = pid; end if;
  return json_build_object('posted', n > 0);
end $$;

drop function if exists public.get_leaderboard(date);
create function public.get_leaderboard(p_day date) returns table(username text, score int, depth int, equipped jsonb)
language sql stable security definer set search_path = public as $$
  select p.username, s.score, s.depth, p.equipped from scores s join players p on p.id = s.player_id
  where s.day = p_day and not p.banned order by s.score desc, s.created_at asc limit 200;
$$;

------------------------------------------------------------------ sign-up reward hat
-- grp -3: free with any account (never sold). Guests see it locked in the locker.
insert into public.items (id, kind, price, grp) values ('dawgears', 'hat', 0, -3)
on conflict (id) do update set kind = excluded.kind, price = excluded.price, grp = excluded.grp;

create or replace function public.equip(p_token text, p_slot text, p_item text) returns json
language plpgsql security definer set search_path = public as $$
declare pid bigint := public._pid(p_token); it items;
begin
  select * into it from items where id = p_item;
  if not found or it.kind <> p_slot then raise exception 'That doesn''t go there'; end if;
  if it.grp not in (-2, -3) and not exists (select 1 from owned where player_id = pid and item = p_item) then raise exception 'You don''t own that yet'; end if;
  update players set equipped = equipped || jsonb_build_object(p_slot, p_item) where id = pid;
  return public._profile(pid);
end $$;

------------------------------------------------------------------ one-time coin cleanup
-- Coins only come from posted daily scores, so anything far above an account's total score was added by hand.
-- Those accounts go back to 1000. Runs once, even if this file is run again later.
create table if not exists public._once (name text primary key, at timestamptz not null default now());
alter table public._once enable row level security;
revoke all on public._once from anon, authenticated;
do $$
begin
  if not exists (select 1 from public._once where name = 'coin_reset_1') then
    update public.players p set coins = 1000
    where p.coins > 1000 and p.coins > (select coalesce(sum(s.score), 0) from public.scores s where s.player_id = p.id) + 500;
    insert into public._once(name) values ('coin_reset_1');
  end if;
end $$;

------------------------------------------------------------------ live presence + server-wide effects
create table if not exists public.presence (
  visitor text primary key,
  player_id bigint references public.players on delete set null,
  place text not null default 'menu',
  last_seen timestamptz not null default now()
);
create table if not exists public.server_fx (
  id int primary key default 1 check (id = 1),
  n int not null default 0,
  effect text,
  msg text,
  until timestamptz not null default now()
);
insert into public.server_fx (id) values (1) on conflict do nothing;
alter table public.presence enable row level security;
alter table public.server_fx enable row level security;
revoke all on public.presence, public.server_fx from anon, authenticated;

-- Each open tab pings every ~15s. Returns the server effect that is playing right now (if any).
create or replace function public.ping(p_visitor text, p_token text, p_place text) returns json
language plpgsql security definer set search_path = public as $$
declare pid bigint; f server_fx;
begin
  if p_visitor is not null and p_visitor ~ '^[a-z0-9]{12,40}$' then
    if p_token is not null then select player_id into pid from sessions where token = p_token; end if;
    insert into presence(visitor, player_id, place, last_seen)
    values (p_visitor, pid, left(coalesce(p_place, 'menu'), 12), now())
    on conflict (visitor) do update set player_id = excluded.player_id, place = excluded.place, last_seen = now();
  end if;
  select * into f from server_fx where id = 1;
  if f.until > now() then
    return json_build_object('n', f.n, 'effect', f.effect, 'msg', f.msg, 'ms_left', (extract(epoch from (f.until - now())) * 1000)::bigint);
  end if;
  return json_build_object('n', f.n, 'effect', null);
end $$;

------------------------------------------------------------------ suggestions
create table if not exists public.suggestions (
  id bigserial primary key,
  player_id bigint references public.players on delete set null,
  username text not null,
  body text not null,
  created_at timestamptz not null default now()
);
alter table public.suggestions enable row level security;
revoke all on public.suggestions from anon, authenticated;

-- Profanity check for free text: runs the username filter on each word.
create or replace function public.bad_text(t text) returns boolean
language sql immutable as $$
  select exists (select 1 from regexp_split_to_table(lower(coalesce(t, '')), '[^a-z0-9$@]+') w where w <> '' and public.bad_name(w))
$$;

create or replace function public.suggest(p_token text, p_body text) returns json
language plpgsql security definer set search_path = public as $$
declare pid bigint := public._pid(p_token); b text := btrim(regexp_replace(coalesce(p_body, ''), '\s+', ' ', 'g'));
begin
  if length(b) < 5 then raise exception 'Write a little more than that'; end if;
  if length(b) > 300 then raise exception 'Keep it under 300 characters'; end if;
  if public.bad_text(b) then raise exception 'No profanity please. Suggestions are tied to your account.'; end if;
  if (select count(*) from suggestions where player_id = pid and created_at > now() - interval '1 day') >= 5 then
    raise exception 'That''s 5 suggestions today. Thanks! Send more tomorrow.';
  end if;
  insert into suggestions(player_id, username, body) select pid, username, b from players where id = pid;
  return json_build_object('ok', true);
end $$;

------------------------------------------------------------------ Dawg Party
-- One row per room. Turn order, hearts and the dawg's timer are all decided here, so every player sees the same game.
-- Each player's browser judges its own answer against the answer lists (same as single player).
create table if not exists public.party_rooms (
  code text primary key,
  host bigint not null references public.players on delete cascade,
  status text not null default 'lobby' check (status in ('lobby', 'playing', 'done')),
  ver int not null default 1,
  game_no int not null default 0,
  game_id bigint,
  prompts jsonb not null default '[]'::jsonb,
  pidx int not null default 0,
  turn bigint,
  turn_secs numeric not null default 12,
  turn_ends timestamptz,
  fuse_ends timestamptz,
  turn_started timestamptz,
  public boolean not null default false,
  said jsonb not null default '[]'::jsonb,
  ev jsonb not null default '[]'::jsonb,
  evn int not null default 0,
  winner bigint,
  created_at timestamptz not null default now(),
  touched_at timestamptz not null default now()
);
create table if not exists public.party_members (
  code text not null references public.party_rooms on delete cascade,
  player_id bigint not null references public.players on delete cascade,
  seat int not null default 0,
  hearts int not null default 0,
  bone int not null default 0,
  alive boolean not null default false,
  playing boolean not null default false,
  out_order int,
  answers int not null default 0,
  points int not null default 0,
  best_ti int not null default -1,
  best_name text,
  joined_at timestamptz not null default now(),
  last_seen timestamptz not null default now(),
  primary key (code, player_id)
);
alter table public.party_rooms add column if not exists fuse_ends timestamptz;
alter table public.party_rooms add column if not exists turn_started timestamptz;
alter table public.party_rooms add column if not exists public boolean not null default false;
create unique index if not exists party_members_one_room on public.party_members(player_id);
create table if not exists public.party_games (
  id bigserial primary key,
  day date not null,
  code text not null,
  players bigint[] not null,
  started_at timestamptz not null default now(),
  ended_at timestamptz
);
alter table public.party_rooms enable row level security;
alter table public.party_members enable row level security;
alter table public.party_games enable row level security;
revoke all on public.party_rooms, public.party_members, public.party_games from anon, authenticated;

-- Rules. The fuse is hidden: a random 10-30s that keeps burning as the dawg is passed around.
-- Get the dawg with under 8s left and the fuse is topped up to 8s. Browsers never see when it ends.
create or replace function public._party_rules() returns json language sql immutable as $$
  select json_build_object('max_players', 6, 'min_players', 2, 'hearts', 2, 'max_hearts', 5, 'bone_per_heart', 120,
    'fuse_min', 10, 'fuse_max', 30, 'safety', 8, 'break_secs', 3.5)
$$;
create or replace function public._party_fuse() returns interval language sql volatile as $$
  select make_interval(secs => 10 + random() * 20)
$$;

-- Adds an event (pass, pop, out, heart, win…) for the browsers to animate. Keeps the last 12.
create or replace function public._party_ev(p_code text, e jsonb) returns void
language plpgsql security definer set search_path = public as $$
begin
  update party_rooms set evn = evn + 1,
    ev = (select coalesce(jsonb_agg(x order by (x->>'n')::int), '[]'::jsonb) from (
            select x from jsonb_array_elements(ev) x order by (x->>'n')::int desc limit 11) t)
         || jsonb_build_array(e || jsonb_build_object('n', evn + 1, 'at', (extract(epoch from now()) * 1000)::bigint))
  where code = p_code;
end $$;

-- Next living player after seat s (wraps around).
create or replace function public._party_next(p_code text, s int) returns bigint
language sql stable security definer set search_path = public as $$
  select player_id from party_members where code = p_code and alive
  order by (seat <= s), seat limit 1
$$;

-- Drops members who closed the tab (no poll for 25s while in the lobby or after a game, 60s mid-game), hands host on, deletes empty rooms.
create or replace function public._party_clean(p_code text) returns void
language plpgsql security definer set search_path = public as $$
declare r party_rooms; gone int;
begin
  select * into r from party_rooms where code = p_code;
  if not found then return; end if;
  delete from party_members where code = p_code
    and last_seen < now() - case when r.status = 'playing' and alive then interval '60 seconds' else interval '25 seconds' end;
  get diagnostics gone = row_count;
  if not exists (select 1 from party_members where code = p_code) then delete from party_rooms where code = p_code; return; end if;
  if not exists (select 1 from party_members where code = p_code and player_id = r.host) then
    update party_rooms set host = (select player_id from party_members where code = p_code order by joined_at limit 1) where code = p_code;
    gone := gone + 1;
  end if;
  if gone > 0 then update party_rooms set ver = ver + 1 where code = p_code; end if;
end $$;

create or replace function public._party_state(p_code text, p_pid bigint) returns json
language sql stable security definer set search_path = public as $$
  select json_build_object(
    'code', r.code, 'host', (select username from players where id = r.host), 'status', r.status, 'ver', r.ver,
    'game_no', r.game_no, 'prompts', r.prompts, 'pidx', r.pidx,
    'turn', (select username from players where id = r.turn),
    'turn_started', (extract(epoch from r.turn_started) * 1000)::bigint,
    'public', r.public,
    'now', (extract(epoch from now()) * 1000)::bigint,
    'said', r.said, 'ev', r.ev,
    'winner', (select username from players where id = r.winner),
    'me', (select username from players where id = p_pid),
    'rules', public._party_rules(),
    'members', (select json_agg(json_build_object(
        'name', p.username, 'equipped', p.equipped, 'seat', m.seat, 'hearts', m.hearts, 'bone', m.bone,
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
    raise exception 'You''re not in that room';
  end if;
  return pid;
end $$;

create or replace function public.party_leave(p_token text, p_code text) returns void
language plpgsql security definer set search_path = public as $$
declare pid bigint := public._pid(p_token); c text := upper(p_code); r party_rooms;
begin
  select * into r from party_rooms where code = c for update;
  if not found then return; end if;
  -- leaving mid-game counts as being knocked out
  if r.status = 'playing' and exists (select 1 from party_members where code = c and player_id = pid and alive) then
    update party_members set alive = false, hearts = 0,
      out_order = (select coalesce(max(out_order), 0) + 1 from party_members where code = c) where code = c and player_id = pid;
    perform public._party_ev(c, jsonb_build_object('k', 'left', 'who', (select username from players where id = pid)));
    if r.turn = pid then
      update party_rooms set turn = public._party_next(c, (select seat from party_members where code = c and player_id = pid)),
        fuse_ends = greatest(fuse_ends, now() + interval '8 seconds'), turn_started = now() where code = c;
      update party_rooms set turn_ends = fuse_ends where code = c;
    end if;
    perform public._party_check_win(c);
  end if;
  delete from party_members where code = c and player_id = pid;
  update party_rooms set ver = ver + 1, touched_at = now() where code = c;
  perform public._party_clean(c);
end $$;

create or replace function public.party_create(p_token text) returns json
language plpgsql security definer set search_path = public as $$
declare pid bigint := public._pid(p_token); c text; old text; abc text := 'BCDFGHJKLMNPQRSTVWXZ'; i int;
begin
  select code into old from party_members where player_id = pid;
  if old is not null then perform public.party_leave(p_token, old); end if;
  delete from party_rooms where touched_at < now() - interval '3 hours';
  loop
    c := '';
    for i in 1..4 loop c := c || substr(abc, 1 + floor(random() * length(abc))::int, 1); end loop;
    exit when not exists (select 1 from party_rooms where code = c);
  end loop;
  insert into party_rooms(code, host) values (c, pid);
  insert into party_members(code, player_id) values (c, pid);
  return public._party_state(c, pid);
end $$;

create or replace function public.party_join(p_token text, p_code text) returns json
language plpgsql security definer set search_path = public as $$
declare pid bigint := public._pid(p_token); c text := upper(btrim(coalesce(p_code, ''))); r party_rooms; old text;
begin
  select * into r from party_rooms where code = c for update;
  if not found then raise exception 'No room with that code'; end if;
  perform public._party_clean(c);
  select * into r from party_rooms where code = c;
  if not found then raise exception 'That room just closed'; end if;
  if exists (select 1 from party_members where code = c and player_id = pid) then return public._party_state(c, pid); end if;
  if (select count(*) from party_members where code = c) >= 6 then raise exception 'That room is full (6 players max)'; end if;
  select code into old from party_members where player_id = pid;
  if old is not null then perform public.party_leave(p_token, old); end if;
  -- joining mid-game: you watch this game and play the next one
  insert into party_members(code, player_id, seat) values (c, pid, (select coalesce(max(seat), 0) + 1 from party_members where code = c));
  update party_rooms set ver = ver + 1, touched_at = now() where code = c;
  perform public._party_ev(c, jsonb_build_object('k', 'join', 'who', (select username from players where id = pid)));
  return public._party_state(c, pid);
end $$;

create or replace function public.party_kick(p_token text, p_code text, p_name text) returns json
language plpgsql security definer set search_path = public as $$
declare pid bigint := public._party_member(p_token, p_code); c text := upper(p_code); kid bigint;
begin
  if (select host from party_rooms where code = c) <> pid then raise exception 'Only the host can do that'; end if;
  select id into kid from players where username = lower(p_name);
  if kid is null or kid = pid then raise exception 'Can''t kick that player'; end if;
  if (select status from party_rooms where code = c) = 'playing' then raise exception 'Wait until the game is over'; end if;
  delete from party_members where code = c and player_id = kid;
  update party_rooms set ver = ver + 1 where code = c;
  return public._party_state(c, pid);
end $$;

create or replace function public.party_set_public(p_token text, p_code text, p_public boolean) returns json
language plpgsql security definer set search_path = public as $$
declare pid bigint := public._party_member(p_token, p_code); c text := upper(p_code);
begin
  if (select host from party_rooms where code = c) <> pid then raise exception 'Only the host can do that'; end if;
  update party_rooms set public = coalesce(p_public, false), ver = ver + 1 where code = c;
  return public._party_state(c, pid);
end $$;

-- Open public rooms, for the room browser.
create or replace function public.party_rooms_open() returns json
language sql stable security definer set search_path = public as $$
  select coalesce(json_agg(x order by x.status, x.players desc), '[]'::json) from (
    select r.code, r.status, (select username from players where id = r.host) as host,
      (select count(*) from party_members m where m.code = r.code and m.last_seen > now() - interval '25 seconds') as players
    from party_rooms r where r.public and r.touched_at > now() - interval '30 minutes') x
  where x.players between 1 and 5
$$;

-- Quick play: join the fullest public room still in its lobby, or open a new public one.
create or replace function public.party_quick(p_token text) returns json
language plpgsql security definer set search_path = public as $$
declare pid bigint := public._pid(p_token); c text; st json;
begin
  select r.code into c from party_rooms r
  where r.public and r.status = 'lobby' and not exists (select 1 from party_members m where m.code = r.code and m.player_id = pid)
    and (select count(*) from party_members m where m.code = r.code and m.last_seen > now() - interval '25 seconds') between 1 and 5
  order by (select count(*) from party_members m where m.code = r.code) desc, r.created_at limit 1;
  if c is not null then return public.party_join(p_token, c); end if;
  st := public.party_create(p_token);
  update party_rooms set public = true where code = st->>'code';
  return public._party_state(st->>'code', pid);
end $$;

-- Host starts (or runs it back). p_prompts: the prompt texts to play, in order, picked by the host's browser.
create or replace function public.party_start(p_token text, p_code text, p_prompts jsonb) returns json
language plpgsql security definer set search_path = public as $$
declare pid bigint := public._party_member(p_token, p_code); c text := upper(p_code); r party_rooms; n int; first bigint; gid bigint;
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
  -- shuffle seats, everyone in, full hearts
  update party_members m set seat = s.rn, hearts = 2, bone = 0, alive = true, playing = true, out_order = null,
    answers = 0, points = 0, best_ti = -1, best_name = null, last_seen = now()
  from (select player_id, row_number() over (order by random()) rn from party_members where code = c) s
  where m.code = c and m.player_id = s.player_id;
  select player_id into first from party_members where code = c order by random() limit 1;
  insert into party_games(day, code, players) select public._today(), c, array_agg(player_id) from party_members where code = c returning id into gid;
  update party_rooms set status = 'playing', game_no = game_no + 1, game_id = gid, prompts = p_prompts, pidx = 0, said = '[]'::jsonb,
    turn = first, turn_started = now() + interval '4 seconds', fuse_ends = now() + interval '4 seconds' + public._party_fuse(),
    winner = null, ev = '[]'::jsonb, ver = ver + 1, touched_at = now()
  where code = c;
  update party_rooms set turn_ends = fuse_ends where code = c;
  perform public._party_ev(c, jsonb_build_object('k', 'start', 'who', (select username from players where id = first)));
  return public._party_state(c, pid);
end $$;

-- Ends the game if one (or no) player is left standing.
create or replace function public._party_check_win(p_code text) returns boolean
language plpgsql security definer set search_path = public as $$
declare left_n int; w bigint;
begin
  select count(*), min(player_id) into left_n, w from party_members where code = p_code and alive;
  if left_n > 1 then return false; end if;
  if left_n = 1 then
    update party_members set out_order = (select coalesce(max(out_order), 0) + 1 from party_members where code = p_code)
    where code = p_code and player_id = w;
  end if;
  update party_rooms set status = 'done', winner = w, turn = null, turn_ends = null, ver = ver + 1 where code = p_code;
  update party_games set ended_at = now() where id = (select game_id from party_rooms where code = p_code);
  perform public._party_ev(p_code, jsonb_build_object('k', 'win', 'who', (select username from players where id = w)));
  return true;
end $$;

-- The player whose turn it is names an answer. Their browser already checked it against the answer list
-- (p_name = the matched answer, p_ti = its tier). The server rejects repeats and late answers and passes the dawg on.
create or replace function public.party_answer(p_token text, p_code text, p_pidx int, p_name text, p_ti int) returns json
language plpgsql security definer set search_path = public as $$
declare pid bigint := public._party_member(p_token, p_code); c text := upper(p_code); r party_rooms; m party_members;
  k text := lower(btrim(coalesce(p_name, ''))); pts int; nb int; gained boolean := false; nxt bigint;
begin
  select * into r from party_rooms where code = c for update;
  if r.status <> 'playing' or r.turn <> pid or r.pidx <> p_pidx then return json_build_object('ok', false, 'why', 'turn'); end if;
  if now() > r.turn_ends + interval '300 milliseconds' then return json_build_object('ok', false, 'why', 'late'); end if;
  if k = '' or length(k) > 80 or p_ti not between 0 and 4 then return json_build_object('ok', false, 'why', 'bad'); end if;
  if exists (select 1 from jsonb_array_elements(r.said) x where x->>'k' = k) then return json_build_object('ok', false, 'why', 'dup'); end if;
  pts := (array[10, 30, 60, 85, 100])[p_ti + 1];
  select * into m from party_members where code = c and player_id = pid;
  nb := m.bone + pts;
  if nb >= 120 then
    nb := nb - 120;
    if m.hearts < 5 then gained := true; end if;
  end if;
  update party_members set bone = nb, hearts = least(5, hearts + case when gained then 1 else 0 end),
    answers = answers + 1, points = points + pts,
    best_name = case when p_ti > best_ti then btrim(p_name) else best_name end,
    best_ti = greatest(best_ti, p_ti), last_seen = now()
  where code = c and player_id = pid;
  nxt := public._party_next(c, m.seat);
  update party_rooms set said = said || jsonb_build_array(jsonb_build_object('k', k, 'name', left(btrim(p_name), 80), 'ti', p_ti,
      'who', (select username from players where id = pid))),
    turn = nxt, turn_started = now(), fuse_ends = greatest(fuse_ends, now() + interval '8 seconds'),
    ver = ver + 1, touched_at = now()
  where code = c;
  update party_rooms set turn_ends = fuse_ends where code = c;
  perform public._party_ev(c, jsonb_build_object('k', 'pass', 'who', (select username from players where id = pid),
    'to', (select username from players where id = nxt), 'name', left(btrim(p_name), 80), 'ti', p_ti, 'heart', gained));
  return json_build_object('ok', true, 'state', public._party_state(c, pid));
end $$;

-- The fuse ran out: the dawg barks at whoever is holding it. They lose a heart, a new prompt and a new
-- hidden fuse start, and they go first (or the next player, if that was their last heart).
create or replace function public._party_pop(c text) returns void
language plpgsql security definer set search_path = public as $$
declare r party_rooms; m party_members; nxt bigint; out_now boolean;
begin
  select * into r from party_rooms where code = c for update;
  if r.status <> 'playing' or now() < r.turn_ends then return; end if;
  select * into m from party_members where code = c and player_id = r.turn;
  if not found then  -- whoever held the dawg closed their tab and was dropped
    if public._party_check_win(c) then return; end if;
    nxt := public._party_next(c, 0);
  else
    out_now := m.hearts <= 1;
    update party_members set hearts = greatest(0, hearts - 1), alive = not out_now,
      out_order = case when out_now then (select coalesce(max(out_order), 0) + 1 from party_members where code = c) else out_order end
    where code = c and player_id = r.turn;
    perform public._party_ev(c, jsonb_build_object('k', 'pop', 'who', (select username from players where id = r.turn), 'out', out_now));
    if public._party_check_win(c) then return; end if;
    nxt := case when out_now then public._party_next(c, m.seat) else r.turn end;
  end if;
  update party_rooms set pidx = pidx + 1, said = '[]'::jsonb, turn = nxt,
    turn_started = now() + interval '3.5 seconds', fuse_ends = now() + interval '3.5 seconds' + public._party_fuse(),
    ver = ver + 1, touched_at = now()
  where code = c;
  update party_rooms set turn_ends = fuse_ends where code = c;
end $$;

create or replace function public.party_tick(p_token text, p_code text) returns json
language plpgsql security definer set search_path = public as $$
declare pid bigint := public._party_member(p_token, p_code);
begin
  perform public._party_pop(upper(p_code));
  return public._party_state(upper(p_code), pid);
end $$;

-- Polled about once a second. Returns {same:true} when nothing changed since p_ver.
create or replace function public.party_state(p_token text, p_code text, p_ver int) returns json
language plpgsql security definer set search_path = public as $$
declare pid bigint := public._party_member(p_token, p_code); c text := upper(p_code); v int;
begin
  update party_members set last_seen = now() where code = c and player_id = pid and last_seen < now() - interval '4 seconds';
  if random() < 0.15 then perform public._party_clean(c); end if;
  if exists (select 1 from party_rooms where code = c and status = 'playing' and now() >= turn_ends) then perform public._party_pop(c); end if;
  select ver into v from party_rooms where code = c;
  if v is null then raise exception 'That room closed'; end if;
  if not exists (select 1 from party_members where code = c and player_id = pid) then raise exception 'You''re not in that room'; end if;
  if v = p_ver then return json_build_object('same', true, 'now', (extract(epoch from now()) * 1000)::bigint); end if;
  return public._party_state(c, pid);
end $$;

------------------------------------------------------------------ admin tools
create or replace function public.admin_players(p_pw text, p_q text) returns json
language plpgsql security definer set search_path = public as $$
begin
  if not public._admin_ok(p_pw) then raise exception 'Access denied'; end if;
  return (select coalesce(json_agg(x), '[]'::json) from (
    select p.username, p.coins, p.banned, p.created_at,
      (select score from scores s where s.player_id = p.id and s.day = public._today()) as today,
      (select count(*) from scores s where s.player_id = p.id) as days,
      (select coalesce(sum(score), 0) from scores s where s.player_id = p.id) as earned
    from players p where p.username like '%' || lower(coalesce(p_q, '')) || '%'
    order by (p.username = lower(coalesce(p_q, ''))) desc, p.coins desc, p.username limit 40) x);
end $$;

create or replace function public.admin_ban(p_pw text, p_name text, p_ban boolean) returns json
language plpgsql security definer set search_path = public as $$
declare pid bigint; c text;
begin
  if not public._admin_ok(p_pw) then raise exception 'Access denied'; end if;
  select id into pid from players where username = lower(p_name);
  if pid is null then raise exception 'No such player'; end if;
  update players set banned = p_ban where id = pid;
  if p_ban then
    delete from sessions where player_id = pid;
    select code into c from party_members where player_id = pid;
    if c is not null then delete from party_members where player_id = pid; update party_rooms set ver = ver + 1 where code = c; perform public._party_clean(c); end if;
  end if;
  return json_build_object('ok', true, 'banned', p_ban);
end $$;

-- Removes one day's score from the leaderboard (today if p_day is null).
create or replace function public.admin_remove_score(p_pw text, p_name text, p_day date) returns json
language plpgsql security definer set search_path = public as $$
declare n int;
begin
  if not public._admin_ok(p_pw) then raise exception 'Access denied'; end if;
  delete from scores where day = coalesce(p_day, public._today()) and player_id = (select id from players where username = lower(p_name));
  get diagnostics n = row_count;
  return json_build_object('removed', n);
end $$;

create or replace function public.admin_set_coins(p_pw text, p_name text, p_coins int) returns json
language plpgsql security definer set search_path = public as $$
begin
  if not public._admin_ok(p_pw) then raise exception 'Access denied'; end if;
  update players set coins = greatest(0, least(2000000000, coalesce(p_coins, 0))) where username = lower(p_name);
  return json_build_object('ok', true);
end $$;

create or replace function public.admin_suggestions(p_pw text) returns json
language plpgsql security definer set search_path = public as $$
begin
  if not public._admin_ok(p_pw) then raise exception 'Access denied'; end if;
  return (select coalesce(json_agg(json_build_object('id', s.id, 'username', s.username, 'body', s.body, 'created_at', s.created_at,
      'banned', coalesce(p.banned, false)) order by s.created_at desc), '[]'::json)
    from (select * from suggestions order by created_at desc limit 300) s left join players p on p.id = s.player_id);
end $$;

create or replace function public.admin_suggestion_del(p_pw text, p_id bigint) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not public._admin_ok(p_pw) then raise exception 'Access denied'; end if;
  delete from suggestions where id = p_id;
end $$;

-- Plays an effect on every open copy of the game. seconds 0 stops it.
create or replace function public.admin_fx(p_pw text, p_effect text, p_seconds int, p_msg text) returns json
language plpgsql security definer set search_path = public as $$
begin
  if not public._admin_ok(p_pw) then raise exception 'Access denied'; end if;
  if p_effect is not null and p_effect !~ '^[a-z]{2,16}$' then raise exception 'Unknown effect'; end if;
  update server_fx set n = n + 1, effect = p_effect, msg = left(p_msg, 140),
    until = now() + make_interval(secs => greatest(0, least(coalesce(p_seconds, 30), 600)))
  where id = 1;
  return json_build_object('ok', true, 'online', (select count(*) from presence where last_seen > now() - interval '40 seconds'));
end $$;

create or replace function public.admin_stats(p_pw text, p_days int) returns json
language plpgsql security definer set search_path = public as $$
declare r json; n int := greatest(1, least(coalesce(p_days, 14), 90)); t date := public._today();
begin
  if not public._admin_ok(p_pw) then raise exception 'Access denied'; end if;
  select json_build_object(
    'days', (select json_agg(x order by x.day) from (
      select g.day::date as day,
        (select count(*) from visits v where v.day = g.day) as visitors,
        (select coalesce(sum(started), 0) from plays p where p.day = g.day and p.mode = 'daily') as daily_started,
        (select coalesce(sum(finished), 0) from plays p where p.day = g.day and p.mode = 'daily') as daily_finished,
        (select count(*) from plays p where p.day = g.day and p.mode = 'daily' and p.started > 0) as daily_players,
        (select coalesce(sum(started), 0) from plays p where p.day = g.day and p.mode = 'endless') as endless_started,
        (select coalesce(sum(finished), 0) from plays p where p.day = g.day and p.mode = 'endless') as endless_finished,
        (select count(*) from plays p where p.day = g.day and p.mode = 'endless' and p.started > 0) as endless_players,
        (select count(*) from party_games pg where pg.day = g.day) as party_games,
        (select count(*) from party_games pg where pg.day = g.day and pg.ended_at is not null) as party_finished,
        (select count(distinct u) from party_games pg, unnest(pg.players) u where pg.day = g.day) as party_players,
        (select count(distinct pg.code) from party_games pg where pg.day = g.day) as party_rooms,
        (select count(*) from players pl where (pl.created_at at time zone 'America/New_York')::date = g.day) as signups,
        (select count(*) from scores s where s.day = g.day) as scores_posted,
        (select coalesce(round(avg(score)), 0) from scores s where s.day = g.day) as avg_score,
        (select coalesce(max(score), 0) from scores s where s.day = g.day) as top_score
      from generate_series(t - (n - 1), t, interval '1 day') g(day)) x),
    'now', json_build_object(
      'online', (select count(*) from presence where last_seen > now() - interval '40 seconds'),
      'signed_in', (select count(distinct player_id) from presence where last_seen > now() - interval '40 seconds'),
      'digging', (select count(*) from presence where last_seen > now() - interval '40 seconds' and place in ('daily', 'endless')),
      'in_party', (select count(*) from party_members where last_seen > now() - interval '20 seconds'),
      'rooms_open', (select count(distinct code) from party_members where last_seen > now() - interval '20 seconds'),
      'games_live', (select count(*) from party_rooms where status = 'playing' and touched_at > now() - interval '2 minutes'),
      'peak_today', (select count(*) from presence where last_seen > (t::timestamp at time zone 'America/New_York'))),
    'totals', json_build_object(
      'accounts', (select count(*) from players),
      'banned', (select count(*) from players where banned),
      'visitors_ever', (select count(distinct visitor) from visits),
      'digs_ever', (select coalesce(sum(started), 0) from plays),
      'party_games_ever', (select count(*) from party_games),
      'suggestions', (select count(*) from suggestions),
      'coins_in_circulation', (select coalesce(sum(coins), 0) from players where not banned),
      'items_owned', (select count(*) from owned))
  ) into r;
  return r;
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
  public.admin_players(text,text), public.admin_ban(text,text,boolean), public.admin_remove_score(text,text,date),
  public.admin_set_coins(text,text,int), public.admin_suggestions(text), public.admin_suggestion_del(text,bigint),
  public.admin_fx(text,text,int,text)
to anon, authenticated;
