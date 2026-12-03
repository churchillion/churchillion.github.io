-- Churchillion update 4: play/visitor statistics for the admin panel.
-- Run AFTER 3-account-settings.sql: Supabase → SQL Editor → New query → paste this whole file → Run. Safe to run again.
-- A "visitor" is one browser (a random id the game keeps in local storage). Nothing personal is stored.

create table if not exists public.visits (
  day date not null,
  visitor text not null,
  first_at timestamptz not null default now(),
  primary key (day, visitor)
);
create table if not exists public.plays (
  day date not null,
  visitor text not null,
  mode text not null check (mode in ('daily', 'endless')),
  started int not null default 0,
  finished int not null default 0,
  primary key (day, visitor, mode)
);
alter table public.visits enable row level security;
alter table public.plays enable row level security;
revoke all on public.visits, public.plays from anon, authenticated;

-- Events: visit, daily, endless (a dig started), daily_done, endless_done (a dig finished).
-- Per-browser counts are capped so one person can't flood the numbers.
create or replace function public.track(p_visitor text, p_event text) returns void
language plpgsql security definer set search_path = public as $$
declare d date := public._today(); m text;
begin
  if p_visitor is null or p_visitor !~ '^[a-z0-9]{12,40}$' then return; end if;
  insert into visits(day, visitor) values (d, p_visitor) on conflict do nothing;
  m := split_part(p_event, '_', 1);
  if m not in ('daily', 'endless') then return; end if;
  if p_event like '%_done' then
    insert into plays(day, visitor, mode, finished) values (d, p_visitor, m, 1)
    on conflict (day, visitor, mode) do update set finished = least(plays.finished + 1, 100);
  else
    insert into plays(day, visitor, mode, started) values (d, p_visitor, m, 1)
    on conflict (day, visitor, mode) do update set started = least(plays.started + 1, 100);
  end if;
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
        (select count(*) from players pl where (pl.created_at at time zone 'America/New_York')::date = g.day) as signups,
        (select count(*) from scores s where s.day = g.day) as scores_posted,
        (select coalesce(round(avg(score)), 0) from scores s where s.day = g.day) as avg_score,
        (select coalesce(max(score), 0) from scores s where s.day = g.day) as top_score
      from generate_series(t - (n - 1), t, interval '1 day') g(day)) x),
    'totals', json_build_object(
      'accounts', (select count(*) from players),
      'visitors_ever', (select count(distinct visitor) from visits),
      'digs_ever', (select coalesce(sum(started), 0) from plays),
      'coins_in_circulation', (select coalesce(sum(coins), 0) from players),
      'items_owned', (select count(*) from owned))
  ) into r;
  return r;
end $$;

revoke execute on all functions in schema public from public, anon, authenticated;
grant execute on function
  public.sign_up(text,text), public.sign_in(text,text), public.sign_out(text),
  public.submit_score(text,date,int,int), public.get_leaderboard(date),
  public.get_profile(text), public.buy_item(text,text), public.equip(text,text,text),
  public.admin_check(text), public.admin_grant(text,text,int,text,boolean),
  public.account_info(text), public.rename(text,text), public.change_password(text,text,text),
  public.sign_out_all(text), public.delete_account(text,text),
  public.track(text,text), public.admin_stats(text,int)
to anon, authenticated;
