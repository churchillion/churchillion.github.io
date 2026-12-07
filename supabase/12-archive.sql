-- Archive: replay past daily digs as many times as you like.
--   * archive_runs: one row per finished archive replay. Never touches scores, the leaderboard or answer counts.
--   * daily_archive now returns every past day (the game still only adds days 5+ days old to the endless pool).
-- Run AFTER 11-admin-players-all.sql: Supabase → SQL Editor → New query → paste this whole file → Run. Safe to run again.

create table if not exists public.archive_runs (
  id bigserial primary key,
  day date not null,
  visitor text not null,
  player_id bigint references public.players(id) on delete set null,
  score int not null check (score between 0 and 700),
  at timestamptz not null default now()
);
create index if not exists archive_runs_day on public.archive_runs(day);
create index if not exists archive_runs_at on public.archive_runs(at);
create index if not exists archive_runs_player on public.archive_runs(player_id, day);
create index if not exists archive_runs_visitor on public.archive_runs(visitor, day);
alter table public.archive_runs enable row level security;
revoke all on public.archive_runs from anon, authenticated;

-- Every past day's prompts (today's comes from get_daily, future days stay hidden).
create or replace function public.daily_archive() returns json
language sql stable security definer set search_path = public as $$
  select coalesce(json_agg(json_build_object('day', day, 'prompts', prompts) order by day), '[]'::json)
  from daily_prompts where day < public._today()
$$;

-- Log a finished archive replay. Returns the caller's best runs (same as archive_best).
create or replace function public.log_archive(p_visitor text, p_token text, p_day date, p_score int) returns json
language plpgsql security definer set search_path = public as $$
declare pid bigint;
begin
  if p_visitor is null or p_visitor !~ '^[a-z0-9]{12,40}$' then raise exception 'Bad visitor'; end if;
  if p_day is null or p_day >= public._today() or p_day < date '2026-12-01' then raise exception 'That day is not in the archive'; end if;
  if p_score is null or p_score < 0 or p_score > 700 then raise exception 'Bad score'; end if;
  if p_token is not null then
    begin pid := public._pid(p_token); exception when others then pid := null; end;
  end if;
  -- simple flood guard: at most 1 run every 10 seconds per browser
  if exists (select 1 from archive_runs where visitor = p_visitor and at > now() - interval '10 seconds') then
    return public.archive_best(p_visitor, p_token);
  end if;
  insert into archive_runs(day, visitor, player_id, score) values (p_day, p_visitor, pid, p_score);
  return public.archive_best(p_visitor, p_token);
end $$;

-- Best archive run, replay count and original daily score per day, for this account (or this browser when signed out).
create or replace function public.archive_best(p_visitor text, p_token text) returns json
language plpgsql security definer set search_path = public as $$
declare pid bigint;
begin
  if p_token is not null then
    begin pid := public._pid(p_token); exception when others then pid := null; end;
  end if;
  return (select coalesce(json_agg(json_build_object('day', d.day, 'best', a.best, 'plays', coalesce(a.plays, 0), 'daily', sc.score) order by d.day), '[]'::json)
    from (select day from archive_runs where (pid is not null and player_id = pid) or (pid is null and visitor = p_visitor)
          union select day from scores where pid is not null and player_id = pid and day < public._today()) d
    left join (select day, max(score) as best, count(*) as plays from archive_runs
               where (pid is not null and player_id = pid) or (pid is null and visitor = p_visitor) group by day) a on a.day = d.day
    left join scores sc on pid is not null and sc.player_id = pid and sc.day = d.day);
end $$;

-- Admin stats for the archive.
create or replace function public.admin_archive_stats(p_pw text, p_days int) returns json
language plpgsql stable security definer set search_path = public as $$
declare t date := public._today(); n int := least(greatest(coalesce(p_days, 14), 1), 90);
begin
  if not public._admin_ok(p_pw) then raise exception 'Access denied'; end if;
  return json_build_object(
    'days', (select json_agg(json_build_object('day', g.d::date, 'plays', coalesce(c.plays, 0), 'players', coalesce(c.players, 0)) order by g.d)
      from generate_series(t - (n - 1), t, interval '1 day') g(d)
      left join (select (at at time zone 'America/New_York')::date as dd, count(*) as plays, count(distinct visitor) as players
                 from archive_runs group by 1) c on c.dd = g.d::date),
    'totals', json_build_object(
      'plays', (select count(*) from archive_runs),
      'players', (select count(distinct visitor) from archive_runs),
      'accounts', (select count(distinct player_id) from archive_runs where player_id is not null),
      'avg', (select coalesce(round(avg(score)), 0) from archive_runs),
      'top', (select coalesce(max(score), 0) from archive_runs)),
    'by_day', (select coalesce(json_agg(x order by x.plays desc, x.day desc), '[]'::json) from (
      select day, count(*) as plays, count(distinct visitor) as players, round(avg(score)) as avg, max(score) as top
      from archive_runs group by day) x));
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
  public.admin_fx(text,text,int,text),
  public.get_daily(date), public.daily_archive(), public.admin_dailies(text),
  public.log_answers(text,text,date,jsonb), public.answer_counts(date),
  public.top_runs(date,text,text), public.admin_give(text,text,text,boolean),
  public.claim_run(text,text,date), public.admin_players2(text,text,text,int),
  public.log_archive(text,text,date,int), public.archive_best(text,text), public.admin_archive_stats(text,int)
to anon, authenticated;
