# Churchillion notes

## Site
- Single-page site: `index.html` (all CSS + JS inline), `answers.js` (extra answers merged into prompts), `prompts2.js` (extra endless / Dawg Party prompts).
- The inline script is wrapped in `{ ... }`. Add new code before the final `acctUI();refreshProfile();` line.
- Daily prompts older than 5 days (Eastern time) automatically join the endless and Dawg Party pools (`AGE_DAYS` in index.html).

## Writing prompts
- Prompts with lots of possible answers (animals, countries, foods…): **500–750 answers max**. Don't go bigger, it takes too long.
- `prompts2.js` answer strings are ordered most common to rarest, comma-separated, with `|` for aliases. Tiers are cut automatically and the last 2 are "One in a Churchillion".
- Keep it school-appropriate: no profanity or innuendo in answers.

## Supabase
- Migrations live in `supabase/` and are run by hand in the SQL editor, in order.
- Tables use RLS with no policies; everything goes through `security definer` RPCs.
- Every migration ends by revoking execute on all functions, then granting the full public RPC list to `anon, authenticated`. Copy the previous list forward when you add functions.
- **Never commit the admin password** (or its hash) to the repo. Set it privately in the SQL editor.
- Never commit or share the Supabase secret key. The publishable key in index.html is public by design.
