-- Football XI update 1: a fresh XI for every friend match.
-- Paste this whole file into Supabase > SQL Editor > New query and press Run.
alter table public.challenges alter column from_team drop not null;
alter table public.challenges drop constraint if exists challenges_status_check;
alter table public.challenges add constraint challenges_status_check
  check (status in ('pending', 'drafting', 'ready', 'declined', 'cancelled'));
drop function if exists public.create_challenge(uuid, jsonb);
drop function if exists public.accept_challenge(bigint, jsonb);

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
