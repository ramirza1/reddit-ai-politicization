"""Which issues the AI talk is about: for every AI-matched post and comment, which issues from
config/issues.csv it also mentions (jobs, art and copyright, deepfakes, data centres and energy,
politicians, using AI as a tool, ...). Counts per subreddit and month, plus a sample to check by hand.

    python scripts/06_issue_counts.py                                  # every subreddit, whole AI communities
    python scripts/06_issue_counts.py --subreddits antiai Conservative # small test first
    python scripts/06_issue_counts.py --scope keywords                 # keyword matches only (the November runs)

Reads the AI working set from 05_ai_texts.py (laptop), so it needs no drive and takes minutes. Edit
config/issues.csv and run again to refine the issues: each run keeps its own folder.

Which texts (--scope):
  whole (default)  in an AI community extracted whole by 05_ai_texts.py --whole-communities, every post and
                   comment: the community is about AI by its own definition. Elsewhere, the keyword matches.
  keywords         keyword matches everywhere (the AI filter's `ai` flag), as before Dec 2026.
The scope used for each subreddit is a column in every output. This is the rule of the COMM 5500 paper's counts
(made by the R version, now deprecated_scripts/issue_counts_comm5500.R; this script gives the same counts).

An issue is mentioned when any of its terms appears in the same post or comment. One post or comment can
mention several issues (never sum the issue rows); "(no category)" counts texts that mention none, and
"(all texts)" gives the total for shares. (Runs before 11 Dec 2026 called these "(no issue)" and
"(all AI matches)"; 07_figures.R reads both.)

Output, one folder per run, never overwritten:
  <work_root>/issue_counts/runs/<YYYYMMDD_HHMMSS>/, a copy in <work_root>/issue_counts/latest/,
  both also copied to <repo>/outputs/issue_counts/ (OneDrive, outside Git):
  issue_monthly.csv   subreddit, category, scope, month, issue, posts, comments
  issue_sample.csv    random AI matches per issue (text centred on the issue term), with blank
                      `relevant` and `notes` columns to fill in by hand
  issues.csv          the issue list used; run_info.json: time, command, code version, inputs, scope by subreddit
  item_flags/         (run folder only) one Parquet per subreddit and kind: id, month, one True/False column per
                      issue, for comparing the keyword categories with the LLM topics text by text
"""
from __future__ import annotations

import argparse
import json
import re
import shutil
import subprocess
import sys
from collections import defaultdict
from datetime import datetime
from pathlib import Path

import numpy as np
import pandas as pd
import pyarrow as pa
import pyarrow.compute as pc
import pyarrow.parquet as pq

from common import CONFIG, REPO, load_bot_ids, load_paths, load_subreddits, match, norm_sub, read_csv_rows

TOTAL, NONE = "(all texts)", "(no category)"
WHOLE_CATEGORY = "AI communities"
SNIPPET = 600


def load_issues(path: Path) -> dict[str, str]:
    """issue -> one regex (its terms joined, each with its own case setting)."""
    parts: dict[str, list[str]] = defaultdict(list)
    for r in read_csv_rows(path):
        if r.get("include", "").lower() != "yes" or not r.get("pattern"):
            continue
        pat = r["pattern"] if r.get("case_sensitive", "").lower().startswith("yes") else f"(?i:{r['pattern']})"
        parts[r["issue"]].append(f"(?:{pat})")
    return {issue: "|".join(p) for issue, p in parts.items()}


def scope_of(texts: Path, key: str, category: str, scope_arg: str) -> str:
    """Whole AI community (05 --whole-communities) or keyword matches only, for one subreddit."""
    if scope_arg != "whole" or category != WHOLE_CATEGORY:
        return "keywords"
    info = texts / f"{key}.json"
    try:
        return "whole" if json.loads(info.read_text()).get("scope") == "whole" else "keywords"
    except (OSError, ValueError):
        return "keywords"


def snippet(text: str, finder: re.Pattern) -> str:
    if len(text) <= SNIPPET:
        return text
    m = finder.search(text)
    if not m:
        return text[:SNIPPET]
    start = max(0, min(m.start() - SNIPPET // 2, len(text) - SNIPPET))
    return ("..." if start else "") + text[start:start + SNIPPET] + ("..." if start + SNIPPET < len(text) else "")


def git_version() -> str:
    try:
        r = subprocess.run(["git", "-C", str(REPO), "describe", "--always", "--dirty"],
                           capture_output=True, text=True, timeout=10)
        return r.stdout.strip() or "unknown"
    except (OSError, subprocess.SubprocessError):
        return "unknown"


def main() -> None:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--issues", type=Path, help="default: config/issues.csv")
    ap.add_argument("--scope", choices=["whole", "keywords"], default="whole",
                    help="whole (default): every text of AI communities extracted whole; keywords: matches only")
    ap.add_argument("--subreddits", nargs="+", help="only these subreddits (default: every included one)")
    ap.add_argument("--sample", type=int, default=15, help="hand-check rows per issue (default 15)")
    ap.add_argument("--seed", type=int, default=20261118)
    ap.add_argument("--config")
    args = ap.parse_args()

    started = datetime.now()
    cfg = load_paths(args.config)
    texts = cfg["work_root"] / "ai_texts"
    issues_path = args.issues or CONFIG / "issues.csv"
    issues = load_issues(issues_path)
    finders = {i: re.compile(p) for i, p in issues.items()}
    print(f"{len(issues)} issues from {issues_path}")
    rng = np.random.default_rng(args.seed)
    skip = load_bot_ids(cfg["work_root"])
    print(f"Skipping {len(skip):,} bot or template texts (01b_bot_texts.py)" if skip else
          "No bot list found (run 01b_bot_texts.py to leave bot texts out)")

    root = cfg["work_root"] / "issue_counts"
    run_id = started.strftime("%Y%m%d_%H%M%S")
    run_dir, n = root / "runs" / run_id, 2
    while run_dir.exists():
        run_dir, n = root / "runs" / f"{run_id}_{n}", n + 1
    (run_dir / "item_flags").mkdir(parents=True)

    counts = []                      # rows: subreddit, category, scope, month, issue, col, n
    pool: dict[str, list[dict]] = defaultdict(list)
    scopes: dict[str, str] = {}
    texts_read = 0
    for row in load_subreddits(only=args.subreddits):
        sub, s, cat = row["subreddit"], norm_sub(row["subreddit"]), row.get("category", "")
        scope = scope_of(texts, s, cat, args.scope)
        for kind, col in (("submissions", "posts"), ("comments", "comments")):
            f = texts / f"{s}_{kind}.parquet"
            if not f.exists():
                continue
            t = pq.read_table(f, columns=["id", "month", "ai", "text"])
            if scope == "keywords":
                t = t.filter(t["ai"])
            if skip:               # bot and template texts found by 01b_bot_texts.py
                t = t.filter(pc.invert(pc.is_in(t["id"], value_set=pa.array(list(skip), type=pa.string()))))
            if len(t) == 0:
                continue
            scopes[sub] = scope
            texts_read += len(t)
            text = t["text"].combine_chunks()
            mon = t["month"].to_numpy(zero_copy_only=False)
            any_issue = np.zeros(len(t), dtype=bool)
            df = pd.DataFrame({"month": mon})
            flags = {}
            for m, n in df.groupby("month").size().items():
                counts.append((sub, cat, scope, m, TOTAL, col, int(n)))
            for issue, pat in issues.items():
                hit = match(text, pat)
                flags[issue] = hit
                any_issue |= hit
                for m, n in df[hit].groupby("month").size().items():
                    counts.append((sub, cat, scope, m, issue, col, int(n)))
                idx = np.flatnonzero(hit)
                if len(idx):
                    take = rng.choice(idx, min(len(idx), args.sample), replace=False)
                    ids = t["id"].to_numpy(zero_copy_only=False)
                    for i in take:
                        pool[issue].append({"subreddit": sub, "category": cat, "scope": scope, "kind": kind, "id": ids[i],
                                            "issue": issue, "month": mon[i],
                                            "text": snippet(text[int(i)].as_py() or "", finders[issue])})
            for m, n in df[~any_issue].groupby("month").size().items():
                counts.append((sub, cat, scope, m, NONE, col, int(n)))
            pd.DataFrame({"id": t["id"].to_numpy(zero_copy_only=False), "month": mon, **flags}).to_parquet(
                run_dir / "item_flags" / f"{s}_{kind}.parquet", index=False)
        print(f"r/{sub} ({scopes.get(sub, scope)})", end="  ", flush=True)
    print()
    if not counts:
        raise SystemExit(f"No texts found in {texts} for the subreddits listed")

    d = pd.DataFrame(counts, columns=["subreddit", "category", "scope", "month", "issue", "col", "n"])
    monthly = d.pivot_table(index=["subreddit", "category", "scope", "month", "issue"], columns="col", values="n",
                            aggfunc="sum", fill_value=0).reset_index()
    for c in ("posts", "comments"):
        if c not in monthly:
            monthly[c] = 0
    monthly.columns.name = None
    monthly = monthly[["subreddit", "category", "scope", "month", "issue", "posts", "comments"]].sort_values(
        ["category", "subreddit", "month", "issue"])
    sample = []
    for issue, rows in pool.items():
        pick = rng.permutation(len(rows))[: args.sample]
        sample += [rows[i] for i in pick]
    sample = pd.DataFrame(sample, columns=["subreddit", "category", "scope", "kind", "id", "issue", "month", "text"])
    sample = sample.sort_values(["issue", "category", "subreddit"]).assign(relevant="", notes="")

    monthly.to_csv(run_dir / "issue_monthly.csv", index=False, encoding="utf-8")
    sample.to_csv(run_dir / "issue_sample.csv", index=False, encoding="utf-8-sig")
    shutil.copy2(issues_path, run_dir / "issues.csv")
    (run_dir / "run_info.json").write_text(json.dumps({
        "run_id": run_dir.name, "started": started.isoformat(timespec="seconds"),
        "finished": datetime.now().isoformat(timespec="seconds"), "command": sys.argv,
        "code_version": git_version(), "scope": args.scope, "texts_folder": str(texts),
        "issues_file": str(issues_path), "issues": list(issues), "texts_read": texts_read, "rows": len(monthly),
        "sample_rows": len(sample), "bot_texts_skipped": len(skip), "scope_by_subreddit": scopes}, indent=2))
    shared = cfg.get("outputs_root", REPO / "outputs") / "issue_counts"
    for dest in (root / "latest", shared / "runs" / run_dir.name, shared / "latest"):
        dest.mkdir(parents=True, exist_ok=True)
        for f in run_dir.iterdir():
            if f.is_dir():                     # item_flags/ stays in the run folder only
                continue
            try:
                shutil.copy2(f, dest / f.name)
            except PermissionError:
                print(f"  {dest / f.name} is open (Excel?); not updated")
    print(f"{texts_read:,} texts; {len(monthly):,} rows, {len(sample)} sample rows -> {run_dir} "
          f"(tables copied to {root / 'latest'} and {shared})")


if __name__ == "__main__":
    main()
