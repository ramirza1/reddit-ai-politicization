# Scripts

Run from the repo folder with the venv active (`C:\Users\rmirza\venvs\reddit-ai\Scripts\Activate.ps1`).
Inputs and settings: `config/paths.yaml`, `config/subreddits.csv` (include = yes), `config/keywords.csv`
(include = yes). Tests: `python tests/run_tests.py` (fake data; no drive needed).

Start small: run each script on one or two subreddits and one year first, check the output, then run
everything.

| Script | Status | What it makes |
|---|---|---|
| `01_ai_filter.py` | ready | AI flags for every post and comment (thread and comment level; data centres separate); `monthly_counts.csv` (posts, comments, authors, AI counts per subreddit-month, with categories: for Tableau or R); precision and recall samples for hand checking |
| `04_term_counts.py` | ready | Counts of each keyword, and of each kind of keyword (general, technique, product, company/person, harm/issue, slang, data centres), per subreddit and month, from the filter's flag files; each AI match also gets one primary kind, the most specific it matched. Laptop only, minutes |
| `02_user_activity.py` | next | Pseudonym key (on the drive only); anonymized item table (user ID, subreddit, time, score, thread, AI flags; no text); user x subreddit x month counts |
| `03_networks.py` | next | Edge lists: user-subreddit (weighted by comments) and subreddit-subreddit (shared users), per period; early AI cohort (active in AI communities Nov 2021 to Nov 2022) and where they post later |
| `04_ai_working_set.py` | later | Text of AI threads and AI-matched comments, pseudonymized, for topic modelling |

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
