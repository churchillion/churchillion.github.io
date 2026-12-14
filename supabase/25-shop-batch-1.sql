-- Churchillion update 25: new shop batch (Dec 14, 2026).
--   Featured this week (with Molten): Hyperdrive name tag (epic, 1,250), Ski Patrol skin (epic, 960), Snow Day skin (rare, 540).
--   Daily rotation: Peppermint name tag (rare, 480), Matcha name tag (uncommon, 240), Referee skin (uncommon, 360),
--   all three pinned into today's daily shop.
-- Run AFTER 24-score-check.sql: Supabase → SQL Editor → New query → paste this whole file → Run. Safe to run again.

insert into public.items (id, kind, price, grp) values
  ('tag_hyper', 'tag', 1250, 2),
  ('skipatrol', 'skin', 960, 2),
  ('snowday', 'skin', 540, 2),
  ('tag_pepper', 'tag', 480, -5),
  ('tag_matcha', 'tag', 240, -5),
  ('referee', 'skin', 360, -5)
on conflict (id) do update set kind = excluded.kind, price = excluded.price, grp = excluded.grp;

insert into public.shop_daily_pin (day, id) values
  ('2026-12-14', 'tag_pepper'),
  ('2026-12-14', 'tag_matcha'),
  ('2026-12-14', 'referee')
on conflict do nothing;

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
