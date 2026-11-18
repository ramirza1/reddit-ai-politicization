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

Output, in <work_root>/term_counts/ and copied to <repo>/outputs/term_counts/:
  term_monthly.csv          subreddit, category, month, term, kind, posts, comments
                            (posts or comments matching the term; one item can match several terms)
  primary_kind_monthly.csv  subreddit, category, month, primary_kind, posts, comments
                            (each AI-matched item counted once)
"""
from __future__ import annotations

import argparse
import shutil
from pathlib import Path

import pandas as pd
import pyarrow.dataset as ds

from common import CONFIG, REPO, load_paths, load_subreddits, norm_sub, read_csv_rows

PRECEDENCE = ["company/person", "model/product", "harm/issue", "slang", "technique", "general"]


def term_kinds(keywords_csv: Path) -> dict[str, str]:
    return {r["term"]: r.get("kind", "") for r in read_csv_rows(keywords_csv)}


def count_file(path: Path, kinds: dict[str, str]) -> tuple[pd.DataFrame, pd.DataFrame]:
    """Term counts and primary-kind counts per month for one flag file."""
    # streamed with a filter, so only matched rows are held in memory (AskReddit has 261M comments)
    t = ds.dataset(path, format="parquet").to_table(columns=["month", "ai", "terms"],
                                                    filter=ds.field("terms").is_valid())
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

    cfg = load_paths(args.config)
    base = cfg["work_root"] / "ai_filter"
    flags = args.flags or base / "flags"
    kw = args.keywords or (base / "latest" / "keywords.csv")
    if not kw.exists():
        kw = CONFIG / "keywords.csv"
    kinds = term_kinds(kw)
    print(f"Keyword kinds from {kw}")

    term_parts, prim_parts = [], []
    subs = load_subreddits()
    for k, row in enumerate(subs, 1):
        sub, s = row["subreddit"], norm_sub(row["subreddit"])
        for kind, col in (("submissions", "posts"), ("comments", "comments")):
            f = flags / f"{s}_{kind}.parquet"
            if not f.exists():
                continue
            terms, prim = count_file(f, kinds)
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

    out = cfg["work_root"] / "term_counts"
    out.mkdir(parents=True, exist_ok=True)
    terms = widen(term_parts, ["term", "kind"])
    prim = widen(prim_parts, ["primary_kind"])
    terms.to_csv(out / "term_monthly.csv", index=False, encoding="utf-8")
    prim.to_csv(out / "primary_kind_monthly.csv", index=False, encoding="utf-8")
    shared = cfg.get("outputs_root", REPO / "outputs") / "term_counts"
    shared.mkdir(parents=True, exist_ok=True)
    for name in ("term_monthly.csv", "primary_kind_monthly.csv"):
        shutil.copy2(out / name, shared / name)
    print(f"\n{len(terms):,} term rows, {len(prim):,} primary-kind rows -> {out} (copied to {shared})")


if __name__ == "__main__":
    main()
