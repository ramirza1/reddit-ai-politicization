# Methods: the public opinion paper (communities, migration and key actors)

Draft, 2 Dec 2026. Methods for the paper on how communities around AI discourse formed, with r/antiai as the focal
case. Each script has its own section: what it does, the choices made and why, how it is checked and where its numbers
come from. All four scripts are written (02 built and tested; 03, 08 and 10 written 2 Dec and tested on fake data, not yet run
on the real tables). Numbers marked **[fill in]** come from the named output file once it is run.

Related: `docs/methods_topic_paper.md` (data, sample, AI filter and topic methods, which this paper shares; sections
2-4 there apply here unchanged), `docs/data_plan.md` (storage and ethics), `scripts/README.md`. The scope note for the
advisor meeting is in the Academics project (`public-opinion-paper-scope.md`).

---

## 1. Questions and design

1. **How does AI discourse change over time?** Across the sample and within r/antiai. Taken from the topic paper
   (issue counts by month, topics by year, r/antiai post flairs); not repeated here.
2. **What does user migration look like?** Who moves into r/antiai, and who is active in r/antiai and other communities
   at the same time, as it grows.
3. **Who are the key actors?** The most active users within communities, separated from brokers, and users who bridge
   several communities.

**Framing question: is r/antiai a community, or a catch-all for venting from the home feed?** A community has regulars
who return, a core that writes much of the content, and newcomers who become regulars. A catch-all is dominated by
one-off participants who arrive through popular threads, often regulars of other subreddits bringing their own concerns
(jobs, art) when a matching thread reaches their feed. Questions 2 and 3 both bear on it.

**Comparison forums.** r/antiai (negative about AI), r/technology (neutral, large, long-running) and r/accelerate
(pro-AI). The third separates what is specific to negativity from what is specific to AI communities; users active in
both r/antiai and r/accelerate are a question of their own.

| Step | Script | Status |
|---|---|---|
| Pseudonymous user tables | `02_user_activity.py` | built (2 Dec) |
| Network inputs: tiers, overlap, breadth, thread co-participation | `03_networks.py` | written (2 Dec) |
| Migration, concurrent participation, community vs catch-all | `08_migration.py` | written (2 Dec) |
| Centrality and key actors | `10_key_actors.R` | written (2 Dec) |
| Mixing by home community, sociograms | `12_mixing.py`, `13_mixing_figures.R` | written (2 Dec) |

---

## 2. Data and window

The same raw data, 150 subreddits, bot rules and AI flags as the topic paper (its sections 2-4). Window: **November
2021 to October 2026.** r/antiai's activity starts in earnest around April 2025; r/accelerate's data starts in June
2024. Months are used for flows (cohorts, arrivals) and quarters for tiers and network snapshots.

**The sample is 150 subreddits, not all of Reddit.** Where a user was "active elsewhere" means elsewhere among the 150;
"no activity in the sample" is not "new to Reddit". Tracing r/antiai users across all of Reddit for 2025-26 (from the
monthly whole-Reddit dumps) is planned once the data are on the CIND drive.

---

## 3. Ethics and pseudonymization

- **Keyed pseudonyms.** Each username becomes "u" + 16 hex characters, an HMAC-SHA256 of the name with a secret key.
  The same user gets the same pseudonym in every subreddit and run, so activity can be linked across communities
  without storing names. Without the key, nobody holding the tables can link a pseudonym to a username, even with a
  list of usernames to try. (The pipeline's earlier unkeyed hash used a public default key, so it did not have this
  property.)
- **The key** is made once, kept in `private_root` on the external drive with a backup, and never written to GitHub or
  OneDrive. The script refuses to run without it and never overwrites it, since a new key would change every pseudonym.
- **Storage.** User-level tables stay on the laptop (`work_root/users/`, outside OneDrive and Git) with a copy on the
  drive. Only aggregates are written to `outputs/`.
- **Reporting.** Aggregates and anonymized profiles of key actors (activity level, communities, tenure, moderator or
  not); never usernames, pseudonyms, or quotations.
- **IRB:** public data, pseudonymized, aggregates and profiles only. **[fill in: IRB determination]**

---

## 4. `02_user_activity.py`: pseudonymous user tables (built)

**What it does.** Reads every post and comment in the window from the Parquet on the drive and writes user-level
tables keyed by pseudonym.

**Row rules, shared with the AI filter.** The script counts exactly the rows 01 kept: bot accounts (AutoModerator and
names ending in "bot") and months before a subreddit's series start are left out. AI flags (AI-matched post or comment,
comment in an AI thread) are read from 01's flag files, not recomputed; templates found by 01b are not counted as AI.

**[deleted] authors.** Posts and comments whose author is [deleted] cannot be linked to anyone. They are counted per
subreddit, then dropped; their share is reported in `summary.csv`. **[fill in: share by subreddit, especially the
three forums]**

**Tables:**
- **user × subreddit × month** (every subreddit): posts, comments, AI-matched posts, AI-matched comments, comments in
  AI threads, and posts and comments made as a moderator (`distinguished = "moderator"`, set when a moderator posts or
  comments in that role). Posts-only, comments-only and combined views are all taken from this one table.
- **user × thread** (r/antiai, r/technology, r/accelerate): comments per user per thread and the month of the first,
  for the thread co-participation networks.
- **threads** (the same three): one row per thread (post) with its month, author's pseudonym, post flair and whether it
  is an AI thread. The flair gives a cheap thread-level topic in r/antiai.
- **crossposts** (all subreddits): every crosspost with its subreddit, month, author's pseudonym, the parent post and
  the parent's subreddit (blank when the parent is outside the 150).

**Checks.** For every subreddit, total posts, comments and AI matches in the user table (including [deleted] authors
before they are dropped) are compared with 01's monthly counts (`matches_01` in `summary.csv`). The test suite
(`tests/run_tests.py`) checks, on a small fixture: the run stops without a key; per-user counts against values
computed by hand with the HMAC; no usernames anywhere in the output; one pseudonym per user across subreddits;
thread tables only for the chosen subreddits; crosspost parents resolved; moderator and [deleted] handling.

**Size.** About 127M user-subreddit-month rows for the window (47M in 2025-26); r/antiai about 476k user-months
(77k posts and 2.28M comments). **[fill in from `summary.csv` after the full run]**

---

## 5. `03_networks.py`: network inputs

**Activity tiers.** Each user in each subreddit and quarter is classified by items (posts plus comments):
- **one-off:** 1 item;
- **occasional:** 2-4 items, or 5 or more all in one month;
- **regular:** 5 or more, in at least 2 of the quarter's 3 months, so one burst in a single viral thread does not
  make someone a regular (`--regular`, `--min-months`).

The same tiers are computed on AI-matched items only (`tier_ai`). The window's first and last quarters are partial
(Nov-Dec 2021, Oct 2026) and marked as such.

Tiers keep sporadic, feed-driven participation in view instead of filtering it out, which is what makes the
community-vs-catch-all question measurable. The bar of 5 is checked against the descriptives (how many users and how
much content each tier holds) before it is fixed. Regulars (or a k-core) are used for network pictures and centrality;
all tiers for migration and participation.

**Bipartite user × subreddit edges, by quarter** (`user_quarter/<subreddit>.parquet`): posts, comments, AI-matched
posts and comments, items as moderator, months active, first quarter in the subreddit and tier. Posts and comments
are kept apart (posts set agendas; comments are engagement). **All activity** is the main version (where users
spend time); **AI-matched activity only** is a robustness version (where they carry AI talk).

**Breadth** (for bridging), per user and quarter: subreddits and community types active in (any activity and as a
regular), and how evenly items spread across types (entropy, normalized to 0-1). Bipartite betweenness over millions
of users is too slow to compute exactly, so bridging is measured by breadth.

**Subreddit × subreddit projection.** Shared users and Jaccard similarity between subreddits' user sets (the
incidence matrix times its transpose, as in EDUC 7847), per quarter, for all users, regulars only and AI-matched
activity only: the first picture of where r/antiai sits among the 150.

**Thread co-participation (user × user), within each of the three forums, by quarter.** Two users are linked when they
comment in the same thread. This fits Reddit, where participation is organized by communities and topics more than by
deliberate replies to individuals, so direct reply networks are not used.
- **Nodes:** the forum's regulars in the quarter. A thread belongs to the quarter of its post.
- **Large threads: both remedies.** A thread with n commenters creates n(n-1)/2 links, so megathreads would
  dominate (r/technology's front-page threads run to thousands of comments). Each thread adds 1/(n-1) to each pair
  of regulars in it, with n = everyone who commented, regulars or not (fractional weighting; Newman 2001), so a pair
  meeting in a 2-person thread gets 1 and in a 1,000-person thread 0.001. Threads with more than 500 regulars
  commenting are also left out of the projection, mainly to keep it computable; the summary reports how many threads
  and what share of comments that removes (`--max-thread-regulars`).
- **Ties:** pairs who share at least two threads (`--min-shared`); `shared_threads` (plain count) is kept beside
  the fractional weight.
- **Summary per forum and quarter** (`coparticipation_summary.csv`): threads, comments, commenters, regulars and
  their share of comments, capped threads, nodes, edges, density.

**Output:** edge lists for R/igraph, pseudonymous, on the laptop only.

---

## 6. `08_migration.py`: migration and concurrent participation

All outputs are aggregate tables (no pseudonyms) for figures; cells counting fewer than 10 users are blanked
(`--min-cell`).

**Who moves in.** Monthly cohorts by first month in the forum (from about April 2025 for r/antiai). The window's
first 6 months give no cohorts: users first seen then may have been active before the window. For each cohort, where its
members were active among the 150 subreddits in the 6 months before: which AI communities, r/aiwars, art and
creative, work, politics, state and local, or none in the sample. Comparator: newcomers to r/technology and
r/accelerate in the same months. **Retention** per cohort: active again in the forum within 1, 3 and 6 months
(reported only where the window allows that many months after), and regular in any later quarter. **Tier
transitions:** each quarter's newcomers by first tier, and their tier (or absence) the next quarter.

**Concurrent participation (the main measure).** Users active in r/antiai and in other subreddits in the same
quarter: which subreddits and community types, and how that mix changes as r/antiai grows. All activity, with
AI-matched activity as a robustness check. Migration here means overlap and arrival, not leaving: users rarely
abandon one subreddit for another, and crossposting is too uncommon to stand in for user overlap.

**Community or catch-all,** by tier and quarter, with r/technology and r/accelerate as benchmarks:
- share of r/antiai's comments written by one-off, occasional and regular participants;
- tier transitions and retention: do each quarter's newcomers come back and become regulars?
- **concerns carried in:** regulars of another subreddit (e.g. r/jobs) who appear in r/antiai only once or
  sporadically (one-off or occasional in the forum, regular in the other subreddit, same quarter), by home
  subreddit, and their comments by post flair and in the top 1% of threads, against all commenters;
- **feed signatures,** per month: the newcomer share of commenters, the drive-by share (one item in the forum in the
  whole window; right-censored near the end) and the share of comments in that month's top 1% of threads.

**Concentration.** Per subreddit and month, the share of content by the top 1% and top 10% of users, and the Gini
coefficient, for the three forums plus r/ChatGPT.

**Crossposts (a complement).** Posts shared into r/antiai from other subreddits and out of it, by source, destination
and quarter: a content-level link alongside user overlap.

---

## 7. `10_key_actors.R`: centrality and key actors

Adapted from the EDUC 7847 scripts (`05_centrality_D3.R`, `06_key_actors_D4.R`), on 03's networks.

- **Graph:** per forum and quarter, the largest component of 03's network (outside it betweenness and eigenvector
  are near zero, and those zero-zero points would look like key actors). If it has more than 3,000 users it is cut
  to the 3,000 most active regulars and the largest component recomputed, since exact betweenness is slow on large
  dense graphs (`--max-nodes`; recorded as `core_only`).
- **Centrality:** degree, strength (fractional weights), betweenness (unweighted, since igraph reads weights as
  distances) and eigenvector (fractional weights; unweighted as a check). Closeness is not used.
- **Key actor analysis,** as in class: eigenvector centrality regressed on betweenness (scaled to max = 1). In a
  co-participation network degree largely tracks how much someone comments; the residuals separate **brokers**
  (negative: less eigenvector centrality than their betweenness predicts, linking otherwise separate parts of the
  conversation) from users **central among the central** (positive). The 10 largest residuals each way are reported.
  Borgatti's (2006) key-player measures remain an option.
- **Bridging across communities** (bipartite user × subreddit): users with substantial activity in several
  communities or community types; how their activity is spread across types; betweenness in the bipartite graph.
- **Moderators.** Users who post or comment as moderators are flagged: they are likely central by role rather than
  influence, most of all in r/antiai, which enforces strict posting rules.
- **Summary per forum and quarter:** nodes, edges, density, transitivity, Spearman correlation of degree with
  activity, correlation of eigenvector with betweenness, moderators among the top 20 by each measure.
- **Reporting:** anonymized profiles only (`key_actor_profiles.csv`: role, rank, activity counts rounded to two
  significant figures, months active, tenure in quarters, other subreddits and community types, moderator or not),
  and one key actor figure per forum without labels.

**Out of scope:** exponential random graph models, community detection, QAP.

---

## 7b. `12_mixing.py`: who meets whom, by home community

The key actor regression finds few brokers, mostly because each thread links all its commenters to each other: in a
dense core, centrality tracks activity. Following the logic of the karate-club example (brokerage as ties across
known factions), the factions here are users' **home communities** and the shared activity is commenting in the
same thread.

- **Home community**, per user, forum and quarter: the community group where the user posted and commented most that
  quarter outside the forum, among the 150 subreddits. The forum itself never counts, so "AI communities" means other
  AI communities; the single AI subreddit each user is most active in is also kept, and the sociograms name the
  counterpart forum (r/accelerate for r/antiai and vice versa) and the three most common AI homes, grouping the rest as
  "other AI subreddits". Politics types are combined; AskReddit counts only when it is the user's only other
  community, since its size would otherwise make it most people's home. Users with no other activity in the sample are
  "no other activity in the sample". The second community and whether the user is a regular in 2+ types are kept.
- **Main community:** for each user and quarter, the share of their posts and comments in the sample that are in the
  forum (1 = only here). The share of each tier doing most of their posting there (over half) is a direct measure of
  whether the forum is a community in its own right or a place people visit from elsewhere.
- **Nodes and ties:** every commenter in the forum that quarter (all tiers), so occasional and one-off participants,
  the people most likely to bring concerns from elsewhere, are included. Each thread adds 1/(n-1) to every pair of
  its n commenters. Because the measures are computed from each thread's composition, no thread cap or minimum of
  shared threads is needed.
- **Measures:** the mixing matrix of tie weight between home communities against what random mixing would give
  (a_i a_j); Newman's (2003) assortativity (0 = people meet regardless of community; 1 = only their own), for all
  commenters and for regulars only; for each user the E-I index (Krackhardt and Stern 1988), (external - internal) /
  (external + internal) tie weight, and the number of other communities met; the composition of threads by post
  flair (normalized entropy of home communities). Brokers are regulars whose ties reach the most other communities.
- **Sociograms:** a random sample per forum and quarter (300 regulars, 300 occasional, 150 one-off) and the ties among
  them, coloured by home community; and, in 10, the key actor network (brokers, the most central and a random sample
  of other regulars) coloured by role and by home community. Sizes are posts and comments on a log scale.
- **Checks:** the unit test reproduces a hand-computed mixing matrix, assortativity and E-I on a small network; on
  synthetic data where users are assigned to threads at random, observed/expected ratios come out at about 1, as
  they should.
- **Caveats:** "only this forum" means only within the 150 subreddits; home communities come from activity counts,
  not identity; E-I depends on group size (small groups have mostly external ties), so it is compared with its
  value under random mixing.

## 7c. `14_feed_change.py` and `15_feed_figures.R`: the For You feed, and 2026 against 2025 (tentative)

Reddit announced a split of its home feed into For You (joined communities plus recommendations) and Following on
28 October 2026, rolled out over the following weeks; users reported the tabs from 6 September 2026, so September
and October may overlap with a test. Earlier, in April 2026, r/all had been retired and redirected to the
personalized home feed. This is an incidental, descriptive analysis: the platform's rollout is not known in
detail, other things changed at the same time, and we do not speculate on the platform's dynamics. The main
contrast is **year on year**: July-October 2026 against July-October 2025, asking whether the forums have
consolidated (more of their participants mainly or only there, a denser core) or draw more people from elsewhere.

- **Data:** runs on the data as it is (to October 2026). 14 reads each forum's posts and comments directly from the
  Parquet, pseudonymizing authors in memory with 02's key, so later months can be added for the forums alone (API
  download of November for r/antiai and r/accelerate; r/technology from the monthly dump) without rebuilding 01-03.
  It uses only complete months and says which it skipped.
- **Daily series** from 1 July: people posting or commenting, first-timers (first post or comment ever in the forum),
  and the share of activity by people who joined in the last 30 days, with the same days a year earlier (shifted 364
  days, same weekdays); both dates marked.
- **Monthly measures** for every complete month from June 2025 (so July-October of both years, and the year in
  between). Each user-month is
  *new this month*, *joined in the previous 3 months* or *earlier*. Measures: share new and their share of
  activity; **consolidation**: share of users for whom the forum is over half (mainly here) or all (only here) of
  their posts and comments in the sample over the three months up to the month, and the home-community composition;
  concentration (Gini, top 1%); network shape among users with 3+ items, linked by 2+ shared threads as in 03 (mean
  degree, density, largest component, clustering); mixing by status and by home (12's method). Home communities and
  the main-community share come from 02's user_month tables over the three months up to each month, the same rule in
  both years.
- **Sociograms** use the same rule in every panel (the 150 active users with most ties plus a random sample, 300 in
  all), coloured by status: by quarter from 2025Q2 then the latest month (r/antiai and r/accelerate, the forums 14
  also runs by quarter), and by month from June 2025; by main community, 2025 above 2026 for the months in both
  years. A fixed-size sample from a larger forum looks looser, so read the spread with the network measures in
  `monthly.csv` (mean ties, largest component).
- **Figures:** Y1a-c (one measure each, three forums on one scale), Y4 quarterly and monthly, Y4c, Y5 (home
  composition every month). The monthly measures are a table (`Y2_monthly_table.csv`, 2025 and 2026 side by side).
  Nothing in Y1 changes visibly at the first reports or the announcement; the forums follow their own trends.
- **Caveats:** readers who never comment are invisible, and a recommendation feed may mostly add readers; a month or
  two of possible overlap with a test is short.

## 7d. `12_mixing.py --split-politics`: partisans in r/technology

The home-community sociograms show many r/technology participants whose home is political. The question here is
**partisan sorting**, not ideology, so with `--split-politics` 12 splits that group into **partisan left**
(r/democrats, r/Liberal, r/progressive), **partisan right** (r/Conservative, r/Republican) and **non-partisan** (every
other political subreddit: general, ideological left and right including r/antiwork and r/Libertarian, ideological
debate, cross-partisan Q&A), from `community_type` in `config/subreddits.csv`. r/antiwork stays a political
(ideological / labour) community in the codebook; it is non-partisan here. (Before 4 Dec 2026 the split counted
ideological subreddits as left or right, and r/antiwork, the main home of the "left" group, drove the apparent
decline of the left in r/technology.)

First results point to little partisan sorting: political participants in the AI forums mostly come from general
and ideological communities, and few post in partisan subreddits. This fits a reading in which AI has become
political through grassroots communities without becoming partisan, and Baldassarri's (2025) structural critique of
partisanship as a "mega-identity": people hold many, partly contradictory affiliations that do not flatten into two
camps, and binary measures overstate the divide. Reference: Baldassarri, D. (2025). We are Many: A Structural
Critique of Partisan Identities (and Identity Politics). *Sociologica*, 19(2), 51-65.
https://doi.org/10.6092/issn.1971-8853/21583 Every 12 measure is then available by lean, written to
`mixing_politics/` so the main run is kept, plus `politics_activity.csv`: for users whose home is political, how
their posts and comments split between the forum and political subreddits. 13 with `--split-politics` adds P1
(partisans' share of each forum's commenters by quarter), P2 (forum vs political subreddits) and P3 (left-right ties
observed vs expected: do partisans of different sides meet in the same threads?). 10 with
`--figures-only --home-set politics` redraws the key-actor sociogram with the split.

Both runs of 12 also write `political_profile.csv`, the direct answer to "do people whose home is political or
state and local post in partisan subreddits?": for each forum, quarter, home community and tier, how many users
also posted or commented that quarter in partisan left subreddits (r/democrats, r/Liberal, r/progressive), partisan
right (r/Conservative, r/Republican), both, only other political subreddits (general, ideological, debate, labour,
cross-partisan Q&A), or none. `political_subreddits.csv` names the subreddits: for the same users, the share who posted
or commented in each political subreddit (with its community type). 13 draws P4 (the profile) and P4b (the named
subreddits) for r/technology (`--p4-forum` to change), the latest full quarter, for the Politics and State and local
homes with Tech for comparison.

## 7e. `16_broker_emotion.py`: do brokers calm or heat up threads?

Applies the collective emotion dimensions of Goldenberg and Cao (2026) to key actors, without a full collective
emotion analysis. Groups, per forum and quarter: brokers and the "central among the central" (bottom and top 10% of
10's eigenvector-on-betweenness residual), cross-community users (top 10% of regulars by home communities met, from
12), other regulars (comparison), occasional and one-off. Measures:

- **own expression:** mean valence and intensity of each group's comments;
- **thread context:** volume, mean valence, intensity and unity (1 - SD of valence) of threads with and without a
  group member, within thread-size bands;
- **entry change:** others' comments in the 5 after a member's first comment in a thread minus the 5 before (calming =
  intensity down, unity up), against the same change after other regulars' entries;
- **replies:** tone of direct replies to members' comments, and how closely reply valence follows the parent's.

- **emotion network:** the quarter's co-participation network (users with 3+ comments, ties = 2+ shared threads,
  fractional weights), each user scored by the mean valence (and intensity) of their own comments. All users are
  kept whatever their number of comments: one angry comment among three is part of how that user took part.
  **Emotional assortativity** is the weighted correlation of tied users' scores, against the same with scores shuffled
  across users (the chance level is not exactly 0 in a finite network). **Neighbour spread** is the weighted SD of the
  scores of the people each user shares threads with: brokers who bridge emotionally different people should have a
  higher spread than other regulars. In the spirit of Goldenberg and colleagues' collective measures, at the level of
  who meets whom.

Figures, one panel per forum and the same scale in every panel: E1 (group mean valence of own comments), E1b (shares
of negative and positive comments), E3 (valence of replies received), E4 sociogram coloured by valence with key actors
marked and the network numbers on each panel, E4b by intensity. The entry change is a table (key actors minus other
regulars, with bootstrap intervals): the changes are near zero.

Valence is VADER's compound score (-1 to 1; Hutto and Gilbert 2014) as a **placeholder**: intensity is |valence|,
and neither is arousal. VADER scores word-list tone, not stance toward AI, and many comments score 0, so group means
sit close to 0 and r/antiai and r/technology look alike; |valence| also rises with comment length. When the LLM
ratings exist, `--scores` takes a file of comment id and valence (and intensity) instead. The broker intervals are
wide mainly because there are few brokers; better coding will not narrow them much, pooling quarters would. The entry
comparison is descriptive: key actors choose which threads to join and when.

## 8. Validation and robustness

| Choice | Check |
|---|---|
| Activity tiers (5+ = regular) | Users and content per tier (`tiers_summary.csv`) before fixing the bar; rerun 03 with `--regular 3` and `10` |
| All activity vs AI-matched | Concurrent participation and bridging rerun on AI-matched activity |
| Megathreads | Fractional weights plus a cap; rerun with `--max-thread-regulars 0` (no cap) where it fits in memory, or a lower cap |
| Moderators | Key actors with and without moderator-flagged users |
| Window and sample | r/accelerate from Jun 2024 only; whole-Reddit tracing later (CIND drive) |
| User tables and scripts | `matches_01` against the filter's counts; unit tests for 02, 03, 08, 10, 12 (and its politics split), 14 and 16 on hand-built data with known tiers, weights, cohorts, broker, newcomers and thread tone |

---

## 9. Limitations

- **150 subreddits, not all of Reddit**: overlap and "where they came from" are measured within the sample.
- **[deleted] authors** cannot be linked and are dropped; if deletion is more common in some communities or periods,
  participation there is undercounted (share reported per subreddit).
- **Right-censoring:** newcomers late in the window have less time to return, so retention for 2026 cohorts is
  measured over shorter spans; compare cohorts over the same number of months.
- **Reading is not measured:** the data show who posts and comments, not who reads (lurkers), so a feed-driven reader
  who never comments is invisible.
- **Collector change** and data gaps as in the topic paper (section 12 there).
- **Reddit is not the public** (McGregor 2020).

---

## References

- Krackhardt, D. and Stern, R.N. (1988) 'Informal networks and organizational crises: An experimental simulation',
  *Social Psychology Quarterly*, 51(2), pp. 123-140.
- Newman, M.E.J. (2003) 'Mixing patterns in networks', *Physical Review E*, 67(2), 026126.
- Borgatti, S.P. (2006) 'Identifying sets of key players in a social network', *Computational and Mathematical
  Organization Theory*, 12(1), pp. 21-34.
- McGregor, S.C. (2020) '"Taking the temperature of the room"', *Public Opinion Quarterly*, 84(S1).
- Newman, M.E.J. (2001) 'Scientific collaboration networks. II. Shortest paths, weighted networks, and centrality',
  *Physical Review E*, 64(1), 016132.
- Goldenberg, A. and Cao, Y. (2026) 'Collective emotion regulation', *American Psychologist*,
  https://doi.org/10.1037/amp0001729.
- Hutto, C.J. and Gilbert, E. (2014) 'VADER: A parsimonious rule-based model for sentiment analysis of social media
  text', *Proceedings of the International AAAI Conference on Web and Social Media*, 8(1), pp. 216-225.
- EDUC 7847 course materials (two-mode networks and projections; centrality; key actor analysis).
- **[add: literature on Reddit migration and community formation from `ai-backlash-literature-notes.md`]**
