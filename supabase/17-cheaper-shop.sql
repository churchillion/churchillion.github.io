-- Churchillion update 17: everything in the shop is 40% cheaper (rounded to the nearest 10 coins),
-- a few hand-set prices, and Spider-Verse goes on sale.
-- Run AFTER 16-more-admin-tags.sql: Supabase → SQL Editor → New query → paste this whole file → Run. Safe to run again.

update public.items i set price = v.price
from (values
  ('jake', 3000),
  ('fan', 540),
  ('skeleton', 960),
  ('gym', 420),
  ('robot', 600),
  ('lab', 600),
  ('astro', 1080),
  ('night', 480),
  ('lunch', 660),
  ('beanie', 120),
  ('gradcap', 270),
  ('crown', 840),
  ('cap', 150),
  ('cone', 180),
  ('viking', 390),
  ('propeller', 210),
  ('tophat', 330),
  ('halo', 720),
  ('party', 120),
  ('chef', 210),
  ('miner', 360),
  ('pickaxe', 210),
  ('pencil', 150),
  ('spoon', 90),
  ('goldshovel', 1200),
  ('plunger', 120),
  ('drill', 540),
  ('lax', 240),
  ('calc', 270),
  ('crystal', 900),
  ('tag_blue', 150),
  ('tag_green', 150),
  ('tag_red', 150),
  ('tag_orange', 180),
  ('tag_pink', 180),
  ('tag_purple', 180),
  ('tag_teal', 210),
  ('tag_lime', 210),
  ('tag_chrome', 300),
  ('tag_school', 360),
  ('tag_sunset', 360),
  ('tag_gold', 900),
  ('tag_toxic', 1080),
  ('tag_icy', 1250),
  ('tag_neon', 650),
  ('tag_lava', 1320),
  ('tag_zap', 1080),
  ('tag_galaxy', 1500),
  ('tag_rgb', 1800)
) as v(id, price)
where i.id = v.id;

-- Spider-Verse leaves the admin-only list and joins the weekly shop (same week as Frostbite) as an epic tag.
update public.items set price = 1250, grp = 1 where id = 'tag_spidey';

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
