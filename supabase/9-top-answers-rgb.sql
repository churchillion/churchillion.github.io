-- Churchillion update 9: top 3 answer breakdowns on the leaderboard, and a secret skin (RGB Dawg) that only admins can hand out.
-- Run AFTER 8-admin-players-eq.sql: Supabase → SQL Editor → New query → paste this whole file → Run. Safe to run again.

-- grp -4: secret. Never sold in the shop; only admins can give it out.
insert into public.items (id, kind, price, grp) values ('rgbdawg', 'skin', 0, -4)
on conflict (id) do update set kind = excluded.kind, price = excluded.price, grp = excluded.grp;

create or replace function public.buy_item(p_token text, p_item text) returns json
language plpgsql security definer set search_path = public as $$
declare pid bigint := public._pid(p_token); it items; bal int;
begin
  select * into it from items where id = p_item;
  if not found or it.grp in (-2, -4) then raise exception 'That item isn''t for sale'; end if;
  if it.grp >= 0 and it.grp <> public.shop_group() then raise exception 'That item rotated out of the shop'; end if;
  select coins into bal from players where id = pid for update;
  if exists (select 1 from owned where player_id = pid and item = p_item) then raise exception 'You already own that'; end if;
  if bal < it.price then raise exception 'Not enough coins'; end if;
  update players set coins = coins - it.price where id = pid;
  insert into owned(player_id, item) values (pid, p_item);
  return public._profile(pid);
end $$;

-- Admin player list: give or take an item from any player. Taking an equipped item puts the default back on.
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
    def := case it.kind when 'skin' then 'digger' when 'hat' then 'hardhat' else 'shovel' end;
    update players set equipped = equipped || jsonb_build_object(it.kind, def) where id = pid and equipped ->> it.kind = p_item;
  else
    insert into owned(player_id, item) values (pid, p_item) on conflict do nothing;
  end if;
  return json_build_object('owned', exists (select 1 from owned where player_id = pid and item = p_item));
end $$;

-- The admin player list also says who has the secret skin.
create or replace function public.admin_players(p_pw text, p_q text) returns json
language plpgsql security definer set search_path = public as $$
begin
  if not public._admin_ok(p_pw) then raise exception 'Access denied'; end if;
  return (select coalesce(json_agg(x), '[]'::json) from (
    select p.username, p.coins, p.banned, p.created_at, p.equipped,
      exists (select 1 from owned o where o.player_id = p.id and o.item = 'rgbdawg') as rgb,
      (select score from scores s where s.player_id = p.id and s.day = public._today()) as today,
      (select count(*) from scores s where s.player_id = p.id) as days,
      (select coalesce(sum(score), 0) from scores s where s.player_id = p.id) as earned
    from players p where p.username like '%' || lower(coalesce(p_q, '')) || '%'
    order by (p.username = lower(coalesce(p_q, ''))) desc, p.coins desc, p.username limit 40) x);
end $$;

-- Answers of the top 3 real players on a day's leaderboard. For today, only people who finished today's dig can look.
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
    where s.day = p_day and not p.banned
    order by s.score desc, s.created_at asc limit 3) x);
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
  public.top_runs(date,text,text), public.admin_give(text,text,text,boolean)
to anon, authenticated;
