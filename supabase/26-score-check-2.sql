-- Churchillion update 26: score check fixes.
--   * A dig that couldn't be tracked (played on an older copy of the site, or started before the update) now posts
--     automatically if it's 475 or less, flagged at 55 so it still shows in Score check. Over 475 is still held.
--   * Answers from before the update no longer count as "appeared with no typing".
--   * top_runs (the podium's "see their answers") skips held and removed scores, so it matches the leaderboard.
--   * Re-checks the held scores already posted on Dec 14 and 15 with the new rules (pays the coins for any that now post).
-- Run AFTER 25-shop-batch-1.sql: Supabase → SQL Editor → New query → paste this whole file → Run. Safe to run again.

create or replace function public._score_check(p_pid bigint, p_day date, p_score int, p_depth int, p_log jsonb) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare
  pr jsonb; e jsonb; i int := 0; n int; ti int; pts int; nm text;
  s numeric := 0; why jsonb := '[]'::jsonb; total int := 0;
  krill int := 0; deep int := 0; fast_rare int := 0; pasted int := 0; away int := 0; ghost int := 0; bad int := 0; quick int := 0;
  run_ms bigint := 0; ms int; k int; ty int; len int; pa int; hid int; rare_ms bigint := 0; rare_n int := 0;
  mean numeric; sd numeric; untr int := 0; runs int; prev_flags int; mu numeric; sig numeric;
  tp int[] := array[10, 30, 60, 85, 100];
begin
  if p_log is null or jsonb_typeof(p_log) <> 'array' or jsonb_array_length(p_log) <> 7 then
    return jsonb_build_object('susp', case when p_score <= 475 then 55 else 75 end, 'score', p_score, 'reasons',
      jsonb_build_array(case when p_score <= 475
        then 'Not tracked (played on an older copy of the site), posted because it''s 475 or less'
        else 'Not tracked (played on an older copy of the site), held because it''s over 475' end));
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
    if not (e ? 'ms') then untr := untr + 1;
    elsif ti >= 0 and coalesce((e->>'rl')::int, 0) = 0 then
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
  if untr = 0 and run_ms > 0 and run_ms < 30000 then s := s + 40; why := why || jsonb_build_array(format('Whole dig took %s seconds', round(run_ms / 1000.0))); end if;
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

  if untr > 0 then
    why := why || jsonb_build_array(format('%s answer(s) not tracked (dig started on an older copy of the site)', untr));
    s := greatest(s, case when p_score <= 475 then 55 else 75 end);
  end if;
  return jsonb_build_object('susp', least(100, round(s))::int, 'score', total, 'reasons', why);
end $$;

create or replace function public.top_runs(p_day date, p_visitor text, p_token text) returns json
language plpgsql security definer set search_path = public as $$
declare pid bigint;
begin
  if p_day is null or p_day > public._today() then return '[]'::json; end if;
  if p_day = public._today() then
    if p_token is not null then
      begin pid := public._pid(p_token); exception when others then pid := null; end;
    end if;
    if not exists (select 1 from daily_runs where day = p_day and (visitor = p_visitor or (pid is not null and player_id = pid))) then
      raise exception 'Finish today''s dig to see the top answers';
    end if;
  end if;
  return (select coalesce(json_agg(x), '[]'::json) from (
    select p.username, s.score,
      (select r.answers from daily_runs r where r.day = s.day and r.player_id = s.player_id order by r.at limit 1) as answers
    from scores s join players p on p.id = s.player_id
    where s.day = p_day and not p.banned and s.status in ('ok', 'approved')
    order by s.score desc, s.created_at asc limit 3) x);
end $$;

-- re-check held scores from the last two days with the new rules
do $$
declare r record; chk jsonb;
begin
  for r in select player_id, day, score, depth, runlog from scores where status = 'held' and day >= '2026-12-14' and reviewed_at is null loop
    chk := public._score_check(r.player_id, r.day, r.score, r.depth, r.runlog);
    update scores set susp = (chk->>'susp')::int, reasons = chk->'reasons',
      status = case when (chk->>'susp')::int >= 70 then 'held' else 'ok' end
    where player_id = r.player_id and day = r.day;
    if (chk->>'susp')::int < 70 then update players set coins = coins + r.score where id = r.player_id; end if;
  end loop;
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
