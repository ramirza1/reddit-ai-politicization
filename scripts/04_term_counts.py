"""What the AI matches are about: counts of each keyword, and of each kind of keyword, per subreddit
and month. A first look at topics before topic modelling.

    python scripts/04_term_counts.py

Reads the flag files from 01_ai_filter.py (<work_root>/ai_filter/flags/), so it needs no drive and
runs in minutes. Counts only: no text, no user IDs.

Kinds come from the `kind` column of the keyword list used for the flags (the copy saved with the
latest filter run): general (AI, artificial intelligence...), technique (machine learning, LLMs...),
model/product (ChatGPT, Claude...), company/person (OpenAI, Sam Altman...), harm/issue (deepfakes,
AI art, AI slop), slang (clanker, prompter, aibros...), infrastructure (data centres).

Each AI-matched post or comment also gets one **primary kind**: the most specific kind among the
terms it matched, in the order company/person > model/product > harm/issue > slang > technique >
general. So a comment matching "AI" and "Sam Altman" counts as company/person, and only comments
matching nothing but general terms count as general. Data centres are left out of the primary kind
(they are a separate measure, flagged whether or not AI is mentioned).

Output, one folder per run, never overwritten, as for the filter:
  <work_root>/term_counts/runs/<YYYYMMDD_HHMMSS>/, with a copy in <work_root>/term_counts/latest/,
  both also copied to <repo>/outputs/term_counts/ (OneDrive, outside Git):
  term_monthly.csv          subreddit, category, month, term, kind, posts, comments
                            (posts or comments matching the term; one item can match several terms)
  primary_kind_monthly.csv  subreddit, category, month, primary_kind, posts, comments
                            (each AI-matched item counted once; adds up to the AI totals in
                            the filter's monthly_counts.csv)
  run_info.json             time, command, code version, which filter run's flags were counted
  keywords.csv              the keyword list (with kinds) used
"""
from __future__ import annotations

import argparse
import json
import shutil
import subprocess
import sys
from datetime import datetime
from pathlib import Path

import pandas as pd
import pyarrow.dataset as ds

from common import CONFIG, REPO, load_bot_ids, load_paths, load_subreddits, norm_sub, read_csv_rows

PRECEDENCE = ["company/person", "model/product", "harm/issue", "slang", "technique", "general"]


def git_version() -> str:
    try:
        r = subprocess.run(["git", "-C", str(REPO), "describe", "--always", "--dirty"],
                           capture_output=True, text=True, timeout=10)
        return r.stdout.strip() or "unknown"
    except (OSError, subprocess.SubprocessError):
        return "unknown"


def term_kinds(keywords_csv: Path) -> dict[str, str]:
    return {r["term"]: r.get("kind", "") for r in read_csv_rows(keywords_csv)}


def count_file(path: Path, kinds: dict[str, str], skip: list[str] | None = None) -> tuple[pd.DataFrame, pd.DataFrame]:
    """Term counts and primary-kind counts per month for one flag file."""
    # streamed with a filter, so only matched rows are held in memory (AskReddit has 261M comments)
    flt = ds.field("terms").is_valid()
    if skip:                       # bot and template texts found by 01b_bot_texts.py
        flt = flt & ~ds.field("id").isin(skip)
    t = ds.dataset(path, format="parquet").to_table(columns=["month", "ai", "terms"], filter=flt)
    if len(t) == 0:
        return pd.DataFrame(), pd.DataFrame()
    df = t.to_pandas()
    df = df[df["terms"] != ""]
    df["item"] = range(len(df))
    long = df.assign(term=df["terms"].str.split("|")).explode("term")
    long["kind"] = long["term"].map(kinds).fillna("unknown")
    terms = long.groupby(["month", "term", "kind"]).size().rename("n").reset_index()

    ai_items = long[long["ai"] & ~long["kind"].isin(["infrastructure"])]
    rank = {k: i for i, k in enumerate(PRECEDENCE)}
    ai_items = ai_items.assign(r=ai_items["kind"].map(rank).fillna(len(PRECEDENCE)))
    primary = ai_items.sort_values("r").drop_duplicates("item")
    primary = primary.assign(primary_kind=primary["kind"])
    prim = primary.groupby(["month", "primary_kind"]).size().rename("n").reset_index()
    return terms, prim


def main() -> None:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--config")
    ap.add_argument("--flags", type=Path, help="default: <work_root>/ai_filter/flags")
    ap.add_argument("--keywords", type=Path,
                    help="default: the keywords.csv saved with the latest filter run, else config/keywords.csv")
    args = ap.parse_args()

    started = datetime.now()
    cfg = load_paths(args.config)
    base = cfg["work_root"] / "ai_filter"
    flags = args.flags or base / "flags"
    kw = args.keywords or (base / "latest" / "keywords.csv")
    if not kw.exists():
        kw = CONFIG / "keywords.csv"
    kinds = term_kinds(kw)
    print(f"Keyword kinds from {kw}")

    skip = sorted(load_bot_ids(cfg["work_root"]))
    print(f"Skipping {len(skip):,} bot or template texts (01b_bot_texts.py)" if skip else
          "No bot list found (run 01b_bot_texts.py to leave bot texts out)")
    term_parts, prim_parts = [], []
    subs = load_subreddits()
    for k, row in enumerate(subs, 1):
        sub, s = row["subreddit"], norm_sub(row["subreddit"])
        for kind, col in (("submissions", "posts"), ("comments", "comments")):
            f = flags / f"{s}_{kind}.parquet"
            if not f.exists():
                continue
            terms, prim = count_file(f, kinds, skip)
            for part, out in ((terms, term_parts), (prim, prim_parts)):
                if len(part):
                    out.append(part.assign(subreddit=sub, category=row.get("category", ""), col=col))
        print(f"[{k}/{len(subs)}] r/{sub}")

    def widen(parts: list[pd.DataFrame], keys: list[str]) -> pd.DataFrame:
        if not parts:
            return pd.DataFrame(columns=["subreddit", "category", "month", *keys, "posts", "comments"])
        d = pd.concat(parts, ignore_index=True)
        w = d.pivot_table(index=["subreddit", "category", "month", *keys], columns="col", values="n",
                          aggfunc="sum", fill_value=0).reset_index()
        for c in ("posts", "comments"):
            if c not in w:
                w[c] = 0
        w.columns.name = None
        return w[["subreddit", "category", "month", *keys, "posts", "comments"]].sort_values(
            ["category", "subreddit", "month", *keys])

    root = cfg["work_root"] / "term_counts"
    run_id = started.strftime("%Y%m%d_%H%M%S")
    run_dir, n = root / "runs" / run_id, 2
    while run_dir.exists():
        run_dir, n = root / "runs" / f"{run_id}_{n}", n + 1
    run_dir.mkdir(parents=True)
    terms = widen(term_parts, ["term", "kind"])
    prim = widen(prim_parts, ["primary_kind"])
    terms.to_csv(run_dir / "term_monthly.csv", index=False, encoding="utf-8")
    prim.to_csv(run_dir / "primary_kind_monthly.csv", index=False, encoding="utf-8")
    shutil.copy2(kw, run_dir / "keywords.csv")
    filter_run = {}
    try:
        filter_run = json.loads((base / "latest" / "run_info.json").read_text())
    except (OSError, json.JSONDecodeError):
        pass
    (run_dir / "run_info.json").write_text(json.dumps({
        "run_id": run_dir.name, "started": started.isoformat(timespec="seconds"),
        "finished": datetime.now().isoformat(timespec="seconds"), "command": sys.argv,
        "code_version": git_version(), "flags_folder": str(flags), "keywords_file": str(kw),
        "filter_run_id": filter_run.get("run_id"), "filter_dictionary": filter_run.get("dictionary"),
        "term_rows": len(terms), "primary_kind_rows": len(prim)}, indent=2))
    shared = cfg.get("outputs_root", REPO / "outputs") / "term_counts"
    for dest in (root / "latest", shared / "runs" / run_dir.name, shared / "latest"):
        dest.mkdir(parents=True, exist_ok=True)
        for f in run_dir.iterdir():
            try:
                shutil.copy2(f, dest / f.name)
            except PermissionError:
                print(f"  {dest / f.name} is open (Excel?); not updated")
    print(f"\n{len(terms):,} term rows, {len(prim):,} primary-kind rows -> {run_dir} "
          f"(copied to {root / 'latest'} and {shared})")


if __name__ == "__main__":
    main()
