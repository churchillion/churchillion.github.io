-- Churchillion update 11: admin player list shows every account (newest first by default), with a total and paging.
-- Run AFTER 10-claim-run.sql: Supabase → SQL Editor → New query → paste this whole file → Run. Safe to run again.

create or replace function public.admin_players2(p_pw text, p_q text, p_sort text, p_off int) returns json
language plpgsql security definer set search_path = public as $$
declare q text := lower(coalesce(p_q, ''));
begin
  if not public._admin_ok(p_pw) then raise exception 'Access denied'; end if;
  return json_build_object(
    'total', (select count(*) from players),
    'today', (select count(*) from players where (created_at at time zone 'America/New_York')::date = public._today()),
    'matches', (select count(*) from players where username like '%' || q || '%'),
    'rows', (select coalesce(json_agg(x), '[]'::json) from (
      select p.username, p.coins, p.banned, p.created_at, p.equipped,
        exists (select 1 from owned o where o.player_id = p.id and o.item = 'rgbdawg') as rgb,
        (select score from scores s where s.player_id = p.id and s.day = public._today()) as today,
        (select count(*) from scores s where s.player_id = p.id) as days,
        (select coalesce(sum(score), 0) from scores s where s.player_id = p.id) as earned
      from players p where p.username like '%' || q || '%'
      order by (p.username = q) desc,
        case when p_sort = 'coins' then p.coins end desc nulls last,
        case when p_sort = 'name' then p.username end asc,
        p.created_at desc, p.username
      limit 50 offset greatest(0, least(coalesce(p_off, 0), 100000))) x));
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
  public.claim_run(text,text,date), public.admin_players2(text,text,text,int)
to anon, authenticated;
