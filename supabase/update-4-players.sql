-- Football XI · update 4: "Players" on the owner dashboard.
-- Run once in Supabase: SQL Editor → paste this whole file → Run.
--
-- A player is a device that actually PLAYED in the period, not one that only opened the page.
-- Playing means at least one of:
--   • kicked off a match (ranked, career, friendly or online)
--   • drafted: started a draft, spun or re-rolled, or picked a player
--   • career: started a career, played or simmed a week, bought, sold, loaned, scouted or picked a player
--   • collection: opened a pack, bought from the shop, put a player in the squad, or played the Champions League
-- Menu clicks, tabs, settings, logging in and just looking around do NOT count.

create or replace function public.fxi_is_play(ev_name text, props jsonb)
returns text language sql immutable as $$
  select case
    when ev_name = 'match_start' then 'match'
    when ev_name <> 'act' then null
    when props->>'a' in ('start', 'spin', 'reroll', 'choose', 'assign', 'restart') then 'draft'
    when props->>'a' in ('career-start', 'career-next', 'career-sim', 'career-auto', 'career-buy', 'career-sell',
                         'career-pick', 'career-loan-in', 'career-loan-out', 'career-scout', 'career-scout-hire',
                         'career-neg-offer', 'career-neg-accept', 'career-lu', 'career-formation') then 'career'
    when props->>'a' in ('open-pack', 'shop-buy', 'squad-assign', 'enter-ucl', 'ucl-sim') then 'collection'
    else null end
$$;

create or replace function public.admin_players(hours int default 24, admin_key text default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  h int := least(greatest(coalesce(hours, 24), 1), 24*90);
  t0 timestamptz := now() - make_interval(hours => least(greatest(coalesce(hours, 24), 1), 24*90));
  p0 timestamptz := now() - 2 * make_interval(hours => least(greatest(coalesce(hours, 24), 1), 24*90));
  out jsonb;
begin
  if not public.is_admin(admin_key) then raise exception 'not allowed'; end if;

  -- every playing event, tagged with what kind of play it was
  create temp table _pl on commit drop as
    select e.did, e.ts, public.fxi_is_play(e.name, e.props) kind,
           case when e.name = 'match_start' then coalesce(e.props->>'mode', 'other') end mode
    from public.events e
    where (e.name = 'match_start' or e.name = 'act') and public.fxi_is_play(e.name, e.props) is not null;

  create temp table _plfirst on commit drop as
    select did, min(ts) first_ts from _pl group by did;

  select jsonb_build_object(
    'hours', h,
    'now', (select jsonb_build_object(
        'players', count(distinct did),
        'new_players', count(distinct did) filter (where did in (select did from _plfirst where first_ts >= t0)),
        'drafters', count(distinct did) filter (where kind = 'draft'),
        'career', count(distinct did) filter (where kind = 'career'),
        'collection', count(distinct did) filter (where kind = 'collection'),
        'match', count(distinct did) filter (where kind = 'match'),
        'ranked', count(distinct did) filter (where mode = 'ranked'),
        'friendly', count(distinct did) filter (where mode = 'friendly'),
        'online', count(distinct did) filter (where mode = 'online'))
      from _pl where ts >= t0),
    'before', (select jsonb_build_object(
        'players', count(distinct did),
        'new_players', count(distinct did) filter (where did in (select did from _plfirst where first_ts >= p0 and first_ts < t0)))
      from _pl where ts >= p0 and ts < t0),
    'visitors', (select count(distinct did) from public.events where ts >= t0),
    'visitors_before', (select count(distinct did) from public.events where ts >= p0 and ts < t0),
    'last_24h', (select count(distinct did) from _pl where ts >= now() - interval '1 day'),
    'last_7d', (select count(distinct did) from _pl where ts >= now() - interval '7 days'),
    'last_30d', (select count(distinct did) from _pl where ts >= now() - interval '30 days'),
    'all_time', (select count(*) from _plfirst),
    'daily', coalesce((
      select jsonb_agg(jsonb_build_object('day', d, 'players', n, 'new_players', nn) order by d desc)
      from (select date_trunc('day', p.ts)::date d, count(distinct p.did) n,
                   count(distinct p.did) filter (where date_trunc('day', f.first_ts) = date_trunc('day', p.ts)) nn
            from _pl p join _plfirst f using (did)
            where p.ts >= date_trunc('day', now()) - interval '13 days'
            group by 1) q), '[]'::jsonb)
  ) into out;
  return out;
end $$;

revoke all on function public.admin_players(int, text) from public;
grant execute on function public.admin_players(int, text) to anon, authenticated;
