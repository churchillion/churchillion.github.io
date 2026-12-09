-- Churchillion update 19: 13 plain-color common name tags (100 coins, always in stock),
-- and the old daily solid-color tags become uncommon gradients.
-- Run AFTER 18-admin-tags-3.sql: Supabase -> SQL Editor -> New query -> paste this whole file -> Run. Safe to run again.

insert into public.items (id, kind, price, grp) values
  ('tag_c_red', 'tag', 100, -1),
  ('tag_c_orange', 'tag', 100, -1),
  ('tag_c_yellow', 'tag', 100, -1),
  ('tag_c_lime', 'tag', 100, -1),
  ('tag_c_green', 'tag', 100, -1),
  ('tag_c_teal', 'tag', 100, -1),
  ('tag_c_sky', 'tag', 100, -1),
  ('tag_c_blue', 'tag', 100, -1),
  ('tag_c_purple', 'tag', 100, -1),
  ('tag_c_pink', 'tag', 100, -1),
  ('tag_c_white', 'tag', 100, -1),
  ('tag_c_silver', 'tag', 100, -1),
  ('tag_c_brown', 'tag', 100, -1)
on conflict (id) do update set kind = excluded.kind, price = excluded.price, grp = excluded.grp;

update public.items i set price = v.price
from (values
  ('tag_blue', 200),
  ('tag_green', 200),
  ('tag_red', 200),
  ('tag_orange', 240),
  ('tag_pink', 240),
  ('tag_purple', 240),
  ('tag_teal', 270),
  ('tag_lime', 270)
) as v(id, price)
where i.id = v.id;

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
  public.log_archive(text,text,date,int), public.archive_best(text,text), public.admin_archive_stats(text,int),
  public.ping2(text,text,text,text), public.admin_online(text),
  public.shop_today(), public.admin_shop_stats(text,int)
to anon, authenticated;
