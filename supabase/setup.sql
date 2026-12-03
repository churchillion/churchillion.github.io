-- Churchillion backend: accounts + daily leaderboard.
-- Paste this whole file into Supabase → SQL Editor → New query → Run. Safe to run again.
-- Tables are locked (row level security with no policies); the site only talks to the functions below.

create extension if not exists pgcrypto with schema extensions;

create table if not exists public.players (
  id bigserial primary key,
  username text unique not null,
  pass_hash text not null,
  created_at timestamptz not null default now()
);
create table if not exists public.sessions (
  token text primary key,
  player_id bigint not null references public.players on delete cascade,
  created_at timestamptz not null default now()
);
create table if not exists public.scores (
  player_id bigint not null references public.players on delete cascade,
  day date not null,
  score int not null check (score between 0 and 700),
  depth int not null check (depth between 0 and 7000),
  created_at timestamptz not null default now(),
  primary key (player_id, day)
);
alter table public.players enable row level security;
alter table public.sessions enable row level security;
alter table public.scores enable row level security;
revoke all on public.players, public.sessions, public.scores from anon, authenticated;

-- Username filter. Letters/digits/underscore, 3-16 chars, no slurs or profanity
-- (also catches common letter swaps like 0→o, 1→i, 3→e, 4→a, 5→s, 7→t, $→s, @→a).
create or replace function public.bad_name(u text) returns boolean
language plpgsql immutable as $$
declare
  n text := translate(lower(u), '013457$@', 'oieastsa');
  flat text := replace(n, '_', '');
  w text;
  anywhere text[] := array['fuck','fuk','shit','bitch','cunt','nigg','nigga','faggot','fagg','penis','vagina','porn','whore','slut','nazi','hitler','retard','tranny','kike','wetback','twat','wank','jizz','asshole','dickhead','pussy','milf','horny','molest','pedophile','rapist','dildo','blowjob','handjob','boner','cumshot','skank','killyourself','heil','swastika','negro','chink','gook','beaner','spick','raghead','towelhead','kys'];
  whole text[] := array['ass','cum','sex','tit','tits','dick','cock','anal','rape','hoe','fag','coon','spic','dyke','pedo','nude','boob','boobs','kkk','fap','thot','piss','arse','prick'];
begin
  foreach w in array anywhere loop
    if position(w in flat) > 0 then return true; end if;
  end loop;
  foreach w in array whole loop
    if n ~ ('(^|_|[0-9])' || w || '($|_|[0-9])') or flat = w then return true; end if;
  end loop;
  return false;
end $$;

create or replace function public.sign_up(p_username text, p_password text) returns json
language plpgsql security definer set search_path = public, extensions as $$
declare u text := lower(trim(p_username)); pid bigint; t text;
begin
  if u !~ '^[a-z0-9_]{3,16}$' then raise exception 'Usernames are 3–16 letters, numbers or _'; end if;
  if public.bad_name(u) then raise exception 'That username isn''t allowed. Pick another one.'; end if;
  if length(coalesce(p_password,'')) < 6 then raise exception 'Passwords need at least 6 characters'; end if;
  begin
    insert into players(username, pass_hash) values (u, crypt(p_password, gen_salt('bf', 8))) returning id into pid;
  exception when unique_violation then raise exception 'That username is taken'; end;
  t := encode(gen_random_bytes(24), 'hex');
  insert into sessions(token, player_id) values (t, pid);
  return json_build_object('token', t, 'username', u);
end $$;

create or replace function public.sign_in(p_username text, p_password text) returns json
language plpgsql security definer set search_path = public, extensions as $$
declare u text := lower(trim(p_username)); p players; t text;
begin
  select * into p from players where username = u;
  if not found or p.pass_hash <> crypt(p_password, p.pass_hash) then raise exception 'Wrong username or password'; end if;
  t := encode(gen_random_bytes(24), 'hex');
  insert into sessions(token, player_id) values (t, p.id);
  return json_build_object('token', t, 'username', p.username);
end $$;

create or replace function public.sign_out(p_token text) returns void
language sql security definer set search_path = public as $$ delete from sessions where token = p_token; $$;

-- One score per player per day, only for today's Eastern date. The first posted score counts.
create or replace function public.submit_score(p_token text, p_day date, p_score int, p_depth int) returns json
language plpgsql security definer set search_path = public as $$
declare pid bigint; today date := (now() at time zone 'America/New_York')::date; n int;
begin
  select player_id into pid from sessions where token = p_token;
  if pid is null then raise exception 'Please sign in again'; end if;
  if p_day <> today then raise exception 'That dig has closed'; end if;
  insert into scores(player_id, day, score, depth) values (pid, p_day, p_score, p_depth)
  on conflict (player_id, day) do nothing;
  get diagnostics n = row_count;
  return json_build_object('posted', n > 0);
end $$;

create or replace function public.get_leaderboard(p_day date) returns table(username text, score int, depth int)
language sql security definer set search_path = public as $$
  select p.username, s.score, s.depth from scores s join players p on p.id = s.player_id
  where s.day = p_day order by s.score desc, s.created_at asc limit 200;
$$;

revoke execute on all functions in schema public from public, anon, authenticated;
grant execute on function public.sign_up(text,text), public.sign_in(text,text), public.sign_out(text),
  public.submit_score(text,date,int,int), public.get_leaderboard(date) to anon, authenticated;
