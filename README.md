# Football XI

Draft an all-time XI, open packs, build your squad, climb the ranked Match Day
ladder and play your friends live.

## Online setup (one time)

1. Create a free Supabase project.
2. In Supabase open **SQL Editor → New query**, paste all of `supabase/schema.sql`, press **Run**.
3. In **Authentication → Sign In / Providers → Email**, turn **Confirm email** off.
4. Put the project URL and the **anon public** key into `config.js`.
   Never put the `service_role` key or the database password in this repo.

Without keys in `config.js` the game runs offline and saves on the device only.

The Supabase browser library in `vendor/supabase.js` is supabase-js 2.120.0 (MIT licence).
