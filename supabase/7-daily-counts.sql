-- Churchillion update 7: daily prompts stored in the database (hidden until their day), and answer counts.
--   * daily_prompts: one row per day. The game only gets a day's prompts once that day starts (midnight Eastern).
--     Admins can open any day early with the time machine; time machine runs never count for the leaderboard.
--   * daily_runs: the answers from each finished daily dig, so the results screen can show how many people said each answer.
-- Run AFTER 6-party-v2.sql: Supabase → SQL Editor → New query → paste this whole file → Run. Safe to run again.
-- The prompts themselves are NOT in this file (the repo is public). Add them with a separate private insert.

create table if not exists public.daily_prompts (
  day date primary key,
  prompts jsonb not null check (jsonb_typeof(prompts) = 'array'),
  created_at timestamptz not null default now()
);
create table if not exists public.daily_runs (
  day date not null,
  visitor text not null,
  player_id bigint references public.players on delete set null,
  answers jsonb not null,
  at timestamptz not null default now(),
  primary key (day, visitor)
);
create index if not exists daily_runs_player on public.daily_runs(day, player_id);
alter table public.daily_prompts enable row level security;
alter table public.daily_runs enable row level security;
revoke all on public.daily_prompts, public.daily_runs from anon, authenticated;

-- Today's (or an earlier day's) prompts. Future days return null.
create or replace function public.get_daily(p_day date) returns jsonb
language sql stable security definer set search_path = public as $$
  select prompts from daily_prompts where day = p_day and p_day <= public._today()
$$;

-- Days that are at least 5 days old join the endless and Dawg Party pools.
create or replace function public.daily_archive() returns json
language sql stable security definer set search_path = public as $$
  select coalesce(json_agg(json_build_object('day', day, 'prompts', prompts) order by day), '[]'::json)
  from daily_prompts where day <= public._today() - 5
$$;

-- Admin time machine: every stored day, future ones included.
create or replace function public.admin_dailies(p_pw text) returns json
language plpgsql stable security definer set search_path = public as $$
begin
  if not public._admin_ok(p_pw) then raise exception 'Access denied'; end if;
  return (select coalesce(json_agg(json_build_object('day', day, 'prompts', prompts) order by day), '[]'::json) from daily_prompts);
end $$;

-- A finished daily dig sends its answers (the matched answer names, null for a miss). Only today's dig counts,
-- once per browser and once per account.
create or replace function public.log_answers(p_visitor text, p_token text, p_day date, p_answers jsonb) returns void
language plpgsql security definer set search_path = public as $$
declare pid bigint;
begin
  if p_day is distinct from public._today() then return; end if;
  if p_visitor is null or p_visitor !~ '^[a-z0-9]{12,40}$' then return; end if;
  if jsonb_typeof(p_answers) <> 'array' or jsonb_array_length(p_answers) > 7
     or exists (select 1 from jsonb_array_elements(p_answers) x
                where not (jsonb_typeof(x) = 'null' or (jsonb_typeof(x) = 'string' and length(x #>> '{}') between 1 and 80))) then
    return;
  end if;
  if p_token is not null then
    begin pid := public._pid(p_token); exception when others then pid := null; end;
    if pid is not null and exists (select 1 from daily_runs where day = p_day and player_id = pid) then return; end if;
  end if;
  insert into daily_runs(day, visitor, player_id, answers) values (p_day, p_visitor, pid, p_answers)
  on conflict (day, visitor) do nothing;
end $$;

-- How many people said each answer: {"runs": n, "counts": {"0": {"pizza": 12, ...}, "1": {...}}} (keys are prompt numbers from 0).
create or replace function public.answer_counts(p_day date) returns json
language sql stable security definer set search_path = public as $$
  select json_build_object(
    'runs', (select count(*) from daily_runs where day = p_day),
    'counts', coalesce((select json_object_agg(i, o) from (
        select i, json_object_agg(k, n) o from (
          select (t.i - 1)::int i, lower(t.a) k, count(*) n
          from daily_runs r, jsonb_array_elements_text(r.answers) with ordinality t(a, i)
          where r.day = p_day and t.a is not null
          group by 1, 2) c
        group by i) z), '{}'::json))
$$;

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
  public.log_answers(text,text,date,jsonb), public.answer_counts(date)
to anon, authenticated;
