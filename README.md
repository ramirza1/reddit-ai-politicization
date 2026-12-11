# AI politicization on Reddit: analysis

How discussion of AI spreads across Reddit communities, and whether it becomes drawn into political
alignments (the "oil spill" model of polarization). This repo holds the **analysis**. The data is
downloaded and converted to Parquet by the separate
[`reddit-data-pipeline`](https://github.com/ramirza1/reddit-data-pipeline) repo; this one only reads it.

**No Reddit data is stored in Git.** Data lives on the external drive and in a local working folder.

**149 or 150 communities.** The data cover 150 subreddits, November 2021 to October 2026.
- **Text analyses (the topic paper): 149.** r/mentalhealth is left out of every text analysis, sample and figure: its
  rules ban posts about AI and chatbots, so its near-zero AI share reflects moderation. Mention it once, in methods.
- **Network analyses (the networks paper): 150.** Users' activity in r/mentalhealth counts when finding where else
  they take part (their home communities), because it is an active community (about 17k active users a month).

## Layout

```
config/
  subreddits.csv       the subreddits, with categories, selection notes and series starts
  keywords.csv         AI keyword dictionary with matching rules
  issues.csv           keyword issues (v3), each mapped to the LLM topics
  codebook_v1/v2.csv, llm_schema_*.json, llm_models.csv, full_run.yaml
                       the LLM codebook, output schemas, candidate models and the full run's settings
  allocation_full_run_20261206.csv
                       the frozen sample allocation behind the full run (17 writes new ones to outputs/sampling/)
  paths.example.yaml   copy to paths.yaml (not in Git) and edit for this computer
docs/
  data_plan.md, subreddit_selection.md, methods_topic_paper.md, methods_networks_paper.md, methods_topic_model.md
  llm/                 coding prompts (v1, v2, no-reasoning), codebook revisions, model selection table, COMM 5500 log
  API_Keys.example.txt copy to docs/API_Keys.txt for the LLM scripts (Git ignores the copy)
scripts/               analysis scripts, numbered in run order (scripts/README.md)
tests/                 tests on fake data
deprecated_scripts/    superseded versions, kept for reference
outputs/               figures and tables (not in Git)
```

## Setup (Windows, PowerShell)

```
cd "C:\Users\rmirza\Documents\OneDrive\Documents\Work, Research, Articles and Blog Posts\PhD"
git clone https://github.com/ramirza1/reddit-ai-politicization.git
cd reddit-ai-politicization
python -m venv C:\Users\rmirza\venvs\reddit-ai       # venv lives outside OneDrive
C:\Users\rmirza\venvs\reddit-ai\Scripts\Activate.ps1
python -m pip install --upgrade pip
pip install -r requirements.txt
pip install torch                                     # CPU build (no NVIDIA GPU on this laptop)
pip install -r requirements-topics.txt                # topic modelling; install after torch
pip install -r requirements-benchmarks.txt            # only for 26_emotion_benchmarks.py
copy config\paths.example.yaml config\paths.yaml     # then edit paths.yaml
```

The repo is inside OneDrive, so the virtual environment is kept outside it
(`C:\Users\rmirza\venvs\reddit-ai`) to stop OneDrive syncing thousands of package files.
Activate it each session with `C:\Users\rmirza\venvs\reddit-ai\Scripts\Activate.ps1`.

Topic modelling needs extra, large packages (PyTorch): install them only when that stage starts,
with `pip install -r requirements-topics.txt`.

## Reviewing the lists

- **`config/subreddits.csv`**: set `include` to `yes`, `no` or `candidate`; adjust `category`; add `notes`.
  Pessianzadeh et al.'s post counts (Nov 2022 to Jun 2025) are included for scale.
- **`config/keywords.csv`**: each term has a regular-expression `pattern`, whether it is case-sensitive,
  and a `rule`: *counts alone*, *needs context word* (ambiguous names such as Claude or Gemini), or
  *separate measure* (data centres). Set `include` to `yes`, `no` or `review`.

Both open in Excel. Save as CSV (UTF-8) when done.

## Status

- 16 Nov 2026: repo created; lists drafted for review; data plan agreed in outline.
- 11 Dec 2026: the COMM 5500 class repo (`COMM_5500_Project-Analysis`, now an archive of the submitted paper) merged
  in: its scripts (as 09 and 19-27), configs, docs (`docs/llm/`), tests and outputs. Everything reads `work_root` and
  `outputs_root` here; nothing points to the class repo. Issue counts: `06_issue_counts.py` with the class version's
  rules; figures: `07_figures.R`.
