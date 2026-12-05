"""How many posts and comments about AI to send for LLM classification, cell by cell (Paper 1, Analyses 2-3).

    python scripts/17_sample_allocation.py                              # two tiers (default), caps 400 and 1,000
    python scripts/17_sample_allocation.py --quarter-forums             # focal tier by year for every subreddit
    python scripts/17_sample_allocation.py --design subreddit --set all # one cell per subreddit x period (all 149)

Two tiers (--design two-tier, decided 4 Dec):
  focal     the pooled communities of the topic model (09's study set) plus r/accelerate: subreddit x period x
            posts or comments, the three forums of the networks paper by quarter (--quarter-forums). Its cap is the
            scenario (--caps, default 400 and 1,000).
  category  the rest of each community category (AI communities, Tech, Work and creative, ...): its included
            subreddits outside the focal tier (r/mentalhealth left out), keyword matches only (as everywhere outside
            the AI communities, so the draw is the same kind of text across a category). Category x period, posts and
            comments together, up to --category-cap (default 1,000) per cell. A random draw within the rest of the
            category, so each subreddit appears in proportion to its share of that AI talk. The tiers do not overlap
            (decided 4 Dec): estimates for a whole category combine the two with their weights, using the focal
            tier's keyword matches (the `ai` flag) for a like-for-like comparison. A category with no subreddits
            outside the focal tier (General: r/AskReddit) has no category cells. --category-with-focal restores the
            earlier draw from every subreddit in the category.
  Series start: months before a subreddit's series_start in config/subreddits.csv are left out (r/antiai from
  2025-03, r/accelerate from 2025-01: earlier items are strays from before the community began).
--design subreddit is the earlier layout: one cell per subreddit x period for --set (study or all).

Counts only: it streams the AI working set (05_ai_texts.py) in chunks, reading the month, the AI flag and the word
count of each text (computed in C++, the text is never held), so it takes a minute or two and little memory.
The population follows 09_topics.py's rules as closely as counting allows: --scope whole (default) counts every post
and comment of the AI communities that 05_ai_texts.py extracted whole (--whole-communities) and the keyword matches
everywhere else; --scope keywords counts keyword matches only (--keyword-only names AI communities to keep at their
matches). Nov 2021 to Oct 2026, bot and template texts left out (01b's list and the bot-text pattern), at least --min-words
words (09's default, 20; counted on the raw text, so a little more generous than 09's count after cleaning).
Exact duplicates are not removed (09 drops them), so N runs slightly above 09's. Default subreddits: 09's study set
(which includes r/accelerate) plus the forums of the networks paper. --set all: every subreddit with
include = yes in config/subreddits.csv, except --exclude (default r/mentalhealth, whose rules ban AI talk, as on
the dashboard).

Cells: subreddit x period x kind (posts and comments apart). Periods are 09's years: the year before ChatGPT
(Nov 2021-Nov 2022), Dec 2022-2023, 2024, 2025, 2026 (Jan-Oct). The --quarter-forums (default r/antiai,
r/accelerate, r/technology) are cut by quarter instead, for Paper 2; quarters nest in years, so the weights give
yearly figures too.

Items per cell, for each cap c (default 400, about +/-5 points for a share; 1,000, about +/-3; in the two-tier design
the scenario cap applies to the focal tier, and the category tier uses --category-cap):
    cells of up to T = min(--take-all, c) items are taken whole (no sampling error);
    larger cells get the finite-population sample size for c, n = c * N / (N + c - 1), at least T, at most c.
With --take-all at the cap the rule is simply n = min(N, c); a lower --take-all (default 200) lets mid-sized cells
use the finite-population correction, which needs fewer items for the same precision.

Outputs (counts only, no ids or text; <outputs_root>/sampling/):
    allocation.csv          one row per cell (tier, subreddit or category, kind, cell): N, mean words, and for each
                            scenario the items (n_c), whether the cell is taken whole, the weight N/n, and the 95%
                            margin of error for a 50% share (0 if whole)
    allocation_summary.csv  for each scenario: items and cells by tier and group, each tier's total and the grand
                            total, with a rough count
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
from common import (BOT_TEXT_RE, REPO, load_bot_ids, load_paths, load_subreddits, norm_sub,  # noqa: E402
                    series_start, text_scope)

TOKENS_PER_WORD = 1.33          # rough, English text; only for pricing
SMALL_CELL = 100                # flagged: too few items to say much about that cell on its own


def quarter_of(month: pd.Series) -> pd.Series:
    y = month.str[:4]
    q = (month.str[5:7].astype(int) - 1) // 3 + 1
    return y + "Q" + q.astype(str)


def count_file(path: Path, bot_ids: pa.Array | None, min_words: int, stats: dict, whole: bool = False) -> pd.DataFrame:
    """Month and word count of each eligible item in one working-set file (keyword matches, or every item when
    whole), read in chunks."""
    pf = pq.ParquetFile(path)
    cols = [c for c in ("id", "month", "ai", "text") if c in pf.schema_arrow.names]
    out = []
    for b in pf.iter_batches(columns=cols, batch_size=200_000):
        t = pa.Table.from_batches([b])
        ai = pc.fill_null(t["ai"], False)
        stats["ai_matches"] += pc.sum(ai).as_py() or 0
        if not whole:
            t = t.filter(ai)
        else:
            stats["not_matched_counted"] += len(t) - (pc.sum(ai).as_py() or 0)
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
            out.append(pd.DataFrame({"month": t["month"].to_pandas(), "words": t["words"].to_pandas(),
                                     "ai": pc.fill_null(t["ai"], False).to_pandas()}))
        else:
            out.append(pd.DataFrame({"month": t["month"].to_pandas(), "words": float("nan"),
                                     "ai": pc.fill_null(t["ai"], False).to_pandas()}))
    return pd.concat(out, ignore_index=True) if out else pd.DataFrame({"month": [], "words": [], "ai": []})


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


def allocate(cells: pd.DataFrame, caps: dict[str, int], take_all: int) -> pd.DataFrame:
    """Items, whole-cell flag, weight and margin for each scenario (name -> cap)."""
    cells = cells.copy()
    for name, c in caps.items():
        n = cells["N"].map(lambda N: items_for(int(N), c, take_all))
        cells[f"n_{name}"] = n
        cells[f"whole_{name}"] = n >= cells["N"]
        cells[f"weight_{name}"] = (cells["N"] / n).round(4)
        cells[f"moe_{name}"] = [round(margin(int(N), int(k)), 4) for N, k in zip(cells["N"], n)]
    return cells


def cell_table(df: pd.DataFrame, keys: list[str]) -> pd.DataFrame:
    t = (df.groupby(keys, dropna=False)
           .agg(N=("month", "size"), first_month=("month", "min"), last_month=("month", "max"),
                mean_words=("words", "mean"))
           .reset_index())
    t["mean_words"] = t["mean_words"].round(1)
    t["small_cell"] = t["N"] < SMALL_CELL
    return t


def main() -> None:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--design", choices=["two-tier", "subreddit"], default="two-tier")
    ap.add_argument("--subreddits", nargs="+", help="focal tier (or --design subreddit): default 09's study set plus "
                                                    "the --quarter-forums")
    ap.add_argument("--set", default="study",
                    help="--design subreddit, when --subreddits is not given: 'all' or a 09 set (study, memo12)")
    ap.add_argument("--exclude", nargs="*", default=["mentalhealth"],
                    help="left out of the category tier and of --set all")
    ap.add_argument("--categories", nargs="+", help="category tier: only these categories (default: all)")
    ap.add_argument("--quarter-forums", nargs="*", default=["antiai", "accelerate", "technology"],
                    help="cut by quarter instead of year (none: every subreddit by year)")
    ap.add_argument("--caps", nargs="+", type=int, default=[400, 1000],
                    help="items per cell at most, one scenario each (the focal tier in the two-tier design)")
    ap.add_argument("--category-cap", type=int, default=1000, help="category tier: items per category x period")
    ap.add_argument("--category-with-focal", action="store_true",
                    help="category tier: draw from every subreddit in the category, focal ones too (before 4 Dec)")
    ap.add_argument("--category-split-kinds", action="store_true", help="category tier: posts and comments apart")
    ap.add_argument("--take-all", type=int, default=200, help="cells up to this size (or the cap) are taken whole")
    ap.add_argument("--min-words", type=int, default=20, help="as 09_topics.py (0 keeps short comments)")
    ap.add_argument("--pool-kinds", action="store_true", help="focal tier (or --design subreddit): posts and "
                                                              "comments in one cell")
    ap.add_argument("--scope", choices=["whole", "keywords"], default="whole",
                    help="whole: every post and comment of the AI communities extracted whole by 05; keywords: matches only")
    ap.add_argument("--keyword-only", nargs="*", default=[], help="AI communities kept at keyword matches (as in 09)")
    ap.add_argument("--config")
    args = ap.parse_args()

    started = datetime.now()
    cfg = load_paths(args.config)
    m09 = importlib.import_module("09_topics")
    qf = {norm_sub(f) for f in (args.quarter_forums or [])}
    ex = {norm_sub(x) for x in (args.exclude or [])}
    every = [r for r in load_subreddits() if norm_sub(r["subreddit"]) not in ex]
    if args.design == "subreddit" and not args.subreddits and args.set == "all":
        focal_rows = every
    else:
        wanted = args.subreddits or (m09.SUB_SETS[args.set] + [f for f in (args.quarter_forums or [])])
        seen, names = set(), []
        for w in wanted:
            if norm_sub(w) not in seen:
                seen.add(norm_sub(w))
                names.append(w)
        focal_rows = load_subreddits(only=names)
    rows = every if args.design == "two-tier" else focal_rows
    if args.design == "two-tier" and args.categories:
        keep = {c.lower() for c in args.categories}
        rows = [r for r in rows if r.get("category", "").lower() in keep
                or norm_sub(r["subreddit"]) in {norm_sub(f["subreddit"]) for f in focal_rows}]
    focal = {norm_sub(r["subreddit"]) for r in focal_rows}
    print(f"{len(rows)} subreddits to count ({len(focal)} in the focal tier)")

    texts = cfg["work_root"] / "ai_texts"
    bots = load_bot_ids(cfg["work_root"])
    bot_ids = pa.array(sorted(bots), type=pa.string()) if bots else None
    stats = {"ai_matches": 0, "not_matched_counted": 0, "bot_texts_dropped": 0, "short_dropped": 0,
             "before_series_start": 0}
    kw_only = {norm_sub(x) for x in args.keyword_only}
    scopes = {}
    frames = []
    for row in tqdm(rows, desc="Counting", unit="subreddit"):
        s_ = norm_sub(row["subreddit"])
        scopes[row["subreddit"]] = text_scope(texts, row, args.scope, kw_only)
        for kind in ("submissions", "comments"):
            f = texts / f"{s_}_{kind}.parquet"
            if not f.exists():
                tqdm.write(f"  r/{row['subreddit']} {kind}: no AI working set (run 05_ai_texts.py); skipping")
                continue
            x = count_file(f, bot_ids, args.min_words, stats, scopes[row["subreddit"]] == "whole")
            start = series_start(row)
            if start:                                  # months before the community started (config series_start)
                early = x["month"].astype(str) < start
                stats["before_series_start"] += int(early.sum())
                x = x[~early]
            x["subreddit"], x["category"], x["kind"] = row["subreddit"], row.get("category", ""), kind
            frames.append(x)
    if not frames:
        raise SystemExit("No texts found. Run 05_ai_texts.py first.")
    wh = sorted(k for k, v in scopes.items() if v == "whole")
    print(f"Whole community: {', '.join('r/' + x for x in wh) if wh else 'none'}; keyword matches: the rest")
    df = pd.concat(frames, ignore_index=True)
    df["month"] = df["month"].astype(str)
    df["period"] = period_of(df["month"], m09.PERIOD_SETS["years"])
    stats["outside_window"] = int(df["period"].isna().sum())
    df = df[df["period"].notna()].copy()
    stats["counted"] = len(df)
    df["kind"] = df["kind"].map({"submissions": "posts", "comments": "comments"})

    # focal tier (or the whole table in --design subreddit): subreddit x period (or quarter) x kind
    fd = df[df["subreddit"].map(norm_sub).isin(focal)].copy()
    if args.pool_kinds:
        fd["kind"] = "posts and comments"
    by_q = fd["subreddit"].map(norm_sub).isin(qf)
    fd["cell_unit"] = by_q.map({True: "quarter", False: "period"})
    fd["cell"] = fd["period"].astype(str)
    fd.loc[by_q, "cell"] = quarter_of(fd.loc[by_q, "month"])
    scen = {f"cap{c}": c for c in args.caps}
    ft = cell_table(fd, ["subreddit", "category", "kind", "cell_unit", "cell"])
    ft.insert(0, "tier", "focal" if args.design == "two-tier" else "subreddit")
    ft.insert(1, "group", ft["subreddit"])
    ft = allocate(ft, scen, args.take_all)
    tables = [ft]
    if args.design == "two-tier":
        # category tier: category x period, from the rest of each category (its subreddits outside the focal tier,
        # unless --category-with-focal), keyword matches only, so the draw is the same kind of text everywhere
        cd = df[df["ai"].astype(bool)].copy()
        if not args.category_with_focal:
            cd = cd[~cd["subreddit"].map(norm_sub).isin(focal)]
        if args.categories:
            cd = cd[cd["category"].str.lower().isin({c.lower() for c in args.categories})]
        if not args.category_split_kinds:
            cd["kind"] = "posts and comments"
        cd["cell_unit"], cd["cell"] = "period", cd["period"].astype(str)
        ct = cell_table(cd, ["category", "kind", "cell_unit", "cell"])
        ct["subreddits"] = ct.merge(cd.groupby(["category", "kind", "cell"])["subreddit"].nunique().rename("k")
                                    .reset_index(), on=["category", "kind", "cell"], how="left")["k"].to_numpy()
        ct.insert(0, "tier", "category")
        ct.insert(1, "group", ct["category"])
        ct.insert(2, "subreddit", "(all in the category)" if args.category_with_focal else "(rest of the category)")
        ct = allocate(ct, {name: args.category_cap for name in scen}, args.take_all)
        tables.append(ct)
    cells = pd.concat(tables, ignore_index=True).sort_values(["tier", "group", "kind", "cell"],
                                                              ascending=[False, True, True, True])
    cells = cells.reset_index(drop=True)

    summ = []
    for name in scen:
        x = cells.assign(n=cells[f"n_{name}"], whole=cells[f"whole_{name}"], words=cells[f"n_{name}"] * cells["mean_words"])
        g = x.groupby(["tier", "group", "kind"]).agg(N=("N", "sum"), n=("n", "sum"), cells=("N", "size"),
                                                    cells_whole=("whole", "sum"), words=("words", "sum")).reset_index()
        tiers = x.groupby("tier").agg(N=("N", "sum"), n=("n", "sum"), cells=("N", "size"),
                                      cells_whole=("whole", "sum"), words=("words", "sum")).reset_index()
        tiers["group"], tiers["kind"] = "(tier total)", "(all)"
        tot = pd.DataFrame([{"tier": "(all)", "group": "(grand total)", "kind": "(all)",
                             "N": float("nan"), "n": x["n"].sum(), "cells": len(x), "cells_whole": int(x["whole"].sum()),
                             "words": x["words"].sum()}])
        g = pd.concat([g, tiers, tot], ignore_index=True)
        g["share_sampled"] = (g["n"] / g["N"]).round(4)
        g["est_text_tokens"] = (g["words"] * TOKENS_PER_WORD).round().astype("int64")
        g.insert(0, "scenario", name if args.design == "subreddit" else f"focal {name}, category cap{args.category_cap}")
        g.insert(1, "cap", scen[name])
        summ.append(g.drop(columns="words"))
    summ = pd.concat(summ, ignore_index=True)

    out = cfg.get("outputs_root", REPO / "outputs") / "sampling"
    out.mkdir(parents=True, exist_ok=True)
    cells.to_csv(out / "allocation.csv", index=False)
    summ.to_csv(out / "allocation_summary.csv", index=False)
    (out / "run_info.json").write_text(json.dumps({
        "started": started.isoformat(timespec="seconds"), "command": sys.argv, "design": args.design, "set": args.set,
        "subreddits_counted": [r["subreddit"] for r in rows], "focal": sorted(focal), "quarter_forums": sorted(qf),
        "caps": args.caps, "category_cap": args.category_cap, "category_with_focal": args.category_with_focal,
        "series_starts": {r["subreddit"]: series_start(r) for r in rows if series_start(r)}, "category_split_kinds": args.category_split_kinds,
        "take_all": args.take_all, "min_words": args.min_words, "pool_kinds": args.pool_kinds,
        "periods": m09.PERIOD_SETS["years"], "scope": args.scope, "keyword_only": sorted(kw_only),
        "whole_communities": sorted(k for k, v in scopes.items() if v == "whole"), "population": stats, "small_cell": SMALL_CELL,
        "tokens_per_word": TOKENS_PER_WORD}, indent=2, default=str))

    print(f"\n{len(cells):,} cells; {int(df.shape[0]):,} items counted")
    for name in scen:
        y = summ[summ.cap == scen[name]]
        parts = [f"{r.tier} {int(r.n):,}" for r in y[y.group == "(tier total)"].itertuples()]
        t = y[y.tier == "(all)"].iloc[0]
        print(f"  {y.scenario.iloc[0]}: {', '.join(parts)}; total {int(t.n):,} items "
              f"(about {int(t.est_text_tokens):,} text tokens)")
    print(f"Wrote {out / 'allocation.csv'} and allocation_summary.csv")


if __name__ == "__main__":
    main()
