-- Churchillion update 14: shop revamp. Name tags (shown on the leaderboard), a daily shop section with a daily deal,
-- podium emotes (secret for now: grp -4, admin preview only) and shop stats for the admin panel.
-- Run AFTER 13-online.sql: Supabase → SQL Editor → New query → paste this whole file → Run. Safe to run again.

alter table public.items drop constraint if exists items_kind_check;
alter table public.items add constraint items_kind_check check (kind in ('hat','tool','skin','tag','emote'));

-- grp -5: daily rotation. Three of these are in the shop each day (Eastern), picked by shop_daily().
insert into public.items (id, kind, price, grp) values
  ('plain',        'tag',   0,    -2),
  ('tag_blue',     'tag',   250,  -5),
  ('tag_green',    'tag',   250,  -5),
  ('tag_red',      'tag',   250,  -5),
  ('tag_orange',   'tag',   300,  -5),
  ('tag_pink',     'tag',   300,  -5),
  ('tag_purple',   'tag',   300,  -5),
  ('tag_teal',     'tag',   350,  -5),
  ('tag_lime',     'tag',   350,  -5),
  ('tag_chrome',   'tag',   500,  -5),
  ('tag_school',   'tag',   600,  -5),
  ('tag_sunset',   'tag',   600,  -5),
  ('tag_gold',     'tag',   1500, 0),
  ('tag_toxic',    'tag',   1800, 0),
  ('tag_icy',      'tag',   2200, 1),
  ('tag_neon',     'tag',   1200, 1),
  ('tag_lava',     'tag',   2200, 2),
  ('tag_zap',      'tag',   1800, 2),
  ('tag_galaxy',   'tag',   2500, 3),
  ('tag_rgb',      'tag',   3000, 3),
  ('noemote',      'emote', 0,    -2),
  ('em_dance',     'emote', 0,    -4),
  ('em_spin',      'emote', 0,    -4),
  ('em_hype',      'emote', 0,    -4),
  ('em_confetti',  'emote', 0,    -4),
  ('em_trophy',    'emote', 0,    -4),
  ('em_fire',      'emote', 0,    -4),
  ('em_float',     'emote', 0,    -4)
on conflict (id) do update set kind = excluded.kind, price = excluded.price, grp = excluded.grp;

-- Today's daily items and today's deal: one item that rotated out of the weekly shop, back for a day at 25% off.
create or replace function public._shop_daily() returns text[]
language sql stable security definer set search_path = public as $$
  select coalesce(array_agg(id), '{}') from (
    select id from items where grp = -5 order by md5(id || public._today()::text) limit 3) x $$;

create or replace function public._shop_deal() returns text
language sql stable security definer set search_path = public as $$
  select id from items where grp >= 0 and grp <> public.shop_group() and price > 0
  order by md5('deal' || id || public._today()::text) limit 1 $$;

create or replace function public._deal_price(p int) returns int
language sql immutable as $$ select (round(p * 0.75 / 10.0) * 10)::int $$;

create or replace function public.shop_today() returns json
language sql stable security definer set search_path = public as $$
  select json_build_object('day', public._today(), 'group', public.shop_group(),
    'daily', to_json(public._shop_daily()),
    'deal', public._shop_deal(),
    'deal_price', (select public._deal_price(price) from items where id = public._shop_deal())) $$;

create or replace function public.buy_item(p_token text, p_item text) returns json
language plpgsql security definer set search_path = public as $$
declare pid bigint := public._pid(p_token); it items; bal int; deal boolean; cost int;
begin
  select * into it from items where id = p_item;
  if not found or it.grp in (-2, -4) then raise exception 'That item isn''t for sale'; end if;
  deal := p_item = public._shop_deal();
  if it.grp = -5 and not (p_item = any(public._shop_daily())) then raise exception 'That item isn''t in today''s shop'; end if;
  if it.grp >= 0 and it.grp <> public.shop_group() and not deal then raise exception 'That item rotated out of the shop'; end if;
  cost := case when deal then public._deal_price(it.price) else it.price end;
  select coins into bal from players where id = pid for update;
  if exists (select 1 from owned where player_id = pid and item = p_item) then raise exception 'You already own that'; end if;
  if bal < cost then raise exception 'Not enough coins'; end if;
  update players set coins = coins - cost where id = pid;
  insert into owned(player_id, item) values (pid, p_item);
  return public._profile(pid);
end $$;

-- Taking an equipped item puts the default back on (now also for name tags and emotes).
create or replace function public.admin_give(p_pw text, p_name text, p_item text, p_take boolean) returns json
language plpgsql security definer set search_path = public as $$
declare pid bigint; it items; def text;
begin
  if not public._admin_ok(p_pw) then raise exception 'Access denied'; end if;
  select id into pid from players where username = lower(p_name);
  if pid is null then raise exception 'No such player'; end if;
  select * into it from items where id = p_item;
  if not found then raise exception 'No such item'; end if;
  if p_take then
    delete from owned where player_id = pid and item = p_item;
    def := case it.kind when 'skin' then 'digger' when 'hat' then 'hardhat' when 'tag' then 'plain' when 'emote' then 'noemote' else 'shovel' end;
    update players set equipped = equipped || jsonb_build_object(it.kind, def) where id = pid and equipped ->> it.kind = p_item;
  else
    insert into owned(player_id, item) values (pid, p_item) on conflict do nothing;
  end if;
  return json_build_object('owned', exists (select 1 from owned where player_id = pid and item = p_item));
end $$;

-- Shop stats for the admin panel: how many players spend their coins, and what sells.
create or replace function public.admin_shop_stats(p_pw text, p_days int) returns json
language plpgsql security definer set search_path = public as $$
declare since timestamptz := now() - make_interval(days => greatest(1, least(coalesce(p_days, 7), 365)));
begin
  if not public._admin_ok(p_pw) then raise exception 'Access denied'; end if;
  return json_build_object(
    'buys', (select count(*) from owned o join items i on i.id = o.item where o.created_at >= since and i.price > 0),
    'buyers', (select count(distinct o.player_id) from owned o join items i on i.id = o.item where o.created_at >= since and i.price > 0),
    'spent', (select coalesce(sum(i.price), 0) from owned o join items i on i.id = o.item where o.created_at >= since and i.price > 0),
    'players', (select count(*) from players),
    'ever_bought', (select count(distinct o.player_id) from owned o join items i on i.id = o.item where i.price > 0),
    'can_afford', (select count(*) from players where coins >= 250),
    'banked', (select coalesce(sum(coins), 0) from players),
    'top', (select coalesce(json_agg(x), '[]'::json) from (
      select o.item, count(*) as n from owned o join items i on i.id = o.item
      where o.created_at >= since and i.price > 0 group by o.item order by n desc, o.item limit 8) x),
    'by_day', (select coalesce(json_agg(x order by x.day), '[]'::json) from (
      select (o.created_at at time zone 'America/New_York')::date as day, count(*) as n
      from owned o join items i on i.id = o.item where o.created_at >= since and i.price > 0 group by 1) x));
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
  public.log_archive(text,text,date,int), public.archive_best(text,text), public.admin_archive_stats(text,int),
  public.ping2(text,text,text,text), public.admin_online(text),
  public.shop_today(), public.admin_shop_stats(text,int)
to anon, authenticated;
