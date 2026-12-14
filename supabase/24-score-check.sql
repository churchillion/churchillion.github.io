-- Churchillion update 24: score check (catches illegitimate daily scores) + full leaderboard.
--   * submit_score now takes the run log (each answer, its tier, and how it was typed: time on the prompt,
--     keystrokes, typing time, pastes, time the tab was hidden). The server re-adds the score from the answers,
--     checks every answer against that day's prompts, and gives the run a suspicion score 0-100 with reasons.
--   * suspicion >= 70: the score is HELD (hidden from the leaderboard, no coins) until an admin approves it.
--     40-69: posted, but listed for an admin to look at. Admins approve or remove from the admin Players page.
--   * get_leaderboard(p_day, p_all): the top 200 by default, everyone with p_all; each row carries the day's total.
-- Run AFTER 23-mythical-tags.sql: Supabase → SQL Editor → New query → paste this whole file → Run. Safe to run again.

alter table public.scores add column if not exists status text not null default 'ok';
alter table public.scores add column if not exists susp int not null default 0;
alter table public.scores add column if not exists reasons jsonb not null default '[]'::jsonb;
alter table public.scores add column if not exists runlog jsonb;
alter table public.scores add column if not exists reviewed_at timestamptz;
do $$ begin
  alter table public.scores add constraint scores_status_chk check (status in ('ok', 'held', 'approved', 'removed'));
exception when duplicate_object then null; end $$;
create index if not exists scores_day_status on public.scores (day, status);

-- Every answer name in a prompt tier ("Name|alias,Name2" -> {"name","name2"}), lower-cased.
create or replace function public._tier_names(p_tier text) returns text[]
language sql immutable as $$
  select coalesce(array_agg(lower(trim(split_part(item, '|', 1)))), '{}')
  from unnest(string_to_array(coalesce(p_tier, ''), ',')) item
$$;

-- The suspicion model. Returns {"susp": 0-100, "reasons": [...], "score": recomputed}.
create or replace function public._score_check(p_pid bigint, p_day date, p_score int, p_depth int, p_log jsonb) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare
  pr jsonb; e jsonb; i int := 0; n int; ti int; pts int; nm text;
  s numeric := 0; why jsonb := '[]'::jsonb; total int := 0;
  krill int := 0; deep int := 0; fast_rare int := 0; pasted int := 0; away int := 0; ghost int := 0; bad int := 0; quick int := 0;
  run_ms bigint := 0; ms int; k int; ty int; len int; pa int; hid int; rare_ms bigint := 0; rare_n int := 0;
  mean numeric; sd numeric; runs int; prev_flags int; mu numeric; sig numeric;
  tp int[] := array[10, 30, 60, 85, 100];
begin
  if p_log is null or jsonb_typeof(p_log) <> 'array' or jsonb_array_length(p_log) <> 7 then
    return jsonb_build_object('susp', 75, 'score', p_score, 'reasons',
      jsonb_build_array('No run data: the score was sent without a full play-through on the site'));
  end if;
  select prompts into pr from daily_prompts where day = p_day;

  for e in select x from jsonb_array_elements(p_log) x loop
    ti := coalesce((e->>'ti')::int, -1);
    pts := case when ti between 0 and 4 then tp[ti + 1] else 0 end;
    total := total + pts;
    nm := lower(trim(coalesce(e->>'n', '')));
    -- the answer has to be in that tier of today's prompt
    if ti >= 0 and pr is not null and not (nm = any(public._tier_names(pr->i->'t'->>ti))) then bad := bad + 1; end if;
    ms := coalesce((e->>'ms')::int, 0); k := coalesce((e->>'k')::int, 0); ty := coalesce((e->>'ty')::int, 0);
    len := coalesce((e->>'len')::int, length(nm)); pa := coalesce((e->>'pa')::int, 0); hid := coalesce((e->>'hid')::int, 0);
    run_ms := run_ms + ms;
    if ti = 4 then krill := krill + 1; end if;
    if ti >= 2 then deep := deep + 1; rare_ms := rare_ms + ms; rare_n := rare_n + 1; end if;
    if ti >= 0 and coalesce((e->>'rl')::int, 0) = 0 then
      if ms > 0 and ms < 1500 then quick := quick + 1; end if;                               -- faster than reading the prompt
      if ti >= 3 and ms > 0 and ms < 4000 then fast_rare := fast_rare + 1; end if;           -- deep answer almost instantly
      if ti >= 3 and len >= 6 and ty > 0 and len * 1000.0 / ty > 14 then fast_rare := fast_rare + 1; end if; -- typed faster than a person types
      if pa > 0 then pasted := pasted + case when ti >= 2 then 2 else 1 end; end if;          -- pasted the answer in
      if ti >= 2 and hid > 2500 then away := away + 1; end if;                                -- left the tab, came back with a deep answer
      if len >= 3 and k = 0 and pa = 0 and coalesce((e->>'mob')::int, 0) = 0 then ghost := ghost + 1; end if; -- text with no keystrokes on a computer
    end if;
    i := i + 1;
  end loop;

  -- 1. integrity
  if total <> p_score or p_depth <> p_score * 10 then
    s := s + 100; why := why || jsonb_build_array(format('Score %s does not match its answers (%s)', p_score, total));
  end if;
  if bad > 0 then s := s + least(100, bad * 45); why := why || jsonb_build_array(format('%s answer(s) are not in the tier they scored', bad)); end if;
  if quick > 0 then s := s + least(60, quick * 20); why := why || jsonb_build_array(format('%s answer(s) landed in under 1.5 seconds', quick)); end if;
  if run_ms > 0 and run_ms < 30000 then s := s + 40; why := why || jsonb_build_array(format('Whole dig took %s seconds', round(run_ms / 1000.0))); end if;
  -- 2. rarity
  if krill >= 4 then s := s + 100; why := why || jsonb_build_array(format('%s One in a Churchillion answers', krill));
  elsif krill = 3 then s := s + 60; why := why || jsonb_build_array('3 One in a Churchillion answers');
  elsif krill = 2 then s := s + 20; why := why || jsonb_build_array('2 One in a Churchillion answers'); end if;
  if p_score >= 600 then s := s + 60; why := why || jsonb_build_array(format('Score of %s (near the 700 maximum)', p_score));
  elsif p_score >= 500 then s := s + 25; why := why || jsonb_build_array(format('Score of %s (top 1%% territory)', p_score)); end if;
  if deep = 7 then s := s + 25; why := why || jsonb_build_array('All 7 answers were Bedrock or deeper'); end if;
  select avg(score), stddev_pop(score) into mu, sig from scores where day = p_day and status in ('ok', 'approved') and player_id <> p_pid;
  if sig > 0 and (p_score - mu) / sig > 3.5 then
    s := s + 15; why := why || jsonb_build_array(format('%s standard deviations above today''s average', round((p_score - mu) / sig, 1)));
  end if;
  -- 3. speed vs. rarity: typing the good answers fast
  if fast_rare >= 3 then s := s + 45; why := why || jsonb_build_array(format('%s fast Fossil/Churchillion answers', fast_rare));
  elsif fast_rare > 0 then s := s + fast_rare * 12; why := why || jsonb_build_array(format('%s fast Fossil/Churchillion answer(s)', fast_rare)); end if;
  if rare_n >= 3 and rare_ms / rare_n < 5000 then
    s := s + 20; why := why || jsonb_build_array(format('Deep answers averaged %s seconds', round(rare_ms / rare_n / 1000.0, 1)));
  end if;
  -- 4. looking answers up
  if pasted > 0 then s := s + least(45, pasted * 12); why := why || jsonb_build_array(format('Pasted answers (%s)', pasted)); end if;
  if away > 0 then s := s + least(45, away * 12); why := why || jsonb_build_array(format('Left the tab before %s deep answer(s)', away)); end if;
  if ghost > 0 then s := s + least(50, ghost * 15); why := why || jsonb_build_array(format('%s answer(s) appeared with no typing', ghost)); end if;
  -- 5. history: a sudden jump over this player's usual scores, or earlier flags
  select count(*), avg(score), stddev_pop(score) into runs, mean, sd from scores
    where player_id = p_pid and day < p_day and status in ('ok', 'approved');
  if runs >= 3 and p_score > mean + greatest(3 * coalesce(sd, 0), 0) + 200 then
    s := s + 20; why := why || jsonb_build_array(format('%s points above their usual %s', round(p_score - mean), round(mean)));
  end if;
  select count(*) into prev_flags from scores where player_id = p_pid and day < p_day and status in ('held', 'removed');
  if prev_flags > 0 then s := s + least(20, prev_flags * 10); why := why || jsonb_build_array(format('%s earlier flagged dig(s)', prev_flags)); end if;

  return jsonb_build_object('susp', least(100, round(s))::int, 'score', total, 'reasons', why);
end $$;

drop function if exists public.submit_score(text, date, int, int);
create or replace function public.submit_score(p_token text, p_day date, p_score int, p_depth int, p_log jsonb default null) returns json
language plpgsql security definer set search_path = public as $$
declare pid bigint := public._pid(p_token); n int; chk jsonb; st text;
begin
  if p_day <> public._today() then raise exception 'That dig has closed'; end if;
  chk := public._score_check(pid, p_day, p_score, p_depth, p_log);
  st := case when (chk->>'susp')::int >= 70 then 'held' else 'ok' end;
  insert into scores(player_id, day, score, depth, status, susp, reasons, runlog)
  values (pid, p_day, p_score, p_depth, st, (chk->>'susp')::int, chk->'reasons', p_log)
  on conflict (player_id, day) do nothing;
  get diagnostics n = row_count;
  if n > 0 and st = 'ok' then update players set coins = coins + p_score where id = pid; end if;
  return json_build_object('posted', n > 0, 'held', n > 0 and st = 'held');
end $$;

drop function if exists public.get_leaderboard(date);
drop function if exists public.get_leaderboard(date, boolean);
create function public.get_leaderboard(p_day date, p_all boolean default false)
returns table(username text, score int, depth int, equipped jsonb, total bigint)
language sql stable security definer set search_path = public as $$
  select p.username, s.score, s.depth, p.equipped, count(*) over ()
  from scores s join players p on p.id = s.player_id
  where s.day = p_day and not p.banned and s.status in ('ok', 'approved')
  order by s.score desc, s.created_at asc
  limit case when p_all then 100000 else 200 end;
$$;

-- Runs to look at for a day: held ones first, then anything with suspicion >= 40.
create or replace function public.admin_flagged(p_pw text, p_day date) returns json
language plpgsql security definer set search_path = public as $$
begin
  if not public._admin_ok(p_pw) then raise exception 'Access denied'; end if;
  return (select coalesce(json_agg(json_build_object('username', p.username, 'score', s.score, 'status', s.status, 'susp', s.susp,
      'reasons', s.reasons, 'log', s.runlog, 'at', s.created_at, 'reviewed', s.reviewed_at)
      order by (s.status = 'held') desc, s.susp desc, s.score desc), '[]'::json)
    from scores s join players p on p.id = s.player_id
    where s.day = coalesce(p_day, public._today()) and (s.status in ('held', 'removed') or s.susp >= 40));
end $$;

-- approve: show it on the board and pay the coins it held back. remove: hide it (they can't post again that day).
create or replace function public.admin_review(p_pw text, p_name text, p_day date, p_action text) returns json
language plpgsql security definer set search_path = public as $$
declare pid bigint; old text; sc int;
begin
  if not public._admin_ok(p_pw) then raise exception 'Access denied'; end if;
  select id into pid from players where username = lower(p_name);
  select status, score into old, sc from scores where player_id = pid and day = p_day;
  if old is null then raise exception 'No score for that player and day'; end if;
  if p_action = 'approve' then
    update scores set status = 'approved', reviewed_at = now() where player_id = pid and day = p_day;
    if old in ('held', 'removed') then update players set coins = coins + sc where id = pid; end if;
  elsif p_action = 'remove' then
    update scores set status = 'removed', reviewed_at = now() where player_id = pid and day = p_day;
    if old in ('ok', 'approved') then update players set coins = greatest(0, coins - sc) where id = pid; end if;
  else raise exception 'Unknown action'; end if;
  return json_build_object('ok', true);
end $$;

------------------------------------------------------------------ permissions
revoke execute on all functions in schema public from public, anon, authenticated;
grant execute on function
  public.sign_up(text,text), public.sign_in(text,text), public.sign_out(text),
  public.submit_score(text,date,int,int,jsonb), public.get_leaderboard(date,boolean),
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
  public.log_archive(text,text,date,int), public.archive_best(text,text), public.admin_archive_stats(text,int),
  public.ping2(text,text,text,text), public.admin_online(text),
  public.shop_today(), public.admin_shop_stats(text,int),
  public.admin_flagged(text,date), public.admin_review(text,text,date,text)
to anon, authenticated;
