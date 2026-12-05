"""The AI working set: the text of every AI-matched (or data-centre) post and comment, in one place
on the laptop, so issue tagging, topic modelling and sentiment can run without the drive.

    python scripts/05_ai_texts.py --subreddits antiai Conservative     # small test first
    python scripts/05_ai_texts.py                                      # everything (needs the drive)
    python scripts/05_ai_texts.py --subreddits ChatGPT ClaudeAI antiai aiwars accelerate --whole-communities

--whole-communities: in an AI community (category "AI communities" in config/subreddits.csv) keep every post and
comment, not only the keyword matches: the whole community is about AI by its own definition, and the keywords miss
implicit references ("the model", "4o"), community jargon and short replies. The `ai` flag is kept on every row, so
the keyword-matched subset can always be taken again; 01b, 04 and 06 read only the matches, as before. 09 and 17
use the whole content by default (--scope). Once a subreddit is extracted whole it stays whole on later runs.

Reads the flag files from 01_ai_filter.py (laptop) to know which posts and comments matched, then
the Parquet on the drive for their text. Only matched rows are kept (unless --whole-communities): about 12 million
posts and comments rather than 490 million.

Output: <work_root>/ai_texts/<subreddit>_<kind>.parquet (laptop, outside OneDrive: it holds post
text) with id, subreddit, kind, month, created_utc, score, link_id, parent_id, num_comments, the
flags (ai, data_centre, in_ai_thread, terms) and text (title and body for posts). No usernames:
user IDs come later from the pseudonymized user table.

A subreddit is redone automatically when its flags were rebuilt by a newer filter run; otherwise it
is skipped, so an interrupted run can be restarted.
"""
from __future__ import annotations

import argparse
import json
import time
from datetime import datetime
from pathlib import Path

import pandas as pd
import pyarrow as pa
import pyarrow.compute as pc
import pyarrow.parquet as pq

from common import WHOLE_CATEGORY, load_paths, load_subreddits, norm_sub, parquet_files

COLS = {
    "submissions": ["id", "created_utc", "score", "num_comments", "title", "selftext"],
    "comments": ["id", "created_utc", "score", "link_id", "parent_id", "body"],
}


def matched_flags(path: Path, whole: bool = False) -> pa.Table:
    """The filter's flags: only the matched rows, or (whole) every row 01 kept."""
    t = pq.read_table(path, columns=["id", "month", "ai", "data_centre", "in_ai_thread", "terms"])
    if not whole:
        t = t.filter(pc.or_(t["ai"], t["data_centre"]))
    return t


def _batches(derived: Path, sub: str, kind: str, size: int = 500_000):
    """The raw Parquet in batches (whole communities can have millions of rows in one file)."""
    for _, f in parquet_files(derived, sub, kind):
        pf = pq.ParquetFile(f)
        have = set(pf.schema_arrow.names)
        for b in pf.iter_batches(columns=[c for c in COLS[kind] if c in have], batch_size=size):
            t = pa.Table.from_batches([b])
            for c in COLS[kind]:
                if c not in have:
                    t = t.append_column(c, pa.nulls(len(t)))
            yield t


def extract(sub: str, kind: str, flags: pa.Table, derived: Path, dest: Path, whole: bool = False) -> int:
    ids = None if whole else flags["id"].combine_chunks()
    tmp = dest.with_suffix(".partial")
    writer, n = None, 0
    for t in _batches(derived, sub, kind):
        if not whole:
            t = t.filter(pc.is_in(t["id"], value_set=ids))
        if len(t) == 0:
            continue
        # only this file's flags go to pandas, so memory stays small even for r/ChatGPT's comments
        fl = flags.filter(pc.is_in(flags["id"], value_set=t["id"].combine_chunks())).to_pandas()
        df = t.to_pandas()
        if kind == "submissions":
            df["text"] = df["title"].fillna("") + "\n" + df["selftext"].fillna("")
            df["link_id"], df["parent_id"] = None, None
        else:
            df["text"] = df["body"].fillna("")
            df["num_comments"] = None
        df = df.merge(fl, on="id", how="inner")       # rows 01 left out (its row rules) stay out
        out = pd.DataFrame({
            "id": df["id"], "subreddit": sub, "kind": kind, "month": df["month"], "created_utc": df["created_utc"],
            "score": df["score"], "link_id": df["link_id"], "parent_id": df["parent_id"],
            "num_comments": df["num_comments"], "ai": df["ai"], "data_centre": df["data_centre"],
            "in_ai_thread": df["in_ai_thread"], "terms": df["terms"], "text": df["text"],
        })
        table = pa.Table.from_pandas(out, preserve_index=False).cast(pa.schema([
            ("id", pa.string()), ("subreddit", pa.string()), ("kind", pa.string()), ("month", pa.string()),
            ("created_utc", pa.int64()), ("score", pa.int64()), ("link_id", pa.string()),
            ("parent_id", pa.string()), ("num_comments", pa.int64()), ("ai", pa.bool_()),
            ("data_centre", pa.bool_()), ("in_ai_thread", pa.bool_()), ("terms", pa.string()), ("text", pa.string()),
        ]))
        if writer is None:
            writer = pq.ParquetWriter(tmp, table.schema, compression="zstd")
        writer.write_table(table)
        n += len(table)
    if writer is not None:
        writer.close()
        tmp.replace(dest)
    else:                                             # no rows this time: no stale file from an earlier build
        dest.unlink(missing_ok=True)
    return n


def main() -> None:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--subreddits", nargs="+", help="only these (default: every include = yes row)")
    ap.add_argument("--redo", action="store_true", help="extract again even if up to date")
    ap.add_argument("--whole-communities", action="store_true",
                    help="AI communities: keep every post and comment, not only the keyword matches")
    ap.add_argument("--config")
    args = ap.parse_args()

    cfg = load_paths(args.config)
    derived, work = cfg["derived_root"], cfg["work_root"]
    flags_dir, built_dir = work / "ai_filter" / "flags", work / "ai_filter" / "monthly"
    out = work / "ai_texts"
    out.mkdir(parents=True, exist_ok=True)
    subs = load_subreddits(only=args.subreddits) if args.subreddits else load_subreddits()
    t_all = time.time()
    for k, row in enumerate(subs, 1):
        sub, s = row["subreddit"], norm_sub(row["subreddit"])
        print(f"[{k}/{len(subs)}] r/{sub}", end="  ", flush=True)
        try:
            built = json.loads((built_dir / f"{s}.json").read_text())
        except (OSError, json.JSONDecodeError):
            print("no filter results yet; skipping")
            continue
        if built.get("years") != "all":
            print("filter results cover test years only; run 01_ai_filter.py first; skipping")
            continue
        info_path = out / f"{s}.json"
        try:
            info = json.loads(info_path.read_text())
        except (OSError, json.JSONDecodeError):
            info = {}
        is_ai_community = row.get("category", "") == WHOLE_CATEGORY
        whole = is_ai_community and (args.whole_communities or info.get("scope") == "whole")   # whole stays whole
        scope = "whole" if whole else "keywords"
        if (not args.redo and info.get("filter_run_id") == built.get("run_id")
                and info.get("dictionary") == built.get("dictionary") and info.get("scope", "keywords") == scope):
            print("up to date; skipping")
            continue
        if args.whole_communities and not is_ai_community:
            print("(not an AI community: keyword matches only)", end="  ", flush=True)
        if not (derived / s).exists():
            print("no Parquet (is the drive connected?); skipping")
            continue
        t0, counts = time.time(), {}
        for kind in ("submissions", "comments"):
            fp = flags_dir / f"{s}_{kind}.parquet"
            if not fp.exists():                       # nothing kept by 01: no stale texts either
                (out / f"{s}_{kind}.parquet").unlink(missing_ok=True)
                continue
            counts[kind] = extract(sub, kind, matched_flags(fp, whole), derived, out / f"{s}_{kind}.parquet", whole)
        info_path.write_text(json.dumps({"subreddit": sub, "filter_run_id": built.get("run_id"),
                                         "dictionary": built.get("dictionary"), "scope": scope, "rows": counts,
                                         "built": datetime.now().isoformat(timespec="seconds")}, indent=2))
        print(f"{scope}: {counts.get('submissions', 0):,} posts, {counts.get('comments', 0):,} comments, "
              f"{(time.time() - t0) / 60:.1f} min")
    print(f"\nDone in {(time.time() - t_all) / 60:.1f} min. Texts in {out}")


if __name__ == "__main__":
    main()
