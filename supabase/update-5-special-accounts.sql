-- Football XI: special accounts (the owner's own accounts).
-- A special account has every Store item (Career Pass, No ads, Skip season) and
-- never runs out of XI Coins or CM Coins. Its rank is NOT changed.
-- Nobody else can see who is on the list: an account can only see itself.
--
-- 1. Change PUT_USERNAME_HERE below to the account's username (never a password).
-- 2. Paste this whole file into Supabase > SQL Editor > New query, press Run.
-- 3. The result should show that username. If it is empty, check the spelling.
-- Don't save a real username in this file: the repository is public.

create table if not exists public.special_accounts (
  id uuid primary key references public.profiles (id) on delete cascade,
  created_at timestamptz not null default now()
);
alter table public.special_accounts enable row level security;

drop policy if exists "see only yourself" on public.special_accounts;
create policy "see only yourself" on public.special_accounts for select
  to authenticated using (auth.uid() = id);

-- Players can't add themselves: only this SQL Editor can change the list.
revoke all on public.special_accounts from anon, authenticated;
grant select on public.special_accounts to authenticated;

insert into public.special_accounts (id)
select id from public.profiles where username = 'PUT_USERNAME_HERE'
on conflict (id) do nothing;

select p.username as special_account
from public.special_accounts s join public.profiles p on p.id = s.id;
