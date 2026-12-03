# Churchillion

The daily dig for Winston Churchill High School. You get 7 prompts with 25 seconds each, and rarer answers dig deeper.

Play: https://charcharlie0990.github.io/churchillion/

## Modes
- **Daily Dig**: the same 7 prompts for everyone. Each browser can play it once, and it resets at midnight Eastern.
- **Endless Dig**: 7 random prompts, as many times as you like.

## Adding a daily dig
Open `index.html`, find `const DAILY={` near the top of the script, and add an entry keyed by date (`"YYYY-MM-DD"`, Eastern time).
Each prompt has 5 comma-separated answer tiers, most common first: Topsoil 10, Clay 30, Bedrock 60, Fossil 85, One in a Churchillion 100.
Use `|` to list other spellings of the same answer.

## Backend (accounts, coins, shop, leaderboard)

Runs on Supabase. In the SQL Editor, run `supabase/setup.sql`, then `supabase/2-shop-locker.sql`, then `supabase/3-account-settings.sql`.
The admin password is set separately with a one-line SQL snippet and is never stored in this repo.
Shop items live in two places that must match: `ITEMS` in `index.html` and the `insert into public.items` list in `supabase/2-shop-locker.sql`.
