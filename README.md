# AI politicization on Reddit: analysis

How discussion of AI spreads across Reddit communities, and whether it becomes drawn into political
alignments (the "oil spill" model of polarization). This repo holds the **analysis**. The data is
downloaded and converted to Parquet by the separate
[`reddit-data-pipeline`](https://github.com/ramirza1/reddit-data-pipeline) repo; this one only reads it.

**No Reddit data is stored in Git.** Data lives on the external drive and in a local working folder.

## Layout

```
config/
  subreddits.csv       the 46 study subreddits + 33 candidates from Pessianzadeh et al. (2026), for review
  keywords.csv         AI keyword dictionary with matching rules, for review
  paths.example.yaml   copy to paths.yaml (not in Git) and edit for this computer
docs/
  data_plan.md         stages, data rules, storage, open decisions
scripts/               analysis scripts (added once the lists above are signed off)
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
