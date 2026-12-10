-- Churchillion update 20: the daily shop rotates through every daily item before repeating,
-- admins can pin an item to a day, and a new rare name tag (Cotton Candy) is pinned for Dec 10, 2026.
-- Run AFTER 19-basic-tags.sql: Supabase -> SQL Editor -> New query -> paste this whole file -> Run. Safe to run again.

insert into public.items (id, kind, price, grp) values ('tag_candy', 'tag', 540, -5)
on conflict (id) do update set kind = excluded.kind, price = excluded.price, grp = excluded.grp;

create table if not exists public.shop_daily_pin (
  day date not null,
  id text not null references public.items on delete cascade,
  primary key (day, id)
);
alter table public.shop_daily_pin enable row level security;

insert into public.shop_daily_pin (day, id) values ('2026-12-10', 'tag_candy') on conflict do nothing;

-- Daily items sit in a fixed shuffled order; each day takes the next 3, so nothing repeats
-- until the whole list has been shown. Items pinned to today come first.
create or replace function public._shop_daily() returns text[]
language sql stable security definer set search_path = public as $$
  with pool as (
    select id, row_number() over (order by md5('churchillion' || id)) - 1 as k, count(*) over () as n
    from items where grp = -5),
  pins as (
    select p.id from shop_daily_pin p join items i on i.id = p.id
    where p.day = public._today() and i.grp = -5),
  d as (select (public._today() - date '2026-01-01') as di),
  pick as (
    select id, 0 as o, 0 as r from pins
    union all
    select id, 1, ((k - (d.di * 3) % n) + n) % n from pool, d where id not in (select id from pins))
  select coalesce(array_agg(id order by o, r), '{}') from (select id, o, r from pick order by o, r limit 3) x $$;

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
