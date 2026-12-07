-- Online now: the admin Players page gets an "Online now" tab showing who's on the site and what they're doing.
--   * presence gets a detail (prompt number, party room, archive day…) and the time the player got to their current spot.
--   * ping2 is ping plus that detail. The old ping still works for tabs that haven't reloaded yet.
-- Run AFTER 12-archive.sql: Supabase → SQL Editor → New query → paste this whole file → Run. Safe to run again.

alter table public.presence add column if not exists detail text;
alter table public.presence add column if not exists place_since timestamptz not null default now();

create or replace function public.ping2(p_visitor text, p_token text, p_place text, p_detail text) returns json
language plpgsql security definer set search_path = public as $$
declare pid bigint; f server_fx; pl text := left(coalesce(nullif(p_place, ''), 'menu'), 12);
begin
  if p_visitor is not null and p_visitor ~ '^[a-z0-9]{12,40}$' then
    if p_token is not null then select player_id into pid from sessions where token = p_token; end if;
    insert into presence(visitor, player_id, place, detail, last_seen, place_since)
    values (p_visitor, pid, pl, left(p_detail, 40), now(), now())
    on conflict (visitor) do update set player_id = excluded.player_id, place = excluded.place, detail = excluded.detail, last_seen = now(),
      place_since = case when presence.place is distinct from excluded.place or presence.last_seen < now() - interval '40 seconds'
                         then now() else presence.place_since end;
  end if;
  select * into f from server_fx where id = 1;
  if f.until > now() then
    return json_build_object('n', f.n, 'effect', f.effect, 'msg', f.msg, 'ms_left', (extract(epoch from (f.until - now())) * 1000)::bigint);
  end if;
  return json_build_object('n', f.n, 'effect', null);
end $$;

-- Everyone seen in the last 40 seconds, signed in or not.
create or replace function public.admin_online(p_pw text) returns json
language plpgsql stable security definer set search_path = public as $$
begin
  if not public._admin_ok(p_pw) then raise exception 'Access denied'; end if;
  return (select coalesce(json_agg(x order by x.username is null, x.place, x.since desc), '[]'::json) from (
    select right(pr.visitor, 4) as tag, p.username, p.equipped, p.banned, pr.place, pr.detail,
      extract(epoch from (now() - pr.place_since))::int as since,
      extract(epoch from (now() - pr.last_seen))::int as seen
    from presence pr left join players p on p.id = pr.player_id
    where pr.last_seen > now() - interval '40 seconds') x);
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
  public.ping2(text,text,text,text), public.admin_online(text)
to anon, authenticated;
