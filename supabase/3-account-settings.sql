-- Churchillion update 3: account settings (stats, rename, change password, sign out everywhere, delete account).
-- Run AFTER 2-shop-locker.sql: Supabase → SQL Editor → New query → paste this whole file → Run. Safe to run again.

create or replace function public.account_info(p_token text) returns json
language plpgsql stable security definer set search_path = public as $$
declare pid bigint := public._pid(p_token); r json;
begin
  select json_build_object(
    'created_at', p.created_at,
    'days', count(s.day),
    'best', coalesce(max(s.score), 0),
    'total', coalesce(sum(s.score), 0),
    'sessions', (select count(*) from sessions x where x.player_id = p.id))
  into r
  from players p left join scores s on s.player_id = p.id
  where p.id = pid group by p.id;
  return r;
end $$;

create or replace function public.rename(p_token text, p_new text) returns json
language plpgsql security definer set search_path = public as $$
declare pid bigint := public._pid(p_token); u text := lower(trim(p_new));
begin
  if u !~ '^[a-z0-9_]{3,16}$' then raise exception 'Usernames are 3–16 letters, numbers or _'; end if;
  if public.bad_name(u) then raise exception 'That username isn''t allowed. Pick another one.'; end if;
  begin
    update players set username = u where id = pid;
  exception when unique_violation then raise exception 'That username is taken'; end;
  return public._profile(pid);
end $$;

-- Changing the password signs the account out everywhere else.
create or replace function public.change_password(p_token text, p_old text, p_new text) returns json
language plpgsql security definer set search_path = public, extensions as $$
declare pid bigint := public._pid(p_token); h text;
begin
  select pass_hash into h from players where id = pid;
  if h <> crypt(coalesce(p_old, ''), h) then perform pg_sleep(1); raise exception 'Current password is wrong'; end if;
  if length(coalesce(p_new, '')) < 6 then raise exception 'New password needs at least 6 characters'; end if;
  update players set pass_hash = crypt(p_new, gen_salt('bf', 8)) where id = pid;
  delete from sessions where player_id = pid and token <> p_token;
  return json_build_object('ok', true);
end $$;

create or replace function public.sign_out_all(p_token text) returns void
language plpgsql security definer set search_path = public as $$
declare pid bigint := public._pid(p_token);
begin
  delete from sessions where player_id = pid;
end $$;

-- Deletes the player, their scores, items and sessions. Cannot be undone.
create or replace function public.delete_account(p_token text, p_password text) returns json
language plpgsql security definer set search_path = public, extensions as $$
declare pid bigint := public._pid(p_token); h text;
begin
  select pass_hash into h from players where id = pid;
  if h <> crypt(coalesce(p_password, ''), h) then perform pg_sleep(1); raise exception 'Password is wrong'; end if;
  delete from players where id = pid;
  return json_build_object('ok', true);
end $$;

revoke execute on all functions in schema public from public, anon, authenticated;
grant execute on function
  public.sign_up(text,text), public.sign_in(text,text), public.sign_out(text),
  public.submit_score(text,date,int,int), public.get_leaderboard(date),
  public.get_profile(text), public.buy_item(text,text), public.equip(text,text,text),
  public.admin_check(text), public.admin_grant(text,text,int,text,boolean),
  public.account_info(text), public.rename(text,text), public.change_password(text,text,text),
  public.sign_out_all(text), public.delete_account(text,text)
to anon, authenticated;
