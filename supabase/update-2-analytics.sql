-- Football XI: update 2, first-party analytics and the owner dashboard.
-- Paste this whole file into Supabase > SQL Editor > New query, then press Run.
-- Safe to run more than once.
--
-- What it adds:
--   events    anonymous usage events sent by the game (visits, screens, clicks,
--             matches, speed and errors). The game can add rows; nobody can read
--             them except through admin_dashboard().
--   admin_keys  your private dashboard key(s). Nobody can read this table.
--   insights  the hourly write-ups shown on the dashboard.
--
-- AFTER RUNNING IT, set your own dashboard key (make it long and random, and keep
-- it private: it is the password to your dashboard). Run this once, with your key
-- in place of the example:
--   insert into public.admin_keys (key) values ('put-a-long-random-key-here');

-- ---------------------------------------------------------------- events
create table if not exists public.events (
  id bigint generated always as identity primary key,
  ts timestamptz not null default now(),
  did text not null check (char_length(did) between 6 and 40),
  sid text not null check (char_length(sid) between 6 and 40),
  name text not null check (char_length(name) between 1 and 40),
  screen text check (char_length(screen) <= 40),
  props jsonb not null default '{}'::jsonb check (octet_length(props::text) < 2000)
);
create index if not exists events_ts on public.events (ts);
create index if not exists events_name_ts on public.events (name, ts);
create index if not exists events_did on public.events (did, ts);
alter table public.events enable row level security;

drop policy if exists "anyone can add events" on public.events;
create policy "anyone can add events" on public.events for insert
  to anon, authenticated with check (ts > now() - interval '5 minutes' and ts < now() + interval '5 minutes');
revoke all on public.events from anon, authenticated;
grant insert (did, sid, name, screen, props) on public.events to anon, authenticated;

-- ---------------------------------------------------------------- admin keys
create table if not exists public.admin_keys (
  key text primary key check (char_length(key) >= 16),
  created_at timestamptz not null default now()
);
alter table public.admin_keys enable row level security;
revoke all on public.admin_keys from anon, authenticated;

-- The dashboard sends its key as admin_key, or in the "x-admin-key" request header.
drop function if exists public.is_admin();
drop function if exists public.admin_post_insight(text, int);
drop function if exists public.admin_dashboard(int);
create or replace function public.is_admin(admin_key text default null) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (
    select 1 from public.admin_keys k
    where k.key = coalesce(nullif(admin_key, ''), current_setting('request.headers', true)::json ->> 'x-admin-key', '')
  );
$$;
revoke all on function public.is_admin(text) from public;
grant execute on function public.is_admin(text) to anon, authenticated;

-- ---------------------------------------------------------------- insights
create table if not exists public.insights (
  id bigint generated always as identity primary key,
  created_at timestamptz not null default now(),
  period_hours int not null default 1,
  body text not null check (char_length(body) between 1 and 20000)
);
alter table public.insights enable row level security;
revoke all on public.insights from anon, authenticated;

create or replace function public.admin_post_insight(body text, period_hours int default 1, admin_key text default null)
returns bigint language plpgsql security definer set search_path = public as $$
declare new_id bigint;
begin
  if not public.is_admin(admin_key) then raise exception 'not allowed'; end if;
  insert into public.insights (body, period_hours) values (body, greatest(period_hours, 1))
  returning id into new_id;
  return new_id;
end $$;
revoke all on function public.admin_post_insight(text, int, text) from public;
grant execute on function public.admin_post_insight(text, int, text) to anon, authenticated;

-- ---------------------------------------------------------------- dashboard data
-- Everything the dashboard shows, for the last `hours` hours (and the same length
-- of time before that, for comparisons). Only works with a valid admin key.
create or replace function public.admin_dashboard(hours int default 24, admin_key text default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  h int := least(greatest(coalesce(hours, 24), 1), 24*90);
  t1 timestamptz := now();
  t0 timestamptz := now() - make_interval(hours => least(greatest(coalesce(hours, 24), 1), 24*90));
  p0 timestamptz := now() - 2 * make_interval(hours => least(greatest(coalesce(hours, 24), 1), 24*90));
  bucket text := case when least(greatest(coalesce(hours, 24), 1), 24*90) <= 3 then 'minute10'
                      when least(greatest(coalesce(hours, 24), 1), 24*90) <= 72 then 'hour' else 'day' end;
  out jsonb := '{}'::jsonb;
begin
  if not public.is_admin(admin_key) then raise exception 'not allowed'; end if;

  -- keep the table small: drop events older than 120 days
  delete from public.events where ts < now() - interval '120 days';

  -- first time each device was ever seen
  create temp table _first on commit drop as
    select did, min(ts) first_ts from public.events group by did;

  -- sessions in the window and the one before it
  create temp table _sess on commit drop as
    select e.sid, min(e.did) did, min(e.ts) s_ts, max(e.ts) e_ts, count(*) n,
           count(*) filter (where e.name = 'act') acts,
           count(*) filter (where e.name = 'screen') screens,
           (array_agg(e.props order by e.ts) filter (where e.name = 'session_start'))[1] start_props,
           (array_agg(coalesce(e.screen, '') order by e.ts desc))[1] last_screen
    from public.events e where e.ts >= p0
    group by e.sid;

  out := out || jsonb_build_object(
    'generated_at', t1, 'hours', h, 'bucket', bucket,
    'total_devices_ever', (select count(*) from _first),
    'events_in_window', (select count(*) from public.events where ts >= t0));

  -- headline numbers, this window and the previous one
  out := out || jsonb_build_object('kpis', (
    select jsonb_object_agg(w.k, w.v) from (
      select k, jsonb_build_object(
        'visitors', (select count(distinct did) from public.events where ts >= a and ts < b),
        'new_visitors', (select count(*) from _first where first_ts >= a and first_ts < b),
        'sessions', (select count(*) from _sess where s_ts >= a and s_ts < b),
        'avg_session_sec', (select coalesce(round(avg(extract(epoch from e_ts - s_ts))), 0) from _sess where s_ts >= a and s_ts < b),
        'median_session_sec', (select coalesce(round(percentile_cont(.5) within group (order by extract(epoch from e_ts - s_ts))::numeric), 0) from _sess where s_ts >= a and s_ts < b),
        'bounce_rate', (select coalesce(round(100.0 * count(*) filter (where acts = 0) / nullif(count(*), 0), 1), 0) from _sess where s_ts >= a and s_ts < b),
        'actions_per_session', (select coalesce(round(avg(acts), 1), 0) from _sess where s_ts >= a and s_ts < b),
        'matches_started', (select count(*) from public.events where name = 'match_start' and ts >= a and ts < b),
        'matches_finished', (select count(*) from public.events where name = 'match_finish' and ts >= a and ts < b),
        'signups', (select count(*) from public.profiles where created_at >= a and created_at < b),
        'signups_tracked', (select count(*) from public.events where name = 'signup' and ts >= a and ts < b),
        'errors', (select count(*) from public.events where name = 'err' and ts >= a and ts < b),
        'devices_with_errors', (select count(distinct did) from public.events where name = 'err' and ts >= a and ts < b),
        'shares', (select count(*) from public.events where name = 'share' and ts >= a and ts < b),
        'p75_load_ms', (select round(percentile_cont(.75) within group (order by (props->>'load')::numeric)::numeric)
                         from public.events where name = 'perf' and ts >= a and ts < b and props ? 'load'),
        'p75_lcp_ms', (select round(percentile_cont(.75) within group (order by (props->>'lcp')::numeric)::numeric)
                         from public.events where name = 'perf' and ts >= a and ts < b and props ? 'lcp')
      ) v
      from (values ('now', t0, t1), ('before', p0, t0)) x(k, a, b)
    ) w));

  -- over time
  out := out || jsonb_build_object('series', coalesce((
    select jsonb_agg(jsonb_build_object('t', s.t, 'visitors', s.v, 'sessions', s.s, 'matches', s.m, 'errors', s.er) order by s.t)
    from (
      select case bucket when 'minute10' then date_trunc('hour', ts) + floor(extract(minute from ts) / 10) * interval '10 minutes'
                          when 'hour' then date_trunc('hour', ts) else date_trunc('day', ts) end t,
             count(distinct did) v,
             count(distinct sid) s,
             count(*) filter (where name = 'match_start') m,
             count(*) filter (where name = 'err') er
      from public.events where ts >= t0 group by 1
    ) s), '[]'::jsonb));

  -- where visitors come from
  out := out || jsonb_build_object('sources', coalesce((
    select jsonb_agg(r order by (r->>'visitors')::int desc) from (
      select jsonb_build_object(
        'source', src,
        'visitors', count(distinct did),
        'new_visitors', count(distinct did) filter (where is_new),
        'sessions', count(*),
        'played_pct', round(100.0 * count(*) filter (where played) / nullif(count(*), 0), 1),
        'avg_session_sec', round(avg(dur)),
        'returned_pct', round(100.0 * count(distinct did) filter (where returned) / nullif(count(distinct did), 0), 1)) r
      from (
        select s.did, coalesce(nullif(s.start_props->>'src', ''), 'direct') src,
               coalesce((s.start_props->>'new')::boolean, false) is_new,
               extract(epoch from s.e_ts - s.s_ts) dur,
               exists (select 1 from public.events e where e.sid = s.sid and e.name = 'match_start') played,
               (select count(distinct date_trunc('day', e.ts)) from public.events e where e.did = s.did) > 1 returned
        from _sess s where s.s_ts >= t0
      ) z group by src
    ) q), '[]'::jsonb));

  out := out || jsonb_build_object('devices', coalesce((
    select jsonb_agg(jsonb_build_object('device', d, 'sessions', n, 'avg_session_sec', sec, 'played_pct', pp) order by n desc)
    from (select coalesce(s.start_props->>'dev', 'unknown') d, count(*) n,
                 round(avg(extract(epoch from s.e_ts - s.s_ts))) sec,
                 round(100.0 * count(*) filter (where exists (select 1 from public.events e where e.sid = s.sid and e.name = 'match_start')) / nullif(count(*), 0), 1) pp
          from _sess s where s.s_ts >= t0 group by 1) q), '[]'::jsonb));

  out := out || jsonb_build_object('regions', coalesce((
    select jsonb_agg(jsonb_build_object('region', r, 'visitors', n) order by n desc)
    from (select coalesce(split_part(s.start_props->>'tz', '/', 1), 'unknown') r, count(distinct s.did) n
          from _sess s where s.s_ts >= t0 group by 1 order by 2 desc limit 12) q), '[]'::jsonb));

  out := out || jsonb_build_object('landing', coalesce((
    select jsonb_agg(jsonb_build_object('page', p, 'sessions', n) order by n desc)
    from (select coalesce(s.start_props->>'landing', '/') p, count(*) n
          from _sess s where s.s_ts >= t0 group by 1 order by 2 desc limit 10) q), '[]'::jsonb));

  -- first-visit funnel: new devices in the window and how far they got (so far). Each step
  -- counts only devices that also did every step before it.
  out := out || jsonb_build_object('funnel', (
    with nd as (select did from _first where first_ts >= t0),
    st as (
      select e.did,
        bool_or(e.name = 'act') acted,
        bool_or(e.name = 'match_start') started,
        bool_or(e.name = 'match_finish') finished,
        count(*) filter (where e.name = 'match_finish') finishes,
        bool_or(e.name = 'signup' or e.name = 'login') account,
        bool_or(e.name = 'act' and e.props->>'a' like 'friend%' or e.name = 'share') social,
        count(distinct date_trunc('day', e.ts)) days
      from public.events e join nd using (did) group by e.did)
    select jsonb_build_array(
      jsonb_build_object('step', 'Visited', 'n', (select count(*) from nd)),
      jsonb_build_object('step', 'Clicked anything', 'n', count(*) filter (where acted)),
      jsonb_build_object('step', 'Kicked off a match', 'n', count(*) filter (where acted and started)),
      jsonb_build_object('step', 'Finished a match', 'n', count(*) filter (where acted and started and finished)),
      jsonb_build_object('step', 'Finished 3+ matches', 'n', count(*) filter (where acted and started and finishes >= 3)),
      jsonb_build_object('step', 'Came back another day', 'n', count(*) filter (where acted and started and finishes >= 3 and days > 1)),
      jsonb_build_object('step', 'Made an account', 'n', count(*) filter (where acted and started and finishes >= 3 and days > 1 and account)),
      jsonb_build_object('step', 'Shared or added a friend', 'n', count(*) filter (where acted and started and finishes >= 3 and days > 1 and account and social)))
    from st));

  -- retention cohorts: devices by first day (last 14 days), back on day 1 / 3 / 7
  out := out || jsonb_build_object('cohorts', coalesce((
    select jsonb_agg(jsonb_build_object('day', d, 'size', n, 'd1', d1, 'd3', d3, 'd7', d7) order by d)
    from (
      select d, count(*) n,
        case when d + 2 <= current_date then round(100.0 * count(*) filter (where b1) / count(*), 1) end d1,
        case when d + 4 <= current_date then round(100.0 * count(*) filter (where b3) / count(*), 1) end d3,
        case when d + 8 <= current_date then round(100.0 * count(*) filter (where b7) / count(*), 1) end d7
      from (
        select date_trunc('day', f.first_ts)::date d,
          exists (select 1 from public.events e where e.did = f.did and e.ts >= date_trunc('day', f.first_ts) + interval '1 day' and e.ts < date_trunc('day', f.first_ts) + interval '2 day') b1,
          exists (select 1 from public.events e where e.did = f.did and e.ts >= date_trunc('day', f.first_ts) + interval '3 day' and e.ts < date_trunc('day', f.first_ts) + interval '4 day') b3,
          exists (select 1 from public.events e where e.did = f.did and e.ts >= date_trunc('day', f.first_ts) + interval '7 day' and e.ts < date_trunc('day', f.first_ts) + interval '8 day') b7
        from _first f where f.first_ts >= date_trunc('day', now()) - interval '13 days'
      ) c group by d) q), '[]'::jsonb));

  out := out || jsonb_build_object('stickiness', jsonb_build_object(
    'dau', (select count(distinct did) from public.events where ts >= now() - interval '1 day'),
    'wau', (select count(distinct did) from public.events where ts >= now() - interval '7 days'),
    'mau', (select count(distinct did) from public.events where ts >= now() - interval '30 days'),
    'returning_visitors', (select count(distinct e.did) from public.events e join _first f using (did) where e.ts >= t0 and f.first_ts < t0),
    'sessions_per_visitor', (select round(count(*)::numeric / nullif(count(distinct did), 0), 2) from _sess where s_ts >= t0)));

  -- features: screens, actions, game modes
  out := out || jsonb_build_object('screens', coalesce((
    select jsonb_agg(jsonb_build_object('screen', s, 'views', n, 'visitors', u, 'avg_sec', sec, 'exits', ex) order by n desc)
    from (select g.s, g.n, g.u, g.sec,
                 (select count(*) from _sess x where x.s_ts >= t0 and x.last_screen = g.s) ex
          from (select coalesce(e.props->>'to', e.screen) s, count(*) n, count(distinct e.did) u,
                       round(avg((e.props->>'dur')::numeric) filter (where e.props ? 'dur') / 1000) sec
                from public.events e where e.name = 'screen' and e.ts >= t0 group by 1 order by 2 desc limit 25) g) q), '[]'::jsonb));

  out := out || jsonb_build_object('actions', coalesce((
    select jsonb_agg(jsonb_build_object('action', a, 'clicks', n, 'visitors', u) order by n desc)
    from (select e.props->>'a' a, count(*) n, count(distinct e.did) u
          from public.events e where e.name = 'act' and e.ts >= t0 group by 1 order by 2 desc limit 40) q), '[]'::jsonb));

  out := out || jsonb_build_object('modes', coalesce((
    select jsonb_agg(jsonb_build_object('mode', m, 'started', st, 'finished', fi, 'skipped', sk, 'players', u,
                     'win_pct', wp) order by st desc)
    from (select coalesce(e.props->>'mode', 'other') m,
                 count(*) filter (where e.name = 'match_start') st,
                 count(*) filter (where e.name = 'match_finish') fi,
                 count(*) filter (where e.name = 'match_finish' and (e.props->>'skipped')::boolean) sk,
                 count(distinct e.did) u,
                 round(100.0 * count(*) filter (where e.name = 'match_finish' and e.props->>'res' = 'W') / nullif(count(*) filter (where e.name = 'match_finish'), 0), 1) wp
          from public.events e where e.name in ('match_start', 'match_finish') and e.ts >= t0 group by 1) q), '[]'::jsonb));

  -- virality
  out := out || jsonb_build_object('virality', jsonb_build_object(
    'shares', (select count(*) from public.events where name = 'share' and ts >= t0),
    'sharers', (select count(distinct did) from public.events where name = 'share' and ts >= t0),
    'share_kinds', coalesce((select jsonb_object_agg(k, n) from (select coalesce(props->>'kind', 'other') k, count(*) n from public.events where name = 'share' and ts >= t0 group by 1) q), '{}'::jsonb),
    'friend_requests', (select count(*) from public.events where name = 'act' and props->>'a' in ('friend-add', 'friend-request', 'add-friend') and ts >= t0),
    'challenges', (select count(*) from public.events where name = 'act' and props->>'a' like '%challenge%' and ts >= t0),
    'invited_visitors', (select count(distinct did) from _sess where s_ts >= t0 and start_props->>'src' = 'shared-link'),
    'new_from_invites', (select count(distinct did) from _sess where s_ts >= t0 and start_props->>'src' = 'shared-link' and coalesce((start_props->>'new')::boolean, false)),
    'active_visitors', (select count(distinct did) from public.events where ts >= t0)));

  -- speed and errors
  out := out || jsonb_build_object('perf', (
    select jsonb_build_object(
      'samples', count(*),
      'ttfb', jsonb_build_object('p50', round(percentile_cont(.5) within group (order by (props->>'ttfb')::numeric)::numeric), 'p90', round(percentile_cont(.9) within group (order by (props->>'ttfb')::numeric)::numeric)),
      'fcp', jsonb_build_object('p50', round(percentile_cont(.5) within group (order by (props->>'fcp')::numeric)::numeric), 'p90', round(percentile_cont(.9) within group (order by (props->>'fcp')::numeric)::numeric)),
      'lcp', jsonb_build_object('p50', round(percentile_cont(.5) within group (order by (props->>'lcp')::numeric)::numeric), 'p90', round(percentile_cont(.9) within group (order by (props->>'lcp')::numeric)::numeric)),
      'load', jsonb_build_object('p50', round(percentile_cont(.5) within group (order by (props->>'load')::numeric)::numeric), 'p90', round(percentile_cont(.9) within group (order by (props->>'load')::numeric)::numeric)),
      'cls', jsonb_build_object('p50', round(percentile_cont(.5) within group (order by (props->>'cls')::numeric)::numeric, 3), 'p90', round(percentile_cont(.9) within group (order by (props->>'cls')::numeric)::numeric, 3)),
      'inp', jsonb_build_object('p50', round(percentile_cont(.5) within group (order by (props->>'inp')::numeric)::numeric), 'p90', round(percentile_cont(.9) within group (order by (props->>'inp')::numeric)::numeric)),
      'ga_blocked_pct', round(100.0 * count(*) filter (where props->>'ga_ok' = 'false') / nullif(count(*) filter (where props ? 'ga_ok'), 0), 1),
      'slow_network_pct', round(100.0 * count(*) filter (where props->>'conn' in ('slow-2g', '2g', '3g')) / nullif(count(*), 0), 1),
      'long_tasks_per_session', round(avg((props->>'long_n')::numeric), 1),
      'long_task_ms_per_session', round(avg((props->>'long_ms')::numeric)))
    from public.events where name = 'perf' and ts >= t0));

  out := out || jsonb_build_object('perf_by_device', coalesce((
    select jsonb_agg(jsonb_build_object('device', d, 'samples', n, 'lcp_p75', l, 'load_p75', ld) order by n desc)
    from (select coalesce(props->>'dev', 'unknown') d, count(*) n,
                 round(percentile_cont(.75) within group (order by (props->>'lcp')::numeric)::numeric) l,
                 round(percentile_cont(.75) within group (order by (props->>'load')::numeric)::numeric) ld
          from public.events where name = 'perf' and ts >= t0 group by 1) q), '[]'::jsonb));

  out := out || jsonb_build_object('slow_screens', coalesce((
    select jsonb_agg(jsonb_build_object('screen', s, 'renders', n, 'p50_ms', p50, 'p90_ms', p90, 'max_ms', mx) order by p90 desc)
    from (select coalesce(screen, 'unknown') s, count(*) n,
                 round(percentile_cont(.5) within group (order by (props->>'ms')::numeric)::numeric) p50,
                 round(percentile_cont(.9) within group (order by (props->>'ms')::numeric)::numeric) p90,
                 max((props->>'ms')::numeric) mx
          from public.events where name = 'render' and ts >= t0 group by 1 order by 4 desc limit 15) q), '[]'::jsonb));

  out := out || jsonb_build_object('rpc', coalesce((
    select jsonb_agg(jsonb_build_object('fn', f, 'calls', n, 'fail_pct', fp, 'p50_ms', p50, 'p90_ms', p90) order by n desc)
    from (select props->>'fn' f, count(*) n,
                 round(100.0 * count(*) filter (where not coalesce((props->>'ok')::boolean, true)) / count(*), 1) fp,
                 round(percentile_cont(.5) within group (order by (props->>'ms')::numeric)::numeric) p50,
                 round(percentile_cont(.9) within group (order by (props->>'ms')::numeric)::numeric) p90
          from public.events where name = 'rpc' and ts >= t0 group by 1) q), '[]'::jsonb));

  out := out || jsonb_build_object('errors', coalesce((
    select jsonb_agg(jsonb_build_object('message', m, 'count', n, 'devices', u, 'screen', s, 'where', w, 'last', l) order by n desc)
    from (select left(props->>'msg', 160) m, count(*) n, count(distinct did) u, mode() within group (order by screen) s,
                 mode() within group (order by props->>'at') w, max(ts) l
          from public.events where name = 'err' and ts >= t0 group by 1 order by 2 desc limit 15) q), '[]'::jsonb));

  out := out || jsonb_build_object('frustration', coalesce((
    select jsonb_agg(jsonb_build_object('target', a, 'screen', s, 'rage_clicks', n, 'devices', u) order by n desc)
    from (select coalesce(props->>'a', props->>'el', '?') a, coalesce(screen, '?') s, count(*) n, count(distinct did) u
          from public.events where name = 'rage' and ts >= t0 group by 1, 2 order by 3 desc limit 12) q), '[]'::jsonb));

  out := out || jsonb_build_object('insights', coalesce((
    select jsonb_agg(jsonb_build_object('at', created_at, 'hours', period_hours, 'body', body) order by created_at desc)
    from (select * from public.insights order by created_at desc limit 12) q), '[]'::jsonb));

  return out;
end $$;
revoke all on function public.admin_dashboard(int, text) from public;
grant execute on function public.admin_dashboard(int, text) to anon, authenticated;
