-- Football XI: database setup for Supabase.
-- Paste this whole file into Supabase > SQL Editor > New query, then press Run.
-- It creates: player profiles (unique usernames, ranks), saved progress,
-- friends (request / accept) and live friend matches.

create extension if not exists citext;

-- ---------------------------------------------------------------- profiles
create table if not exists public.profiles (
  id uuid primary key references auth.users (id) on delete cascade,
  username citext not null unique check (username ~ '^[A-Za-z0-9_]{3,20}$'),
  rank_season text not null default '',
  rank_tier int not null default 0,
  rank_pct numeric(8,1) not null default 0,
  rank_best int not null default 0,
  ranked_played int not null default 0,
  last_ranked_at timestamptz,
  created_at timestamptz not null default now()
);
alter table public.profiles enable row level security;

drop policy if exists "profiles are public" on public.profiles;
create policy "profiles are public" on public.profiles for select using (true);
drop policy if exists "rename yourself" on public.profiles;
create policy "rename yourself" on public.profiles for update
  using (auth.uid() = id) with check (auth.uid() = id);

-- Players may only change their own username; ranks change through report_ranked().
revoke insert, update, delete on public.profiles from anon, authenticated;
grant select on public.profiles to anon, authenticated;
grant update (username) on public.profiles to authenticated;

-- A profile is made for every new account, from the username given at sign-up.
create or replace function public.handle_new_user() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  insert into public.profiles (id, username)
  values (new.id, new.raw_user_meta_data ->> 'username');
  return new;
end $$;
drop trigger if exists on_auth_user_created on auth.users;
create trigger on_auth_user_created after insert on auth.users
  for each row execute function public.handle_new_user();

create or replace function public.username_available(u text) returns boolean
language sql stable security definer set search_path = public as $$
  select u ~ '^[A-Za-z0-9_]{3,20}$'
     and not exists (select 1 from public.profiles where username = u::citext);
$$;

-- Sign-in is by username: this finds the hidden login address behind it.
create or replace function public.login_email(u text) returns text
language sql stable security definer set search_path = public, auth as $$
  select au.email from auth.users au join public.profiles p on p.id = au.id
  where p.username = u::citext;
$$;

-- ---------------------------------------------------------------- saved progress
create table if not exists public.saves (
  id uuid primary key references public.profiles (id) on delete cascade,
  data jsonb not null default '{}'::jsonb check (octet_length(data::text) < 900000),
  updated_at timestamptz not null default now()
);
alter table public.saves enable row level security;
drop policy if exists "own save" on public.saves;
create policy "own save" on public.saves for all
  using (auth.uid() = id) with check (auth.uid() = id);
grant select, insert, update on public.saves to authenticated;

-- ---------------------------------------------------------------- ranks
create or replace function public.current_season() returns text
language sql stable as $$
  select to_char(now(), 'YYYY') || '-' || case when extract(month from now()) <= 6 then '1' else '2' end;
$$;

-- Applies one ranked Match Day result. The rules are the same as in the game:
-- win = your rank's %, loss = 80% of it taken away, draw = 0,
-- +1% per goal scored, -1% per goal conceded, +3% for a clean sheet.
create or replace function public.report_ranked(gf int, ga int) returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  base numeric[] := array[12,11,10,9.5,9,8.5,8,7.5,7,6.5,6,5.5,5,4.5,4,3,2,2];
  top int := 17;
  p public.profiles;
  season text := public.current_season();
  b_tier int; b_pct numeric; d numeric; w numeric;
begin
  if auth.uid() is null then raise exception 'not signed in'; end if;
  if gf is null or ga is null or gf < 0 or ga < 0 or gf > 20 or ga > 20 then
    raise exception 'bad score';
  end if;
  select * into p from public.profiles where id = auth.uid() for update;
  if not found then raise exception 'no profile'; end if;
  if p.last_ranked_at is not null and p.last_ranked_at > now() - interval '3 seconds' then
    raise exception 'too fast';
  end if;
  if p.rank_season <> season then
    p.rank_tier := 0; p.rank_pct := 0; p.rank_best := 0;
  end if;
  b_tier := p.rank_tier; b_pct := p.rank_pct;
  w := base[p.rank_tier + 1];
  d := case when gf > ga then w when gf < ga then -round(0.8 * w, 1) else 0 end
       + gf - ga + case when ga = 0 then 3 else 0 end;
  d := round(d, 1);
  p.rank_pct := round(p.rank_pct + d, 1);
  while p.rank_pct >= 100 and p.rank_tier < top loop
    p.rank_pct := p.rank_pct - 100; p.rank_tier := p.rank_tier + 1;
  end loop;
  while p.rank_pct < 0 loop
    if p.rank_tier > 0 then p.rank_tier := p.rank_tier - 1; p.rank_pct := p.rank_pct + 100;
    else p.rank_pct := 0; end if;
  end loop;
  update public.profiles set
    rank_season = season, rank_tier = p.rank_tier, rank_pct = p.rank_pct,
    rank_best = greatest(p.rank_best, p.rank_tier),
    ranked_played = ranked_played + 1, last_ranked_at = now()
  where id = auth.uid();
  return jsonb_build_object('delta', d, 'tier', p.rank_tier, 'pct', p.rank_pct,
    'best', greatest(p.rank_best, p.rank_tier), 'season', season,
    'before_tier', b_tier, 'before_pct', b_pct);
end $$;

create or replace function public.leaderboard(lim int default 100)
returns table (pos bigint, username citext, rank_tier int, rank_pct numeric, ranked_played int)
language sql stable security definer set search_path = public as $$
  select rank() over (order by p.rank_tier desc, p.rank_pct desc),
         p.username, p.rank_tier, p.rank_pct, p.ranked_played
  from public.profiles p
  where p.rank_season = public.current_season() and p.ranked_played > 0
  order by p.rank_tier desc, p.rank_pct desc, p.username
  limit least(greatest(lim, 1), 500);
$$;

create or replace function public.my_position() returns jsonb
language sql stable security definer set search_path = public as $$
  with me as (
    select case when rank_season = public.current_season() then rank_tier else 0 end t,
           case when rank_season = public.current_season() then rank_pct else 0 end pc
    from public.profiles where id = auth.uid()
  )
  select jsonb_build_object(
    'pos', 1 + (select count(*) from public.profiles p, me
                 where p.id <> auth.uid() and p.rank_season = public.current_season()
                   and p.ranked_played > 0
                   and (p.rank_tier > me.t or (p.rank_tier = me.t and p.rank_pct > me.pc))),
    'of', (select count(*) from public.profiles p
           where p.rank_season = public.current_season() and p.ranked_played > 0));
$$;

create or replace function public.server_now() returns timestamptz
language sql stable as $$ select now(); $$;

-- ---------------------------------------------------------------- friends
create table if not exists public.friendships (
  id bigint generated always as identity primary key,
  requester uuid not null references public.profiles (id) on delete cascade,
  addressee uuid not null references public.profiles (id) on delete cascade,
  status text not null default 'pending' check (status in ('pending', 'accepted')),
  created_at timestamptz not null default now(),
  check (requester <> addressee)
);
create unique index if not exists friendships_pair
  on public.friendships (least(requester, addressee), greatest(requester, addressee));
alter table public.friendships enable row level security;
drop policy if exists "see your friendships" on public.friendships;
create policy "see your friendships" on public.friendships for select
  using (auth.uid() in (requester, addressee));
drop policy if exists "remove a friend" on public.friendships;
create policy "remove a friend" on public.friendships for delete
  using (auth.uid() in (requester, addressee));
revoke insert, update on public.friendships from anon, authenticated;
grant select, delete on public.friendships to authenticated;

create or replace function public.send_friend_request(u text) returns text
language plpgsql security definer set search_path = public as $$
declare
  them uuid; f public.friendships;
begin
  if auth.uid() is null then raise exception 'not signed in'; end if;
  select id into them from public.profiles where username = u::citext;
  if them is null then return 'no_such_user'; end if;
  if them = auth.uid() then return 'self'; end if;
  select * into f from public.friendships
   where least(requester, addressee) = least(auth.uid(), them)
     and greatest(requester, addressee) = greatest(auth.uid(), them);
  if found then
    if f.status = 'accepted' then return 'already_friends'; end if;
    if f.addressee = auth.uid() then
      update public.friendships set status = 'accepted' where id = f.id;
      return 'accepted';
    end if;
    return 'already_sent';
  end if;
  insert into public.friendships (requester, addressee) values (auth.uid(), them);
  return 'sent';
end $$;

create or replace function public.respond_friend_request(fid bigint, accept boolean) returns void
language plpgsql security definer set search_path = public as $$
begin
  if accept then
    update public.friendships set status = 'accepted'
     where id = fid and addressee = auth.uid() and status = 'pending';
  else
    delete from public.friendships
     where id = fid and addressee = auth.uid() and status = 'pending';
  end if;
end $$;

-- ---------------------------------------------------------------- live friend matches
-- One player taps Play; the friend accepts; both draft a new XI; the server then
-- picks one random seed and a kick-off time, so both phones play exactly the same
-- 60-second match at the same moment.
create table if not exists public.challenges (
  id bigint generated always as identity primary key,
  from_user uuid not null references public.profiles (id) on delete cascade,
  to_user uuid not null references public.profiles (id) on delete cascade,
  from_team jsonb,
  to_team jsonb,
  status text not null default 'pending'
    check (status in ('pending', 'drafting', 'ready', 'declined', 'cancelled')),
  seed int,
  kickoff_at timestamptz,
  created_at timestamptz not null default now()
);
create index if not exists challenges_to on public.challenges (to_user, status);
create index if not exists challenges_from on public.challenges (from_user, status);
alter table public.challenges enable row level security;
drop policy if exists "see your matches" on public.challenges;
create policy "see your matches" on public.challenges for select
  using (auth.uid() in (from_user, to_user));
revoke insert, update, delete on public.challenges from anon, authenticated;
grant select on public.challenges to authenticated;

create or replace function public.valid_team(t jsonb) returns boolean
language sql immutable as $$
  select t is not null and jsonb_typeof(t) = 'object'
     and jsonb_typeof(t -> 'players') = 'array'
     and jsonb_array_length(t -> 'players') = 11
     and octet_length(t::text) < 6000;
$$;

-- Friend matches: tap Play, your friend accepts, then you BOTH draft a brand-new
-- XI. The match kicks off for both as soon as the second XI is in.
create or replace function public.create_challenge(friend uuid) returns bigint
language plpgsql security definer set search_path = public as $$
declare cid bigint;
begin
  if auth.uid() is null then raise exception 'not signed in'; end if;
  if not exists (select 1 from public.friendships
                  where status = 'accepted'
                    and least(requester, addressee) = least(auth.uid(), friend)
                    and greatest(requester, addressee) = greatest(auth.uid(), friend)) then
    raise exception 'not friends';
  end if;
  update public.challenges set status = 'cancelled'
   where status in ('pending', 'drafting') and from_user = auth.uid() and to_user = friend;
  insert into public.challenges (from_user, to_user) values (auth.uid(), friend) returning id into cid;
  return cid;
end $$;

create or replace function public.accept_challenge(cid bigint) returns void
language plpgsql security definer set search_path = public as $$
begin
  update public.challenges set status = 'drafting'
   where id = cid and to_user = auth.uid() and status = 'pending'
     and created_at > now() - interval '15 minutes';
  if not found then raise exception 'challenge expired'; end if;
end $$;

create or replace function public.submit_team(cid bigint, team jsonb) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not public.valid_team(team) then raise exception 'bad team'; end if;
  update public.challenges
     set from_team = case when from_user = auth.uid() then team else from_team end,
         to_team   = case when to_user   = auth.uid() then team else to_team end
   where id = cid and status = 'drafting' and auth.uid() in (from_user, to_user)
     and created_at > now() - interval '45 minutes';
  if not found then raise exception 'match closed'; end if;
  update public.challenges
     set status = 'ready', seed = floor(random() * 1000000000)::int,
         kickoff_at = now() + interval '6 seconds'
   where id = cid and status = 'drafting' and from_team is not null and to_team is not null;
end $$;

create or replace function public.close_challenge(cid bigint) returns void
language plpgsql security definer set search_path = public as $$
begin
  update public.challenges
     set status = case when to_user = auth.uid() and status = 'pending' then 'declined' else 'cancelled' end
   where id = cid and status in ('pending', 'drafting') and auth.uid() in (from_user, to_user);
end $$;

revoke execute on function public.create_challenge(uuid), public.accept_challenge(bigint),
  public.submit_team(bigint, jsonb), public.close_challenge(bigint) from public, anon;
grant execute on function public.create_challenge(uuid), public.accept_challenge(bigint),
  public.submit_team(bigint, jsonb), public.close_challenge(bigint) to authenticated;

-- ---------------------------------------------------------------- permissions + live updates
revoke execute on function public.report_ranked(int, int), public.send_friend_request(text),
  public.respond_friend_request(bigint, boolean), public.my_position()
  from public, anon;
grant execute on function public.report_ranked(int, int), public.send_friend_request(text),
  public.respond_friend_request(bigint, boolean), public.my_position()
  to authenticated;
revoke execute on function public.handle_new_user() from public, anon, authenticated;
grant execute on function public.username_available(text), public.login_email(text),
  public.leaderboard(int), public.server_now(), public.current_season() to anon, authenticated;

do $$
begin
  if not exists (select 1 from pg_publication_tables
                  where pubname = 'supabase_realtime' and tablename = 'friendships') then
    alter publication supabase_realtime add table public.friendships;
  end if;
  if not exists (select 1 from pg_publication_tables
                  where pubname = 'supabase_realtime' and tablename = 'challenges') then
    alter publication supabase_realtime add table public.challenges;
  end if;
end $$;
