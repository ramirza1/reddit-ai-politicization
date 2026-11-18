"""The AI working set: the text of every AI-matched (or data-centre) post and comment, in one place
on the laptop, so issue tagging, topic modelling and sentiment can run without the drive.

    python scripts/05_ai_texts.py --subreddits antiai Conservative     # small test first
    python scripts/05_ai_texts.py                                      # everything (needs the drive)

Reads the flag files from 01_ai_filter.py (laptop) to know which posts and comments matched, then
the Parquet on the drive for their text. Only matched rows are kept: about 12 million posts and
comments rather than 490 million.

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

from common import load_paths, load_subreddits, norm_sub, parquet_files, read_columns

COLS = {
    "submissions": ["id", "created_utc", "score", "num_comments", "title", "selftext"],
    "comments": ["id", "created_utc", "score", "link_id", "parent_id", "body"],
}


def matched_flags(path: Path) -> pd.DataFrame:
    t = pq.read_table(path, columns=["id", "month", "ai", "data_centre", "in_ai_thread", "terms"])
    t = t.filter(pc.or_(t["ai"], t["data_centre"]))
    return t.to_pandas()


def extract(sub: str, kind: str, flags: pd.DataFrame, derived: Path, dest: Path) -> int:
    ids = pa.array(flags["id"].tolist(), type=pa.string())
    tmp = dest.with_suffix(".partial")
    writer, n = None, 0
    for _, f in parquet_files(derived, sub, kind):
        t = read_columns(f, COLS[kind])
        t = t.filter(pc.is_in(t["id"], value_set=ids))
        if len(t) == 0:
            continue
        df = t.to_pandas()
        if kind == "submissions":
            df["text"] = df["title"].fillna("") + "\n" + df["selftext"].fillna("")
            df["link_id"], df["parent_id"] = None, None
        else:
            df["text"] = df["body"].fillna("")
            df["num_comments"] = None
        df = df.merge(flags, on="id", how="inner")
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
    return n


def main() -> None:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--subreddits", nargs="+", help="only these (default: every include = yes row)")
    ap.add_argument("--redo", action="store_true", help="extract again even if up to date")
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
        if not args.redo and info.get("filter_run_id") == built.get("run_id") and info.get("dictionary") == built.get("dictionary"):
            print("up to date; skipping")
            continue
        if not (derived / s).exists():
            print("no Parquet (is the drive connected?); skipping")
            continue
        t0, counts = time.time(), {}
        for kind in ("submissions", "comments"):
            fp = flags_dir / f"{s}_{kind}.parquet"
            if not fp.exists():
                continue
            counts[kind] = extract(sub, kind, matched_flags(fp), derived, out / f"{s}_{kind}.parquet")
        info_path.write_text(json.dumps({"subreddit": sub, "filter_run_id": built.get("run_id"),
                                         "dictionary": built.get("dictionary"), "rows": counts,
                                         "built": datetime.now().isoformat(timespec="seconds")}, indent=2))
        print(f"{counts.get('submissions', 0):,} posts, {counts.get('comments', 0):,} comments, "
              f"{(time.time() - t0) / 60:.1f} min")
    print(f"\nDone in {(time.time() - t_all) / 60:.1f} min. Texts in {out}")


if __name__ == "__main__":
    main()
