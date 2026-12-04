-- Churchillion update 10: link a daily dig's saved answers to an account when someone finishes signed out and signs in after,
-- so their answers show up in the leaderboard's top 3 breakdown.
-- Run AFTER 9-top-answers-rgb.sql: Supabase → SQL Editor → New query → paste this whole file → Run. Safe to run again.

create or replace function public.claim_run(p_visitor text, p_token text, p_day date) returns void
language plpgsql security definer set search_path = public as $$
declare pid bigint := public._pid(p_token);
begin
  if p_day is distinct from public._today() or p_visitor is null then return; end if;
  if exists (select 1 from daily_runs where day = p_day and player_id = pid) then return; end if;
  update daily_runs set player_id = pid where day = p_day and visitor = p_visitor and player_id is null;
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
  public.claim_run(text,text,date)
to anon, authenticated;
