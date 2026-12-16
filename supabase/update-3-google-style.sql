-- Football XI: Google Analytics-style numbers for the owner dashboard.
-- Run once in Supabase > SQL Editor after update-2-analytics.sql. Safe to run again.
--
-- admin_ga(hours, admin_key) returns, for the last `hours` and the period before:
--   active_users, new_users, avg_engagement_sec (per active user), event_count, views, sessions,
--   engaged_sessions, bounce_rate, and a "top pages/screens" table with
--   views, active users, event count and bounce rate per screen.
-- A session counts as engaged, as in Google Analytics, when it lasted 10 seconds or more,
-- viewed 2 or more screens, or started a match. Bounce rate = sessions that were not engaged.

create or replace function public.admin_ga(hours int default 24, admin_key text default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  h int := least(greatest(coalesce(hours, 24), 1), 24*90);
  t0 timestamptz := now() - make_interval(hours => least(greatest(coalesce(hours, 24), 1), 24*90));
  p0 timestamptz := now() - 2 * make_interval(hours => least(greatest(coalesce(hours, 24), 1), 24*90));
  out jsonb;
begin
  if not public.is_admin(admin_key) then raise exception 'not allowed'; end if;

  create temp table _gs on commit drop as
    select e.sid, min(e.did) did, min(e.ts) s_ts,
           -- engaged time: span of the session's events, capped at 2 hours
           least(extract(epoch from max(e.ts) - min(e.ts)), 7200) secs,
           count(*) filter (where e.name = 'screen') views,
           count(*) filter (where e.name = 'match_start') matches,
           count(*) n
    from public.events e where e.ts >= p0
    group by e.sid;
  alter table _gs add column engaged boolean;
  update _gs set engaged = (secs >= 10 or views >= 2 or matches > 0);

  create temp table _gfirst on commit drop as
    select did, min(ts) first_ts from public.events group by did;

  select jsonb_build_object(
    'hours', h,
    'now', (select jsonb_build_object(
        'active_users', count(distinct did),
        'new_users', count(distinct did) filter (where did in (select did from _gfirst where first_ts >= t0)),
        'sessions', count(*),
        'engaged_sessions', count(*) filter (where engaged),
        'bounce_rate', coalesce(round(100.0 * count(*) filter (where not engaged) / nullif(count(*), 0), 1), 0),
        'avg_engagement_sec', coalesce(round(sum(secs) / nullif(count(distinct did), 0)), 0),
        'views', coalesce(sum(views), 0),
        'event_count', coalesce(sum(n), 0))
      from _gs where s_ts >= t0),
    'before', (select jsonb_build_object(
        'active_users', count(distinct did),
        'new_users', count(distinct did) filter (where did in (select did from _gfirst where first_ts >= p0 and first_ts < t0)),
        'sessions', count(*),
        'engaged_sessions', count(*) filter (where engaged),
        'bounce_rate', coalesce(round(100.0 * count(*) filter (where not engaged) / nullif(count(*), 0), 1), 0),
        'avg_engagement_sec', coalesce(round(sum(secs) / nullif(count(distinct did), 0)), 0),
        'views', coalesce(sum(views), 0),
        'event_count', coalesce(sum(n), 0))
      from _gs where s_ts >= p0 and s_ts < t0),
    'pages', coalesce((
      select jsonb_agg(jsonb_build_object('screen', s, 'views', v, 'active_users', u, 'event_count', ec, 'bounce_rate', br)
                       order by v desc, ec desc)
      from (
        select p.s,
               count(*) filter (where p.name = 'screen' and coalesce(p.props->>'to', p.screen) = p.s) v,
               count(distinct p.did) u,
               count(*) ec,
               (select round(100.0 * count(*) filter (where not g.engaged) / nullif(count(*), 0), 1)
                  from _gs g where g.s_ts >= t0 and g.sid in
                    (select distinct x.sid from public.events x where x.ts >= t0 and x.screen = p.s)) br
        from (select e.*, e.screen s from public.events e where e.ts >= t0 and e.screen is not null) p
        group by p.s
        order by 2 desc, 4 desc
        limit 25) q), '[]'::jsonb))
  into out;
  return out;
end $$;

revoke all on function public.admin_ga(int, text) from public;
grant execute on function public.admin_ga(int, text) to anon, authenticated;
