# Scripts

R scripts: open `reddit-ai-politicization.Rproj` in RStudio (or the repo folder in VS Code), then `source("scripts/07_figures.R")`.

Run from the repo folder with the venv active (`C:\Users\rmirza\venvs\reddit-ai\Scripts\Activate.ps1`).
Inputs and settings: `config/paths.yaml`, `config/subreddits.csv` (include = yes), `config/keywords.csv`
(include = yes). Tests: `python tests/run_tests.py` (fake data; no drive needed).

Start small: run each script on one or two subreddits and one year first, check the output, then run
everything.

Methods for the papers, one section per script (what it does, the choices and why, checks, where the numbers
come from): `docs/methods_topic_paper.md` (COMM 5500 topic paper: 01, 01b, 04, 05, 06, 07, 09, LDA, TopicGPT)
and `docs/methods_networks_paper.md` (public opinion paper: 02, 03, 08, 10). Update the section when a script's
rules change.

| Script | Status | What it makes |
|---|---|---|
| `01_ai_filter.py` | ready | AI flags for every post and comment (thread and comment level; data centres separate; bot accounts left out and counted separately; `series_start` honoured); `monthly_counts.csv` (posts, comments, authors, AI counts per subreddit-month, with categories: for Tableau or R); precision and recall samples for hand checking |
| `01b_bot_texts.py` | ready | Finds bot and moderator texts among the AI matches (AutoModerator wording; long texts repeated 25+ times in a subreddit) in the AI working set, writes their ids and `monthly_counts_adjusted.csv` (bot AI matches taken out). 04, 06, 09 and 07_figures.R use these automatically. Laptop only, minutes. Check `bot_templates.csv` |
| `04_term_counts.py` | ready | Counts of each keyword, and of each kind of keyword (general, technique, product, company/person, harm/issue, slang, data centres), per subreddit and month, from the filter's flag files; each AI match also gets one primary kind, the most specific it matched. Laptop only, minutes |
| `05_ai_texts.py` | ready | The AI working set: text of every AI-matched or data-centre post and comment (about 12M), on the laptop outside OneDrive, no usernames. Needs the drive once (a couple of hours); later steps don't |
| `06_issue_counts.py` | ready | Which issues AI matches also mention (config/issues.csv: jobs, art and copyright, slop, deepfakes, data centres and energy, education, mental health, safety, regulation, politicians, military and China, economy and bubble, privacy, health, using AI as a tool), per subreddit and month, plus a hand-check sample. Minutes; edit the list and rerun |
| `07_figures.R` | ready | Memo figures (F1 dataset bubbles; F2 comments by type; F3a/b AI share of posts and comments; F4 AI in non-AI threads; F5a-e data centers by type, local and political subreddits over time and in 2026; F6a-d AI subreddits' active users and r/antiai vs r/ChatGPT members, visitors, active users; F7 issues by type and period, as a panel and one per group) as PNG and PDF with the data behind each, from `outputs/ai_filter/latest/monthly_counts.csv` and `outputs/issue_counts/latest/issue_monthly.csv`. `Rscript scripts/07_figures.R`; seconds. Packages: ggplot2, dplyr, tidyr, readr, scales, yaml |
| `09_topics.py` | ready (test first) | Topic discovery on AI-matched texts (embeddings, UMAP, k-means with a k sweep, c-TF-IDF labels; HDBSCAN check) for the 12 study subreddits: one pooled model and one per subreddit, k up to 15, full outputs (word clouds per topic) for two k, from the discovery half only. Topics, examples to read, shares by subreddit and period (and by issue / no issue), draft codebook. Each kind of run has its own `latest/<label>/` (e.g. `pooled`, `antiai_per_subreddit`). Needs `pip install -r requirements-topics.txt` (stops if simplemma or wordcloud is missing); laptop only. Methods: `docs/methods_topic_model.md` |
| `09b_preview_wordclouds.py` | ready | Rough preview of word clouds from a finished topic run's `topic_terms_top25.csv`, with the current lemmas and stopwords (no texts, no rerun; weights not recomputed). `python scripts/09b_preview_wordclouds.py <run folder>/pooled`; seconds |
| `02_user_activity.py` | ready | Pseudonymous user tables (keyed hash; key made once with `--create-key` in `private_root` on the drive, never overwritten): user x subreddit x month counts (posts, comments, AI-matched, in AI threads, as moderator) for every subreddit; user x thread and thread tables (with flair) for `--thread-subs` (default r/antiai, r/technology, r/accelerate); every crosspost with its parent's subreddit. Uses 01's flags and row rules, checks its totals against 01's monthly counts. Laptop only (`work_root/users/`), no usernames written; roughly 30-60 minutes for all subreddits, resumable |
| `03_networks.py` | ready (test first) | From 02's tables: activity tiers per user, subreddit and quarter (one-off 1 item, occasional 2-4, regular 5+ in 2+ of the quarter's months; also on AI-matched items); subreddit overlap per quarter (shared users, Jaccard; all, regulars, AI-matched); breadth per user and quarter (subreddits and community types, spread); thread co-participation edges among regulars in r/antiai, r/technology, r/accelerate (fractional weights 1/(n-1) with n = all commenters; threads with more than 500 regulars left out of the projection; pairs sharing 2+ threads). Pseudonymous files in `work_root/networks/`; aggregates (`tiers_summary`, `subreddit_overlap`, `breadth_summary`, `coparticipation_summary`) in `outputs/networks/`. Settings: `--regular`, `--min-months`, `--max-thread-regulars`, `--min-shared` |
| `08_migration.py` | ready (test first) | Aggregates only, cells under 10 users blanked: concentration (top 1%/10% shares, Gini) by month; feed signatures (newcomer, drive-by, top-1%-thread shares); monthly cohorts of newcomers with retention and becoming regular; where cohorts were active in the 6 months before (by community type and subreddit); tier transitions; concurrent participation by forum tier (all and AI-matched); regulars elsewhere who are one-off or occasional in the forum (carried in), with their threads' flairs and top-thread share; crossposts in and out. `outputs/migration/`. Run 03 on all subreddits first. Also: grouped versions (politics combined), participation distribution, regulars' first tier, top threads and flairs by tier |
| `10_key_actors.R` | ready (test first) | Run after 12 for the home-community sociogram. Per forum and quarter, on 03's co-participation networks: largest component (cut to the 3,000 most active regulars if bigger, `--max-nodes`), degree, strength, betweenness, eigenvector; key actor analysis as in EDUC 7847 (eigenvector on betweenness, residuals: brokers vs more central than predicted); moderators flagged. `key_actors_summary.csv`, anonymized `key_actor_profiles.csv` (no IDs, counts to 2 significant figures) and one figure per forum in `outputs/networks/`. Needs igraph, ggplot2, yaml |
| `11_network_figures.R` | ready | Figures for the public opinion paper from 03's and 08's aggregate tables (no IDs), version 2: one figure per forum where it helps, each forum starting at its first quarter with 100+ users, tier definitions on every figure, politics combined, quarterly axes. Structure (N1 tiers of users and comments, N2 users by tier, N3/N3b overlap and overlap over time, N4 methods note, P1 participation distribution); newcomers (M1 origins, M2a back within 3 months, M2b become regulars, M3a new commenters, M3b single-item commenters, M3c popular threads by tier, M9 how today's regulars started); where else (M4 overview and then-vs-now, M4b lift, M5/M5b over time, M6 regulars dropping in, M7 flairs by tier); M8a/M8b concentration with comparison subreddits; M10 crossposts in. `outputs/figures/networks/<run id>/` |
| `12_mixing.py` | ready (test first) | Who meets whom in each forum's threads, by home community (the community type where a user is most active outside the forum that quarter; AskReddit only if it is their only other community; politics types combined). All commenters are nodes; ties = commenting in the same threads (1/(n-1) per thread). Aggregates in `outputs/mixing/`: mixing matrix (observed vs expected), assortativity, home composition by tier, E-I index by community and tier, broker profiles (no IDs), thread mix by flair. Pseudonymous sociogram samples and regulars' home communities in `work_root/networks/mixing/`. Run after 03 (all subreddits) and before 10 |
| `13_mixing_figures.R` | ready | Figures from 12: home composition (X1), mixing heatmap (X2), assortativity over time (X3), ties reaching other communities vs expected (X4), thread mix by flair (X5), sociograms of a random sample coloured by home community, first and latest quarter (X6). `outputs/figures/mixing/<run id>/` |

Outputs go to `<work_root>/<script>/` on the laptop (outside OneDrive; set in `config/paths.yaml`).
Back them up to the drive now and then:
`robocopy "<work_root>" "E:\RedditArchive\ai_politicization_backup" /E /R:2 /W:5`

## Small test first

```powershell
python scripts\01_ai_filter.py --subreddits antiai Conservative technology --years 2023
```

Each run writes its tables to `<work_root>/ai_filter/runs/<date_time>/` (never overwritten), with a copy
in `latest/` for Tableau. Open `precision_sample.csv` and mark `relevant` for each row: `stratum` says
whether a row is from the main sample (per category) or a check of one new term or lower-case "ai".
`--sample 10` keeps the hand-check short. `--years` gives partial counts; a later run without it rebuilds
those subreddits automatically, as it does any subreddit built with an older version of `keywords.csv`.
