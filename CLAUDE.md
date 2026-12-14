# Churchillion notes

## Site
- Single-page site: `index.html` (all CSS + JS inline), `answers.js` (extra answers merged into prompts), `prompts2.js` (extra endless / Dawg Party prompts).
- The inline script is wrapped in `{ ... }`. Add new code before the final `acctUI();refreshProfile();` line.
- Daily prompts older than 5 days (Eastern time) automatically join the endless and Dawg Party pools (`AGE_DAYS` in index.html).
- New daily digs go in the database (`daily_prompts` table, see `supabase/7-daily-counts.sql`), not in index.html, so they stay hidden until their day. Give the owner a private `insert into public.daily_prompts (day, prompts) values (...)` snippet to run; never commit upcoming prompts. Older digs (Dec 2-4, 2026) are still embedded in `DAILY` in index.html.
- Archive (`mode:'archive'`): anyone can replay past dailies; runs go to `archive_runs` via `log_archive`, never to scores, the leaderboard or answer counts. Best per day is kept locally and from `archive_best`.
- A daily in progress is saved after every answer (`saveDaily`, with the current prompt's start time `ps`); reloading resumes it on the same prompt with the clock still running, so refreshing never buys time.
- Presence: each tab calls `ping2` with a place + detail (`whereNow()`); the admin Players page has an "Online now" tab (`admin_online`).
- Time machine runs (admin) play in "practice" mode and never post scores or answer counts.
- No daily digs on weekends: the Daily dig button gets construction tape and shows the next weekday. Dig numbers (`DAYNUM`) count weekdays only.
- Shop prices were cut 40% in `supabase/17-cheaper-shop.sql`; rarity thresholds in `rarity()` were scaled to match, so prices and the database must stay in sync.
- Item groups: -2 default, -3 free with an account, -4 secret (never sold, admin-only via the player list or admin panel), -1 always in stock, 0..3 weekly rotation, -5 daily rotation (3 a day, picked by `_shop_daily()`: a fixed shuffled order, the next 3 each day, so nothing repeats until every daily item has shown; rows in `shop_daily_pin (day, id)` force an item into that day's shop, `supabase/20-daily-rotation.sql`). `shop_today()` also picks a daily deal: one rotated-out item at 25% off.
- Name tags: common tags are plain colors (`c`), 100 coins, always in stock (grp -1, `tag_c_*`, `supabase/19-basic-tags.sql`). Every tag in the daily/weekly rotation is uncommon or higher (gradient `gr` or animated `fx`). Each day's 6 bots wear 6 different tags (4 common, 2 uncommon), score 120-260 spread across bands, and get a small 🤖 (`.botm`) after their name.
- **Every new or changed name tag must pass `node tools/tag-check.js tag_id1,tag_id2` before it ships.** It puts the tags on a mocked leaderboard (list rows and podium) and saves side-by-side images (leaderboard | tag on its own). Look at every image: the left must match the right, nothing may spill past the border unless it does standalone too, and nothing may cover the score. Leaderboard/podium CSS must target direct children (`.lb li>span`, `.pod>b`, ...) so it never reaches inside a name tag.
- Item kinds: skin, hat, tool, tag (name tags, drawn by `nameTag()` on the leaderboard/podium/locker), emote.
- Secret admin-only name tags (grp -4): Hollow Purple, Super Saiyan, The Upside Down (`supabase/15-admin-tags.sql`). Admins give them to themselves from the admin panel item list.
- Victory poses (kind `emote`, grp -4) are never sold. An admin gives one with the per-player Give/Take in the admin Players list (or `admin_give`). The locker's "Victory poses" tab only shows up for people who own one, and an equipped pose plays on the podium for everyone. The admin "All victory poses" toy previews every pose locally.
- More admin-only tags (`supabase/16-more-admin-tags.sql`): Infinite Void, Bankai, Sharingan, Kamehameha, Gear 5, Avatar State, The Matrix, Lightsaber, Nether Portal. Spider-Verse was moved into the shop (weekly group 1, 1,250 coins) by migration 17.
- Third set of admin-only tags (`supabase/18-admin-tags-3.sql`): Supernova, Prism, Aurora, Event Horizon, Holo Foil, Light Cycle.
- Mythical rarity (`r:5`, above Legendary): admin-only name tags Dragon (`tag_dragon`: a dragon flies around outside the border breathing fire, with an ember trail) and Snow Globe (`tag_globe`: glass globe on a wooden base that shakes every 7s and the snow swirls back down), `supabase/23-mythical-tags.sql`. Mythical tags may animate beyond the border; give their leaderboard rows/podium room (`.lb li:has(.fx-dragon)`, `.pod .fx-dragon`).
- RGB (`tag_rgb`, renamed from RGB Gamer) is in the daily rotation at 1,500 but forced Legendary with `r:4` (items can override `rarity()` with `r`). Deep Sea (`tag_sea`, rare, 600) joined the daily rotation. Both pinned for Dec 11 (`supabase/22-rgb-deep-sea.sql`).
- Trophy items (`supabase/21-trophy-items.sql`), admin-only (grp -4) until released: name tags Gold/Silver/Bronze Trophy (`tag_tgold`, `tag_tsilver`, `tag_tbronze`, fx `tgold` etc.) and skins Gold/Silver/Bronze Champion (`champ_gold`, `champ_silver`, `champ_bronze`, metallic tracksuit + medal via `metal`/`medal` in SKINS).
- Leaderboard trophies: gold/silver/bronze cups after real players' names for every past top-3 daily finish (ranked like the board, bots included in the ranking but never shown with trophies; the first dig, Dec 2, doesn't count). Built client-side by `loadTrophies()` from `get_leaderboard` per past day; hover/tap shows the dig # and date.
- During a dig, pressing Enter after the answer is revealed clicks "Dig deeper" (ignored for 350ms after the reveal so the answer's own Enter can't skip it).
- Dawg Party: players can pre-type while waiting. The input is shown to every living player. Enter does nothing until it's their turn; the text stays in the box so they can send it right away.

## Writing prompts
- Prompts with lots of possible answers (animals, countries, foods…): **500–750 answers max**. Don't go bigger, it takes too long.
- `prompts2.js` answer strings are ordered most common to rarest, comma-separated, with `|` for aliases. Tiers are cut automatically and the last 2 are "One in a Churchillion".
- Keep it school-appropriate: no profanity or innuendo in answers.
- Daily prompts get exactly one "One in a Churchillion" answer and an `x` explanation of why it's the rarest (shown when players hover or tap it on the results screen). `x` can be a string or an `{answer: text}` map; prompts without it show a generic line. Set `x` to `false` to turn off the hover "?" for that prompt.

## Supabase
- Migrations live in `supabase/` and are run by hand in the SQL editor, in order.
- Tables use RLS with no policies; everything goes through `security definer` RPCs.
- Every migration ends by revoking execute on all functions, then granting the full public RPC list to `anon, authenticated`. Copy the previous list forward when you add functions.
- **Never commit the admin password** (or its hash) to the repo. Set it privately in the SQL editor.
- Never commit or share the Supabase secret key. The publishable key in index.html is public by design.
- Holiday theme: `html.hol`, on automatically all of December (`?holiday=0` / `?holiday=1` to force). Snow, lights strings (`.hstr`), Santa hat on the crest, snowy school + snowman in `build()`, snow caps drawn per element width by `capSVG()` (selector `SCSEL`). All holiday CSS is under `.hol`.
- Page style: pages open with a hero card (`.phead`/`.phero`, accent per page via `--ac`/`--acd`), shop-style section headers (`.shd` + `.timer` chip), card rows (`.lb li`, `.arow` with `.anum`), results hero `.rtop`.
- Score check (`supabase/24-score-check.sql`): `submit_score` takes the run log (`p_log`: per answer name, tier, ms on prompt, keystrokes `k`, typing ms `ty`, pastes `pa`, hidden-tab ms `hid`, phone `mob`) recorded by `runTm()`. `_score_check` re-adds the score, checks each answer is in its tier, and gives a 0-100 suspicion score with reasons (krillion count, near-700 scores, fast deep answers, pasting, tabbing out, no keystrokes, jumps over the player's usual scores, earlier flags). 70+ is held (`scores.status='held'`, off the board, no coins) until an admin approves it in Players → Score check (`admin_flagged`, `admin_review`); 40-69 is posted but listed there. `get_leaderboard` only shows status ok/approved.
- Leaderboard shows the top 200; past 200 real players a "See More" button loads everyone (`get_leaderboard(p_day, p_all)`, each row has the day's `total`).
- Shop batches: new skins/tags go out twice a week for now. Batch 1 (`supabase/25-shop-batch-1.sql`, Dec 14): Hyperdrive tag, Ski Patrol and Snow Day skins in weekly group 2 (with Molten); Peppermint and Matcha tags and the Referee skin in the daily rotation. Skins can use `scarf`, `puff`, `stripes`, `whistle`, `cross`, `ski` in SKINS.
