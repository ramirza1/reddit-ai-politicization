# Methods: the public opinion paper (communities, migration and key actors)

Draft, 2 Dec 2026. Methods for the paper on how communities around AI discourse formed, with r/antiai as the focal
case. Each script has its own section: what it does, the choices made and why, how it is checked and where its numbers
come from. `02_user_activity.py` is built; 03, 08 and 10 are planned, and their sections describe the design agreed on
2 Dec, to be updated as they are written. Numbers marked **[fill in]** come from the named output file once it is run.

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
| Network inputs: tiers, bipartite edges, thread co-participation | `03_networks.py` | planned |
| Migration, concurrent participation, community vs catch-all | `08_migration.py` | planned |
| Centrality and key actors | `10_key_actors.R` | planned |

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

## 5. `03_networks.py`: network inputs (planned)

**Activity tiers.** Each user in each subreddit and quarter is classified by items (posts plus comments):
- **one-off:** 1 item;
- **occasional:** 2-4 items;
- **regular:** 5 or more, ideally spread over at least 2 of the quarter's 3 months, so one burst in a single viral
  thread does not make someone a regular.

Tiers keep sporadic, feed-driven participation in view instead of filtering it out, which is what makes the
community-vs-catch-all question measurable. The bar of 5 is checked against the descriptives (how many users and how
much content each tier holds) before it is fixed. Regulars (or a k-core) are used for network pictures and centrality;
all tiers for migration and participation.

**Bipartite user × subreddit edges, by quarter.** Posts and comments as separate weights (posts set agendas; comments
are engagement). **All activity** is the main version (where users spend time); **AI-matched activity only** is a
robustness version (where they carry AI talk).

**Subreddit × subreddit projection.** Shared users and Jaccard similarity between subreddits' user sets (the
incidence matrix times its transpose, as in EDUC 7847): the first picture of where r/antiai sits among the 150.

**Thread co-participation (user × user), within each of the three forums, by quarter.** Two users are linked when they
comment in the same thread. This fits Reddit, where participation is organized by communities and topics more than by
deliberate replies to individuals, so direct reply networks are not used.
- **Large threads.** A thread with n commenters creates n(n-1)/2 links, so megathreads would dominate (r/technology's
  front-page threads run to thousands of comments). Each thread adds 1/(n-1) to each pair (fractional weighting;
  Newman 2001), and/or threads above a size cap are left out. **[decide: fractional weights, a cap, or both]**
- **Scale.** Projected sparsely per quarter among regulars, keeping pairs who share at least two threads.

**Output:** edge lists for R/igraph, pseudonymous, on the laptop only.

---

## 6. `08_migration.py`: migration and concurrent participation (planned)

All outputs are aggregate tables (no pseudonyms) for figures.

**Who moves in.** Monthly cohorts by first month in r/antiai (from about April 2025). For each cohort, where its
members were active among the 150 subreddits in the 6 months before: which AI communities, r/aiwars, art and
creative, work, politics, state and local, or none in the sample. Comparator: newcomers to r/technology and
r/accelerate in the same months.

**Concurrent participation (the main measure).** Users active in r/antiai and in other subreddits in the same
quarter: which subreddits and community types, and how that mix changes as r/antiai grows. All activity, with
AI-matched activity as a robustness check. Migration here means overlap and arrival, not leaving: users rarely
abandon one subreddit for another, and crossposting is too uncommon to stand in for user overlap.

**Community or catch-all,** by tier and quarter, with r/technology and r/accelerate as benchmarks:
- share of r/antiai's comments written by one-off, occasional and regular participants;
- tier transitions and retention: do each quarter's newcomers come back and become regulars?
- **concerns carried in:** regulars of another subreddit (e.g. r/jobs) who appear in r/antiai only once or
  sporadically, and whether they appear in threads on their home topic (by post flair or topic) and in the most popular
  threads;
- **feed signatures:** the newcomer share, the drive-by share (one comment, never back) and the share of comments in
  the top 1% of threads.

**Concentration.** Per subreddit and month, the share of content by the top 1% and top 10% of users, and the Gini
coefficient, for the three forums plus r/ChatGPT.

**Crossposts (a complement).** Posts shared into r/antiai from other subreddits and out of it, by source, destination
and quarter: a content-level link alongside user overlap.

---

## 7. `10_key_actors.R`: centrality and key actors (planned)

Adapted from the EDUC 7847 scripts (`05_centrality_D3.R`, `06_key_actors_D4.R`), on 03's networks.

- **Centrality:** degree (weighted and unweighted), betweenness and eigenvector, per forum and quarter. Closeness only
  on the largest component; edge weights are tie strengths, not distances.
- **Key actor analysis.** In a co-participation network degree largely tracks how much someone comments. Regressing
  betweenness on eigenvector centrality (and the reverse) and reading the residuals separates **brokers** (more
  betweenness than their eigenvector predicts: linking otherwise separate parts of the conversation) from **the merely
  active** (central among the central). Borgatti's (2006) key-player measures as an option.
- **Bridging across communities** (bipartite user × subreddit): users with substantial activity in several
  communities or community types; how their activity is spread across types; betweenness in the bipartite graph.
- **Moderators.** Users who post or comment as moderators are flagged: they are likely central by role rather than
  influence, most of all in r/antiai, which enforces strict posting rules.
- **Reporting:** anonymized profiles only (activity, communities, tenure, moderator or not).

**Out of scope:** exponential random graph models, community detection, QAP.

---

## 8. Validation and robustness

| Choice | Check |
|---|---|
| Activity tiers (5+ = regular) | Users and content per tier before fixing the bar; results with 3+ and 10+ |
| All activity vs AI-matched | Concurrent participation and bridging rerun on AI-matched activity |
| Megathreads | Fractional weights vs a thread-size cap; results with and without the largest threads |
| Moderators | Key actors with and without moderator-flagged users |
| Window and sample | r/accelerate from Jun 2024 only; whole-Reddit tracing later (CIND drive) |
| User tables | `matches_01` against the filter's counts; unit tests (section 4) |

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

- Borgatti, S.P. (2006) 'Identifying sets of key players in a social network', *Computational and Mathematical
  Organization Theory*, 12(1), pp. 21-34.
- McGregor, S.C. (2020) '"Taking the temperature of the room"', *Public Opinion Quarterly*, 84(S1).
- Newman, M.E.J. (2001) 'Scientific collaboration networks. II. Shortest paths, weighted networks, and centrality',
  *Physical Review E*, 64(1), 016132.
- EDUC 7847 course materials (two-mode networks and projections; centrality; key actor analysis).
- **[add: literature on Reddit migration and community formation from `ai-backlash-literature-notes.md`]**
