-- Football XI: let players delete their own account (Apple requires this for the iPhone app).
-- Paste this whole file into Supabase > SQL Editor > New query, then press Run.
-- Deleting the login also deletes the player's profile, saved progress, friends
-- and challenges, because those tables are set to "on delete cascade".

create or replace function public.delete_my_account()
returns void
language plpgsql security definer set search_path = public, auth as $$
begin
  if auth.uid() is null then
    raise exception 'not signed in';
  end if;
  delete from auth.users where id = auth.uid();
end;
$$;

revoke all on function public.delete_my_account() from public, anon;
grant execute on function public.delete_my_account() to authenticated;
