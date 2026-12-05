"""How many AI-matched posts and comments to send for LLM classification, cell by cell (Paper 1, Analyses 2-3).

    python scripts/17_sample_allocation.py                              # study set + r/accelerate, caps 400 and 1,000
    python scripts/17_sample_allocation.py --take-all 1000              # take whole every cell up to the cap
    python scripts/17_sample_allocation.py --subreddits antiai jobs     # small test first
    python scripts/17_sample_allocation.py --set all                    # every included subreddit (150)

Counts only: it streams the AI working set (05_ai_texts.py) in chunks, reading the month, the AI flag and the word
count of each text (computed in C++, the text is never held), so it takes a minute or two and little memory.
The population follows 09_topics.py's rules as closely as counting allows: AI-matched posts and comments,
Nov 2021 to Oct 2026, bot and template texts left out (01b's list and the bot-text pattern), at least --min-words
words (09's default, 20; counted on the raw text, so a little more generous than 09's count after cleaning).
Exact duplicates are not removed (09 drops them), so N runs slightly above 09's. Default subreddits: 09's study set
plus the forums of the networks paper (r/accelerate is not in the study set). --set all: every subreddit with
include = yes in config/subreddits.csv, except --exclude (default r/mentalhealth, whose rules ban AI talk, as on
the dashboard).

Cells: subreddit x period x kind (posts and comments apart). Periods are 09's years: the year before ChatGPT
(Nov 2021-Nov 2022), Dec 2022-2023, 2024, 2025, 2026 (Jan-Oct). The --quarter-forums (default r/antiai,
r/accelerate, r/technology) are cut by quarter instead, for Paper 2; quarters nest in years, so the weights give
yearly figures too.

Items per cell, for each cap c (default 400, about +/-5 points for a share; 1,000, about +/-3):
    cells of up to T = min(--take-all, c) items are taken whole (no sampling error);
    larger cells get the finite-population sample size for c, n = c * N / (N + c - 1), at least T, at most c.
With --take-all at the cap the rule is simply n = min(N, c); a lower --take-all (default 200) lets mid-sized cells
use the finite-population correction, which needs fewer items for the same precision.

Outputs (counts only, no ids or text; <outputs_root>/sampling/):
    allocation.csv          one row per cell: N, mean words, and for each cap the items (n_c), whether the cell is
                            taken whole, the weight N/n, and the 95% margin of error for a 50% share (0 if whole)
    allocation_summary.csv  for each cap: items and cells by subreddit and kind, and in total, with a rough count
                            of text tokens (words x 1.33) to price the run
    run_info.json           settings and the population counts at each step
Drawing the sample itself (ids, with a fixed seed) is a later step, once a cap is chosen.
"""
from __future__ import annotations

import argparse
import importlib
import json
import math
import sys
from datetime import datetime
from pathlib import Path

import pandas as pd
import pyarrow as pa
import pyarrow.compute as pc
import pyarrow.parquet as pq
from tqdm import tqdm

sys.path.insert(0, str(Path(__file__).resolve().parent))
from common import BOT_TEXT_RE, REPO, load_bot_ids, load_paths, load_subreddits, norm_sub  # noqa: E402

TOKENS_PER_WORD = 1.33          # rough, English text; only for pricing
SMALL_CELL = 100                # flagged: too few items to say much about that cell on its own


def quarter_of(month: pd.Series) -> pd.Series:
    y = month.str[:4]
    q = (month.str[5:7].astype(int) - 1) // 3 + 1
    return y + "Q" + q.astype(str)


def count_file(path: Path, bot_ids: pa.Array | None, min_words: int, stats: dict) -> pd.DataFrame:
    """Month and word count of each eligible AI-matched item in one working-set file, read in chunks."""
    pf = pq.ParquetFile(path)
    cols = [c for c in ("id", "month", "ai", "text") if c in pf.schema_arrow.names]
    out = []
    for b in pf.iter_batches(columns=cols, batch_size=200_000):
        t = pa.Table.from_batches([b])
        t = t.filter(pc.fill_null(t["ai"], False))
        stats["ai_matches"] += len(t)
        if bot_ids is not None and len(t):
            t = t.filter(pc.invert(pc.is_in(t["id"], value_set=bot_ids)))
        if "text" in t.column_names and len(t):
            txt = t["text"]
            bot = pc.fill_null(pc.match_substring_regex(txt, BOT_TEXT_RE.pattern), False)
            words = pc.fill_null(pc.list_value_length(pc.utf8_split_whitespace(txt)), 0)
            n0 = len(t)
            t = t.append_column("words", words).filter(pc.invert(bot))
            stats["bot_texts_dropped"] += n0 - len(t)
            n1 = len(t)
            t = t.filter(pc.greater_equal(t["words"], min_words))
            stats["short_dropped"] += n1 - len(t)
            out.append(pd.DataFrame({"month": t["month"].to_pandas(), "words": t["words"].to_pandas()}))
        else:
            out.append(pd.DataFrame({"month": t["month"].to_pandas(), "words": float("nan")}))
    return pd.concat(out, ignore_index=True) if out else pd.DataFrame({"month": [], "words": []})


def period_of(month: pd.Series, periods: list) -> pd.Series:
    out = pd.Series(pd.NA, index=month.index, dtype="object")
    for name, a, b in periods:
        out[(month >= a) & (month <= b)] = name
    return out


def items_for(N: int, cap: int, take_all: int) -> int:
    """Items to classify in a cell of N: whole up to T, else the finite-population size for cap, within [T, cap]."""
    t = min(take_all, cap)
    if N <= t:
        return int(N)
    fpc = math.ceil(cap * N / (N + cap - 1))
    return int(min(cap, max(t, fpc)))


def margin(N: int, n: int) -> float:
    """95% margin of error for a 50% share from n of N items (finite-population corrected); 0 for a whole cell."""
    if n >= N or n == 0:
        return 0.0
    return 1.96 * math.sqrt(0.25 / n * (N - n) / (N - 1))


def main() -> None:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--subreddits", nargs="+", help="default: 09's study set plus the --quarter-forums")
    ap.add_argument("--set", default="study",
                    help="when --subreddits is not given: 'all' (every included subreddit) or a 09 set (study, memo12)")
    ap.add_argument("--exclude", nargs="*", default=["mentalhealth"], help="left out with --set all")
    ap.add_argument("--quarter-forums", nargs="*", default=["antiai", "accelerate", "technology"],
                    help="cut by quarter instead of year (none: every subreddit by year)")
    ap.add_argument("--caps", nargs="+", type=int, default=[400, 1000], help="items per cell at most, one scenario each")
    ap.add_argument("--take-all", type=int, default=200, help="cells up to this size (or the cap) are taken whole")
    ap.add_argument("--min-words", type=int, default=20, help="as 09_topics.py (0 keeps short comments)")
    ap.add_argument("--pool-kinds", action="store_true", help="posts and comments in one cell")
    ap.add_argument("--config")
    args = ap.parse_args()

    started = datetime.now()
    cfg = load_paths(args.config)
    m09 = importlib.import_module("09_topics")
    qf = {norm_sub(f) for f in (args.quarter_forums or [])}
    if not args.subreddits and args.set == "all":
        ex = {norm_sub(x) for x in (args.exclude or [])}
        rows = [r for r in load_subreddits() if norm_sub(r["subreddit"]) not in ex]
    else:
        wanted = args.subreddits or (m09.SUB_SETS[args.set] + [f for f in (args.quarter_forums or [])])
        seen, names = set(), []
        for w in wanted:
            if norm_sub(w) not in seen:
                seen.add(norm_sub(w))
                names.append(w)
        rows = load_subreddits(only=names)
    print(f"{len(rows)} subreddits")
    texts = cfg["work_root"] / "ai_texts"
    bots = load_bot_ids(cfg["work_root"])
    bot_ids = pa.array(sorted(bots), type=pa.string()) if bots else None
    stats = {"ai_matches": 0, "bot_texts_dropped": 0, "short_dropped": 0}
    frames = []
    for row in tqdm(rows, desc="Counting", unit="subreddit"):
        s_ = norm_sub(row["subreddit"])
        for kind in ("submissions", "comments"):
            f = texts / f"{s_}_{kind}.parquet"
            if not f.exists():
                tqdm.write(f"  r/{row['subreddit']} {kind}: no AI working set (run 05_ai_texts.py); skipping")
                continue
            x = count_file(f, bot_ids, args.min_words, stats)
            x["subreddit"], x["category"], x["kind"] = row["subreddit"], row.get("category", ""), kind
            frames.append(x)
    if not frames:
        raise SystemExit("No texts found. Run 05_ai_texts.py first.")
    df = pd.concat(frames, ignore_index=True)
    df["month"] = df["month"].astype(str)
    df["period"] = period_of(df["month"], m09.PERIOD_SETS["years"])
    stats["outside_window"] = int(df["period"].isna().sum())
    df = df[df["period"].notna()].copy()
    stats["counted"] = len(df)
    df["id"] = 1                                     # one row per item (for the counts below)
    df["kind"] = "posts and comments" if args.pool_kinds else df["kind"].map(
        {"submissions": "posts", "comments": "comments"})
    by_q = df["subreddit"].map(norm_sub).isin(qf)
    df["cell_unit"] = by_q.map({True: "quarter", False: "period"})
    df["cell"] = df["period"].astype(str)
    df.loc[by_q, "cell"] = quarter_of(df.loc[by_q, "month"])

    keys = ["subreddit", "category", "kind", "cell_unit", "cell"]
    cells = (df.groupby(keys, dropna=False)
               .agg(N=("id", "size"), first_month=("month", "min"), last_month=("month", "max"),
                    mean_words=("words", "mean"))
               .reset_index())
    cells["mean_words"] = cells["mean_words"].round(1)
    cells["small_cell"] = cells["N"] < SMALL_CELL
    for c in args.caps:
        n = cells["N"].map(lambda N: items_for(int(N), c, args.take_all))
        cells[f"n_cap{c}"] = n
        cells[f"whole_cap{c}"] = n >= cells["N"]
        cells[f"weight_cap{c}"] = (cells["N"] / n).round(4)
        cells[f"moe_cap{c}"] = [round(margin(int(N), int(k)), 4) for N, k in zip(cells["N"], n)]
    cells = cells.sort_values(["subreddit", "kind", "cell"]).reset_index(drop=True)

    summ = []
    for c in args.caps:
        x = cells.assign(n=cells[f"n_cap{c}"], whole=cells[f"whole_cap{c}"],
                         words=cells[f"n_cap{c}"] * cells["mean_words"])
        g = x.groupby(["subreddit", "kind"]).agg(N=("N", "sum"), n=("n", "sum"), cells=("N", "size"),
                                                cells_whole=("whole", "sum"), words=("words", "sum")).reset_index()
        tot = pd.DataFrame([{"subreddit": "(all)", "kind": "(all)", "N": x["N"].sum(), "n": x["n"].sum(),
                             "cells": len(x), "cells_whole": int(x["whole"].sum()), "words": x["words"].sum()}])
        g = pd.concat([g, tot], ignore_index=True)
        g["share_sampled"] = (g["n"] / g["N"]).round(4)
        g["est_text_tokens"] = (g["words"] * TOKENS_PER_WORD).round().astype("int64")
        g.insert(0, "cap", c)
        summ.append(g.drop(columns="words"))
    summ = pd.concat(summ, ignore_index=True)

    out = cfg.get("outputs_root", REPO / "outputs") / "sampling"
    out.mkdir(parents=True, exist_ok=True)
    cells.to_csv(out / "allocation.csv", index=False)
    summ.to_csv(out / "allocation_summary.csv", index=False)
    (out / "run_info.json").write_text(json.dumps({
        "started": started.isoformat(timespec="seconds"), "command": sys.argv, "set": args.set, "subreddits": [r["subreddit"] for r in rows],
        "quarter_forums": sorted(qf), "caps": args.caps, "take_all": args.take_all, "min_words": args.min_words,
        "pool_kinds": args.pool_kinds, "periods": m09.PERIOD_SETS["years"], "population": stats,
        "small_cell": SMALL_CELL, "tokens_per_word": TOKENS_PER_WORD}, indent=2, default=str))

    print(f"\n{len(cells):,} cells, {int(cells['N'].sum()):,} items in the population")
    for c in args.caps:
        t = summ[(summ.cap == c) & (summ.subreddit == "(all)")].iloc[0]
        print(f"  cap {c:>5,}: {int(t.n):>9,} items ({t.share_sampled:.1%}), {int(t.cells_whole):,} of {int(t.cells):,} "
              f"cells taken whole, about {int(t.est_text_tokens):,} text tokens")
    print(f"Wrote {out / 'allocation.csv'} and allocation_summary.csv")


if __name__ == "__main__":
    main()
