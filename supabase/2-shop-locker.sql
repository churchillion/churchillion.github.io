-- Churchillion update 2: coins, shop, locker, admin.
-- Run AFTER setup.sql: Supabase → SQL Editor → New query → paste this whole file → Run. Safe to run again.
-- Coins, owned items and equipped items live here, so they follow each account to every device.
-- The admin password is NOT in this file (the repo is public). Set it with the one-line snippet you were given privately.

alter table public.players add column if not exists coins int not null default 0;
alter table public.players add column if not exists equipped jsonb not null default '{}'::jsonb;

-- grp: -2 starter (everyone has it, not sold) · -1 always in the shop · 0..3 weekly rotation group
create table if not exists public.items (
  id text primary key,
  kind text not null check (kind in ('hat','tool','skin')),
  price int not null check (price >= 0),
  grp int not null
);
create table if not exists public.owned (
  player_id bigint not null references public.players on delete cascade,
  item text not null references public.items on delete cascade,
  created_at timestamptz not null default now(),
  primary key (player_id, item)
);
create table if not exists public.admin_cfg (
  id int primary key default 1 check (id = 1),
  pass_hash text not null
);
alter table public.items enable row level security;
alter table public.owned enable row level security;
alter table public.admin_cfg enable row level security;
revoke all on public.items, public.owned, public.admin_cfg from anon, authenticated;

insert into public.items (id, kind, price, grp) values
  ('digger','skin',0,-2),
  ('jake','skin',5000,-1),
  ('fan','skin',900,0),
  ('skeleton','skin',1600,0),
  ('gym','skin',700,1),
  ('robot','skin',1500,1),
  ('lab','skin',1000,2),
  ('astro','skin',1800,2),
  ('night','skin',800,3),
  ('lunch','skin',1100,3),
  ('none','hat',0,-2),
  ('hardhat','hat',0,-2),
  ('beanie','hat',200,0),
  ('gradcap','hat',450,0),
  ('crown','hat',1400,0),
  ('cap','hat',250,1),
  ('cone','hat',300,1),
  ('viking','hat',650,1),
  ('propeller','hat',350,2),
  ('tophat','hat',550,2),
  ('halo','hat',1200,2),
  ('party','hat',200,3),
  ('chef','hat',350,3),
  ('miner','hat',600,3),
  ('shovel','tool',0,-2),
  ('pickaxe','tool',350,0),
  ('pencil','tool',250,0),
  ('spoon','tool',150,1),
  ('goldshovel','tool',2000,1),
  ('plunger','tool',200,2),
  ('drill','tool',900,2),
  ('lax','tool',400,3),
  ('calc','tool',450,3),
  ('crystal','tool',1500,3)
on conflict (id) do update set kind = excluded.kind, price = excluded.price, grp = excluded.grp;

create or replace function public._today() returns date
language sql stable as $$ select (now() at time zone 'America/New_York')::date $$;

-- Shop rotates every Monday (Eastern). Week 0 starts Monday 2026-11-30.
create or replace function public.shop_group() returns int
language sql stable as $$ select ((((public._today() - date '2026-11-30') / 7) % 4 + 4) % 4)::int $$;

create or replace function public._pid(p_token text) returns bigint
language plpgsql stable security definer set search_path = public as $$
declare pid bigint;
begin
  select player_id into pid from sessions where token = p_token;
  if pid is null then raise exception 'Please sign in again'; end if;
  return pid;
end $$;

create or replace function public._profile(pid bigint) returns json
language sql stable security definer set search_path = public as $$
  select json_build_object(
    'username', p.username,
    'coins', p.coins,
    'equipped', p.equipped,
    'owned', coalesce((select json_agg(o.item order by o.created_at) from owned o where o.player_id = p.id), '[]'::json),
    'today', (select json_build_object('score', s.score, 'depth', s.depth) from scores s where s.player_id = p.id and s.day = public._today()),
    'shop_group', public.shop_group())
  from players p where p.id = pid $$;

create or replace function public.get_profile(p_token text) returns json
language plpgsql stable security definer set search_path = public as $$
begin return public._profile(public._pid(p_token)); end $$;

create or replace function public.buy_item(p_token text, p_item text) returns json
language plpgsql security definer set search_path = public as $$
declare pid bigint := public._pid(p_token); it items; bal int;
begin
  select * into it from items where id = p_item;
  if not found or it.grp = -2 then raise exception 'That item isn''t for sale'; end if;
  if it.grp >= 0 and it.grp <> public.shop_group() then raise exception 'That item rotated out of the shop'; end if;
  select coins into bal from players where id = pid for update;
  if exists (select 1 from owned where player_id = pid and item = p_item) then raise exception 'You already own that'; end if;
  if bal < it.price then raise exception 'Not enough coins'; end if;
  update players set coins = coins - it.price where id = pid;
  insert into owned(player_id, item) values (pid, p_item);
  return public._profile(pid);
end $$;

create or replace function public.equip(p_token text, p_slot text, p_item text) returns json
language plpgsql security definer set search_path = public as $$
declare pid bigint := public._pid(p_token); it items;
begin
  select * into it from items where id = p_item;
  if not found or it.kind <> p_slot then raise exception 'That doesn''t go there'; end if;
  if it.grp <> -2 and not exists (select 1 from owned where player_id = pid and item = p_item) then raise exception 'You don''t own that yet'; end if;
  update players set equipped = equipped || jsonb_build_object(p_slot, p_item) where id = pid;
  return public._profile(pid);
end $$;

-- Same as before, plus: a newly posted daily score is paid out as coins.
create or replace function public.submit_score(p_token text, p_day date, p_score int, p_depth int) returns json
language plpgsql security definer set search_path = public as $$
declare pid bigint; n int;
begin
  select player_id into pid from sessions where token = p_token;
  if pid is null then raise exception 'Please sign in again'; end if;
  if p_day <> public._today() then raise exception 'That dig has closed'; end if;
  insert into scores(player_id, day, score, depth) values (pid, p_day, p_score, p_depth)
  on conflict (player_id, day) do nothing;
  get diagnostics n = row_count;
  if n > 0 then update players set coins = coins + p_score where id = pid; end if;
  return json_build_object('posted', n > 0);
end $$;

drop function if exists public.get_leaderboard(date);
create function public.get_leaderboard(p_day date) returns table(username text, score int, depth int, equipped jsonb)
language sql stable security definer set search_path = public as $$
  select p.username, s.score, s.depth, p.equipped from scores s join players p on p.id = s.player_id
  where s.day = p_day order by s.score desc, s.created_at asc limit 200;
$$;

create or replace function public._admin_ok(p_pw text) returns boolean
language plpgsql security definer set search_path = public, extensions as $$
declare h text;
begin
  select pass_hash into h from admin_cfg where id = 1;
  if h is not null and h = crypt(coalesce(p_pw, ''), h) then return true; end if;
  perform pg_sleep(1);  -- slows down password guessing
  return false;
end $$;

create or replace function public.admin_check(p_pw text) returns boolean
language plpgsql security definer set search_path = public as $$
begin return public._admin_ok(p_pw); end $$;

-- p_coins can be negative (take). p_item '*' means every item. p_take removes instead of gives.
create or replace function public.admin_grant(p_token text, p_pw text, p_coins int, p_item text, p_take boolean) returns json
language plpgsql security definer set search_path = public as $$
declare pid bigint := public._pid(p_token);
begin
  if not public._admin_ok(p_pw) then raise exception 'Access denied'; end if;
  if coalesce(p_coins, 0) <> 0 then
    update players set coins = greatest(0, least(2000000000, coins::bigint + p_coins))::int where id = pid;
  end if;
  if p_item = '*' then
    if p_take then delete from owned where player_id = pid;
    else insert into owned(player_id, item) select pid, id from items where grp <> -2 on conflict do nothing; end if;
  elsif p_item is not null then
    if p_take then delete from owned where player_id = pid and item = p_item;
    else insert into owned(player_id, item) select pid, id from items where id = p_item on conflict do nothing; end if;
  end if;
  return public._profile(pid);
end $$;

revoke execute on all functions in schema public from public, anon, authenticated;
grant execute on function
  public.sign_up(text,text), public.sign_in(text,text), public.sign_out(text),
  public.submit_score(text,date,int,int), public.get_leaderboard(date),
  public.get_profile(text), public.buy_item(text,text), public.equip(text,text,text),
  public.admin_check(text), public.admin_grant(text,text,int,text,boolean)
to anon, authenticated;
