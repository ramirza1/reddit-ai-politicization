# Subreddit selection (expansion, 23 Nov 2026)

`config/subreddits.csv` holds every subreddit considered, the decision (`include`: yes or no) and how it
was chosen (`selection`). Reddit publishes no ranked list of subreddits by theme, so each category follows a
stated rule that can be repeated, and the subreddits considered but left out stay in the list with the reason.
Source notes: `docs/Subreddits to add 23 Nov 2026.docx`.

## Rules by category

| Category | Rule | Added |
|---|---|---|
| AI communities | (1) The AI subreddits in Pessianzadeh et al. (2026), all of them. (2) Reddit's Explore top 10 for *Artificial Intelligence & Machine Learning* by weekly visitors (23 Nov 2026). | All Pessianzadeh holds except r/NLP (neuro-linguistic programming); r/isthisAI, r/ClaudeCode, r/aislop, r/AIBubble, r/WeirdCharacters (AI roleplay: listed by Reddit under AI and required by its rules) |
| Tech | Pessianzadeh et al.'s general tech and programming subreddits | r/webdev, r/programming, r/GitHub, r/compsci |
| Work and creative | Reddit's Explore top 10 for *Art*, *Career* and *Education*, keeping communities where AI is debated; leaving out hobby and showcase communities | Art: r/desloppification, r/Art, r/Artadvice. Careers: r/sysadmin, r/recruitinghell, r/RecruitingFails, r/layoffs. Education: r/Teachers (r/CheckMyTurnitin_ai left out: a request board, not discussion). Plus r/Entrepreneur, r/AIJobs (Pessianzadeh) |
| Environment (new) | r/environment's wiki of related subreddits (activism section), plus r/environment, r/sustainability, r/AntiConsumption; energy and climate added from the first findings | 8 after the torrent and activity checks: r/environment, r/sustainability, r/AntiConsumption, r/ExtinctionRebellion, r/ClimateOffensive, r/climate, r/energy, r/RenewableEnergy |
| Mental health (new) | The largest general mental-health community | r/mentalhealth |
| State and local (renamed from Local) | **All 50 states and DC**, one subreddit each. `dc_on_record` marks the states where candidates took a recorded position on data centers (ontheballot.ai, 23 Nov 2026) | 44 states and DC |
| Politics | Unchanged: coverage is already good | none |

**Why all states rather than the data-center states.** Choosing states because candidates there discuss data
centers selects on the outcome: those states will show more data-center talk by construction. Taking all
states, and using `dc_on_record` (or data-center counts per state) as a variable, turns the choice into a
comparison: do states with data-center politics discuss AI differently from those without? State subreddits
are small (0.1-0.8 GB each in the torrent so far), so the cost is modest.

**No more cities (decided 23 Nov).** Data centers sit mostly in rural areas and small towns, which state
subreddits cover better than big-city ones. The 10 largest metro areas not yet covered were considered and left
out (in the list as `no`). The current cities (Columbus, Phoenix, Atlanta, Philadelphia, r/philly, r/nova) stay
for continuity with the first results; r/philly is a candidate to drop. r/nova (Northern Virginia, the largest
data-center market) is the one city-level community with a clear data-center rationale.

## Added because the first findings point to them (not from a top-10 list)

Adopted 23 Nov:
- **Pro- and anti-AI counterparts:** r/accelerate (pro), r/DefendingAIArt (pro), r/ArtistHate (anti, before
  r/antiai), r/BetterOffline (AI-hype criticism). Stance comparisons need a pro-AI side, and r/ArtistHate gives
  an anti-AI baseline before r/antiai existed.
- **Companion chatbots** (a topic in the first topic model): r/CharacterAI, r/MyBoyfriendIsAI.
- **Politically coded product:** r/grok.
- **Energy and climate** (the data-center grid debate): r/climate, r/energy, r/RenewableEnergy.
- **Education:** r/Professors, alongside r/Teachers.

## Checks before downloading

- **Names.** Run `scripts/11_subreddit_metadata.py` in the pipeline repo: it reports any name Arctic Shift doesn't
  know, plus subscribers, creation date and post and comment counts. Still to check: r/Washington (the state,
  not DC) and r/Claude (created 2013, before Anthropic's Claude). r/newyork is the state subreddit (r/nyc is the
  city).
- **Activity floor (agreed).** Many of the environmental activist subreddits are small: keep a subreddit only if
  it had at least 50 comments a month on average in 2025, and record the ones dropped.
- **New subreddits.** r/isthisAI, r/ClaudeCode, r/aislop, r/AIBubble, r/desloppification and r/RecruitingFails
  were probably created in 2025-26 and may not be in the per-subreddit torrent (Dec 2025). Their 2026 months come
  from the monthly dumps (`03_extract_monthly_dumps.py --all-months --add-new`); 2025 months, if needed, from the
  2025 whole-Reddit dumps already on the drive (`--months 2025-01 ... --add-new`), which is a long run.
- **Sizes.** `01_torrent_file_sizes.py <torrent>` lists the size of every planned subreddit, new ones included.

## Torrent check (23 Nov)

Fifteen new subreddits are not in the per-subreddit torrent, which leaves out subreddits that were small or
created late:
- **Dropped (9 environmental activist subreddits):** r/Activism, r/DirectAction, r/EnviroAction, r/EcoEvents,
  r/Divestment, r/EarthStrike, r/SunriseMovement, r/greenpeace, r/FridaysForFuture. Missing from the torrent
  means too small to meet the activity floor, so they are out (kept in the list as `no`).
- **Rule: every included subreddit has a complete series, Nov 2021 to Oct 2026** (or from the month it was created).
- **Kept, from the monthly dumps (3):** r/WeirdCharacters, r/desloppification, r/RecruitingFails (new in 2025-26
  and large). 2026 from `03_extract_monthly_dumps.py --all-months --add-new`; 2025 from the 2025 whole-Reddit
  dumps on the drive, `--months` from each one's creation month (`11_subreddit_metadata.py` gives the dates).
- **Dropped (3):** r/OpenSourceAI, r/AITools, r/Claude: small, and a complete series would need a pass over every
  2025 dump.

- **r/AIBubble** (24 Nov) is not in the torrent either: created Sep 2024 but inactive until Nov 2025. Its series
  starts Nov 2025 (Nov-Dec 2025 extracted from the 2025 dumps).
- **r/350** (24 Nov) is dropped: below the activity floor.

150 subreddits are now included: 62 with data, 88 to add.

(Since 11 Dec 2026: the topic paper says **149** (r/mentalhealth is left out of every text analysis, because its rules
ban posts about AI; it is mentioned once, in methods). The networks paper says **150**: users' activity in
r/mentalhealth counts when finding their other communities.)

## Effect on the figures

New categories (Environment, Mental health) and the renamed State and local category need new colors and
groups in `07_figures.R` and the dashboard after the next filter run. The 62-subreddit results stay comparable:
every earlier subreddit is still in.
