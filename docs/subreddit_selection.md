# Subreddit selection (expansion, 23 Nov 2026)

`config/subreddits.csv` holds every subreddit considered, the decision (`include`: yes, review, no) and how it
was chosen (`selection`). Reddit publishes no ranked list of subreddits by theme, so each category follows a
stated rule that can be repeated, and the subreddits considered but left out stay in the list with the reason.
Source notes: `docs/Subreddits to add 23 Nov 2026.docx`.

## Rules by category

| Category | Rule | Added |
|---|---|---|
| AI communities | (1) The AI subreddits in Pessianzadeh et al. (2026), all of them. (2) Reddit's Explore top 10 for *Artificial Intelligence & Machine Learning* by weekly visitors (23 Nov 2026). | All Pessianzadeh holds; r/isthisAI, r/ClaudeCode, r/aislop, r/AIBubble. r/WeirdCharacters to review |
| Tech | Pessianzadeh et al.'s general tech and programming subreddits | r/webdev, r/programming, r/GitHub, r/compsci |
| Work and creative | Reddit's Explore top 10 for *Art*, *Career* and *Education*, keeping communities where AI is debated; leaving out hobby and showcase communities | Art: r/desloppification, r/Art, r/Artadvice. Careers: r/sysadmin, r/recruitinghell, r/RecruitingFails, r/layoffs. Education: r/Teachers. Plus r/Entrepreneur, r/AIJobs (Pessianzadeh) |
| Environment (new) | r/environment's wiki of related subreddits (activism section), plus r/environment, r/sustainability, r/AntiConsumption | 15 |
| Mental health (new) | The largest general mental-health community | r/mentalhealth |
| State and local (renamed from Local) | **All 50 states and DC**, one subreddit each. `dc_on_record` marks the states where candidates took a recorded position on data centers (ontheballot.ai, 23 Nov 2026) | 44 states and DC |
| Politics | Unchanged: coverage is already good | none |

**Why all states rather than the data-center states.** Choosing states because candidates there discuss data
centers selects on the outcome: those states will show more data-center talk by construction. Taking all
states, and using `dc_on_record` (or data-center counts per state) as a variable, turns the choice into a
comparison: do states with data-center politics discuss AI differently from those without? State subreddits
are small (0.1-0.8 GB each in the torrent so far), so the cost is modest.

**Cities: decision needed.** The current cities (Columbus, Phoenix, Atlanta, Philadelphia, r/philly, r/nova)
were chosen for data-center activity, so they carry the same selection problem. A repeatable rule would be the
largest US metro areas: the 10 largest not yet covered are listed as `review` (r/nyc, r/LosAngeles, r/chicago,
r/Dallas, r/houston, r/Miami, r/boston, r/bayarea, r/Detroit, r/Seattle). City subreddits are larger than state
ones (r/nyc and r/chicago especially), so check sizes first. Either way, keep the current cities and record why
they were chosen.

## Suggested for review (not from a top-10 list)

Added as `review` because the first findings point to them, not because a list did:
- **Pro- and anti-AI counterparts:** r/accelerate (pro), r/DefendingAIArt (pro), r/ArtistHate (anti, before
  r/antiai), r/BetterOffline (AI-hype criticism). Stance comparisons need a pro-AI side, and r/ArtistHate gives
  an anti-AI baseline before r/antiai existed.
- **Companion chatbots** (a topic in the first topic model): r/CharacterAI, r/MyBoyfriendIsAI.
- **Politically coded product:** r/grok.
- **Energy and climate** (the data-center grid debate): r/climate, r/energy, r/RenewableEnergy.
- **Education:** r/Professors, alongside r/Teachers.

## Checks before downloading

- **Names.** Run `scripts/11_subreddit_metadata.py` in the pipeline repo: it reports any name Arctic Shift doesn't
  know, plus subscribers, creation date and post and comment counts. Check: r/newyork (city or state?),
  r/Washington (state, not DC), r/NLP (probably neuro-linguistic programming: drop if so), r/Claude (created
  2013, before Anthropic's Claude), r/WeirdCharacters, r/CheckMyTurnitin_ai.
- **Activity floor.** Many of the environmental activist subreddits are small. Proposed rule: keep a subreddit
  only if it had at least 50 comments a month on average in 2025; record the ones dropped.
- **New subreddits.** r/isthisAI, r/ClaudeCode, r/aislop, r/AIBubble, r/desloppification and r/RecruitingFails
  were probably created in 2025-26 and may not be in the per-subreddit torrent (Dec 2025). Their 2026 months come
  from the monthly dumps (`03_extract_monthly_dumps.py --all-months --add-new`); 2025 months, if needed, from the
  2025 whole-Reddit dumps already on the drive (`--months 2025-01 ... --add-new`), which is a long run.
- **Sizes.** `01_torrent_file_sizes.py <torrent>` lists the size of every planned subreddit, new ones included.

## Effect on the figures

New categories (Environment, Mental health) and the renamed State and local category need new colors and
groups in `07_figures.R` and the dashboard after the next filter run. The 62-subreddit results stay comparable:
every earlier subreddit is still in.
