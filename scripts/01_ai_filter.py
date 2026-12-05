"""Stage 1: flag AI content in every post and comment, and count activity per subreddit-month.

    python scripts/01_ai_filter.py --subreddits antiai Conservative --years 2023   # small test first
    python scripts/01_ai_filter.py                                                 # all subreddits
    python scripts/01_ai_filter.py --redo                                          # rebuild ones already done

What counts as AI (config/keywords.csv, rows with include = yes):
- "counts alone" terms match by themselves (AI, ChatGPT, OpenAI, ...).
- "needs context word" terms (Claude, Gemini, Grok, ...) count only if the same text also has a
  context word (model, chatbot, prompt, ...).
- "separate measure" terms (data centres) are flagged separately and are not part of the AI flag.

Two levels:
- Thread level: a submission whose title or text matches is an AI thread; every comment in it is
  "in an AI thread".
- Comment level: a comment whose own text matches, including comments in non-AI threads
  (AI coming up inside other conversations).

Output (on the laptop: <work_root>/ai_filter/, outside OneDrive; back it up to the drive with robocopy):
  runs/<YYYYMMDD_HHMMSS>/           one folder per run, never overwritten:
      monthly_counts.csv            all subreddits together, with category columns (Tableau or R)
      precision_sample.csv          random AI matches per category, plus a stratum for each new term
                                    and for lower-case-only "ai"; blank `relevant` column to fill in
      recall_sample.csv             random unmatched posts from AI communities, to spot missed terms
      run_info.json                 command, time, code version, dictionary fingerprint, and which
                                    subreddits were built with which dictionary and years
      keywords.csv, subreddits.csv  copies of the lists used
  latest/                           copy of the newest run's tables (a fixed path for Tableau)
  <repo>/outputs/ai_filter/         the tables, samples and run records (no user IDs; flags stay on the
                                    laptop): inside OneDrive for a cloud copy, outside Git
  flags/<subreddit>_<kind>.parquet  one row per post/comment: id, month, AI and data-centre flags,
                                    terms matched; no usernames, no text
  monthly/<subreddit>.csv, .json    counts per month for one subreddit, and the dictionary and years
                                    they were built with
  run_log.csv                       every subreddit processed, by run

A subreddit is rebuilt automatically if the dictionary has changed since it was built, or if it was
only built for test years (--years). Otherwise it is skipped, so an interrupted run can be restarted.

Counts per subreddit-month: submissions, comments; AI-matched submissions and comments; comments in
AI threads; AI-matched comments outside AI threads; data-centre mentions; removed posts and comments;
distinct authors and distinct AI-engaged authors (wrote an AI-matched post or comment, or commented in
an AI thread). Bots, AutoModerator and [deleted] are not counted as authors.

Bots (filter version 2, 24 Nov 2026): posts and comments by AutoModerator and accounts whose name ends in
"bot" are left out of every count, flag file and sample. They are counted separately (bot_submissions,
bot_comments) so the effect can be seen. A post by a bot still makes its thread an AI thread if it matches,
because people discuss it in the comments. Moderator templates posted from ordinary accounts are found by
01b_bot_texts.py.

Series start (config/subreddits.csv, series_start = YYYY-MM): for subreddits whose name predates the AI
community (r/grok before xAI's Grok, r/accelerate before it became pro-AI, r/Bard before Google Bard),
earlier months are left out entirely.
"""
from __future__ import annotations

import argparse
import json
import re
import shutil
import subprocess
import sys
import time
from collections import defaultdict
from datetime import datetime
from pathlib import Path

import numpy as np
import pandas as pd
import pyarrow as pa
import pyarrow.compute as pc
import pyarrow.parquet as pq
from tqdm import tqdm

from common import (CONFIG, REPO, hash_authors, is_bot, is_person, load_dictionary, load_paths, load_subreddits, match, months,
                    norm_sub, parquet_files, read_columns, terms_matched)

COLS = {
    "submissions": ["id", "created_utc", "author", "title", "selftext", "removed_by_category"],
    "comments": ["id", "created_utc", "author", "link_id", "body"],
}
GONE = {"[deleted]", "[removed]"}
SAMPLE_TEXT_CHARS = 600


def snippet(text: str, finder: re.Pattern | None) -> str:
    """Up to SAMPLE_TEXT_CHARS of the text, centred on the first match so the matched term is visible."""
    if len(text) <= SAMPLE_TEXT_CHARS or finder is None:
        return text[:SAMPLE_TEXT_CHARS]
    m = finder.search(text)
    if not m:
        return text[:SAMPLE_TEXT_CHARS]
    start = max(0, min(m.start() - SAMPLE_TEXT_CHARS // 2, len(text) - SAMPLE_TEXT_CHARS))
    return ("..." if start else "") + text[start:start + SAMPLE_TEXT_CHARS] + ("..." if start + SAMPLE_TEXT_CHARS < len(text) else "")


def text_of(t: pa.Table, kind: str) -> pa.Array:
    if kind == "comments":
        return pc.fill_null(t["body"], "").combine_chunks()
    title = pc.fill_null(t["title"], "")
    body = pc.fill_null(t["selftext"], "")
    return pc.binary_join_element_wise(title, body, "\n").combine_chunks()


class DistinctByMonth:
    """Counts distinct hashed authors per month in bounded memory: per-month numpy arrays of
    64-bit hashes, compacted with np.unique as they grow (no Python objects per author)."""

    def __init__(self, compact_every: int = 20_000_000):
        self.parts: dict[str, list[np.ndarray]] = defaultdict(list)
        self.pending, self.compact_every = 0, compact_every

    def add(self, mon: np.ndarray, h: np.ndarray) -> None:
        if len(h) == 0:
            return
        for m in np.unique(mon):
            self.parts[str(m)].append(np.unique(h[mon == m]))
        self.pending += len(h)
        if self.pending >= self.compact_every:
            self.compact()

    def compact(self) -> None:
        for m, arrs in self.parts.items():
            if len(arrs) > 1:
                self.parts[m] = [np.unique(np.concatenate(arrs))]
        self.pending = 0

    def counts(self) -> dict[str, int]:
        self.compact()
        return {m: len(arrs[0]) for m, arrs in self.parts.items() if arrs}


class Reservoir:
    """Keeps a uniform random sample of up to n rows from a stream, without holding the stream."""

    def __init__(self, n: int, seed: int):
        self.n, self.rng, self.keys, self.rows = n, np.random.default_rng(seed), np.empty(0), []

    def offer(self, rows: list[dict]) -> None:
        if not rows or self.n == 0:
            return
        keys = np.concatenate([self.keys, self.rng.random(len(rows))])
        pool = self.rows + rows
        keep = np.argsort(keys)[: self.n]
        self.keys, self.rows = keys[keep], [pool[i] for i in keep]


def process_subreddit(row: dict, d, derived: Path, out: Path, years: set[int] | None,
                      n_sample: int, seed: int, n_recall: int = 25) -> dict:
    sub = row["subreddit"]
    s = norm_sub(sub)
    counts: dict[str, dict[str, int]] = defaultdict(lambda: defaultdict(int))
    authors = DistinctByMonth()           # hashed usernames per month (names are never kept)
    ai_authors = DistinctByMonth()
    ai_threads: set[str] = set()
    precision = {k: Reservoir(n_sample, seed + i) for i, k in enumerate(("submissions", "comments"))}
    recall = Reservoir(n_recall if row.get("category") == "AI communities" else 0, seed + 7)
    strata: dict[str, Reservoir] = {}     # extra checks: each new term alone, and lower-case-only "ai"
    watch = set(d.watch)
    all_terms = d.alone + d.separate
    finder = re.compile("|".join(x for x in (d.alone_re, d.context_terms_re, d.separate_re) if x))
    start = (row.get("series_start") or "").strip()          # YYYY-MM, or "" for the whole range
    stats = {}

    for kind in ("submissions", "comments"):
        files = parquet_files(derived, sub, kind, years)
        stats[kind] = {"files": len(files), "rows": 0, "ai": 0}
        if not files:
            continue
        writer = None
        dest = out / "flags" / f"{s}_{kind}.parquet"
        dest.parent.mkdir(parents=True, exist_ok=True)
        tmp = dest.with_suffix(".partial")
        bar = tqdm(files, desc=f"  {kind:11}", unit="file", leave=False, dynamic_ncols=True)
        for _, f in bar:
            t = read_columns(f, COLS[kind])
            if len(t) == 0:
                continue
            text = text_of(t, kind)
            ctx = match(text, d.context_words_re)
            ai = match(text, d.alone_re) | (match(text, d.context_terms_re) & ctx)
            dc = match(text, d.separate_re)
            ids = t["id"].to_numpy(zero_copy_only=False)
            mon = months(t["created_utc"].to_numpy(zero_copy_only=False).astype("int64"))
            raw_text = (t["body"] if kind == "comments" else t["selftext"]).to_pandas()
            removed = raw_text.eq("[removed]").to_numpy().copy()
            if kind == "submissions":
                removed = removed | t["removed_by_category"].is_valid().to_numpy(zero_copy_only=False)
                ai_threads.update(ids[ai].tolist())      # bot posts included: people discuss them in the comments
                in_thread = ai.copy()
            else:
                link = pc.fill_null(t["link_id"], "").to_pandas().str.removeprefix("t3_")
                in_thread = link.isin(ai_threads).to_numpy()

            # leave out bot accounts and months before the series start (bots counted separately)
            author = t["author"].to_pandas()
            in_range = (mon >= start) if start else np.ones(len(t), dtype=bool)
            bot = is_bot(author) & in_range
            for m, n in pd.Series(mon[bot]).value_counts().items():
                counts[m][f"bot_{kind}"] += int(n)
            keep = in_range & ~bot
            if not keep.all():
                idx = np.flatnonzero(keep)
                if not len(idx):
                    continue
                t, text = t.take(pa.array(idx)), text.take(pa.array(idx))
                ai, dc, ctx, ids, mon, removed, in_thread = (x[idx] for x in (ai, dc, ctx, ids, mon, removed, in_thread))
                raw_text = raw_text.iloc[idx].reset_index(drop=True)
                author = author.iloc[idx].reset_index(drop=True)

            # terms matched: only for the (few) rows that matched
            terms = np.full(len(t), None, dtype=object)
            hit = np.flatnonzero(ai | dc)
            if len(hit):
                sub_text = text.take(pa.array(hit)).to_pylist()
                names = terms_matched(sub_text, all_terms)
                if d.context_terms:
                    cnames = terms_matched(sub_text, d.context_terms)
                    names = ["|".join(x for x in (a, b if ctx[i] else "") if x)
                             for a, b, i in zip(names, cnames, hit)]
                terms[hit] = names

            flags = pa.table({
                "id": ids, "month": mon, "created_utc": t["created_utc"],
                "ai": ai, "in_ai_thread": in_thread, "data_centre": dc, "removed": removed,
                "terms": pa.array(terms, type=pa.string()),
            })
            if writer is None:
                writer = pq.ParquetWriter(tmp, flags.schema, compression="zstd")
            writer.write_table(flags)

            # monthly counts
            df = pd.DataFrame({"month": mon, "ai": ai, "in_thread": in_thread, "dc": dc, "removed": removed})
            g = df.groupby("month")
            for m, n in g.size().items():
                counts[m][kind] += n
            for col, name in (("ai", f"ai_{kind}"), ("dc", f"data_centre_{kind}"), ("removed", f"removed_{kind}")):
                for m, n in g[col].sum().items():
                    counts[m][name] += int(n)
            if kind == "comments":
                for m, n in g["in_thread"].sum().items():
                    counts[m]["comments_in_ai_threads"] += int(n)
                for m, n in df[df.ai & ~df.in_thread].groupby("month").size().items():
                    counts[m]["ai_comments_outside_ai_threads"] += int(n)

            # distinct authors (hashed; names are never written)
            person = is_person(author)
            h = hash_authors(author)
            authors.add(mon[person], h[person])
            engaged = person & (ai | in_thread)
            ai_authors.add(mon[engaged], h[engaged])

            # samples (text only, no usernames; deleted/removed text skipped)
            if len(hit) or recall.n:
                rt = raw_text.fillna("")
                usable = ~rt.isin(GONE).to_numpy()
                full = text.to_pylist() if recall.n else None

                def rows_for(idx):
                    cap = max(n_sample, n_recall)
                    if len(idx) > cap:   # a random few per file is plenty for a hand-check sample
                        idx = np.sort(precision[kind].rng.choice(idx, cap, replace=False))
                    sel = text.take(pa.array(idx)).to_pylist() if full is None else [full[i] for i in idx]
                    return [{"stratum": stratum, "subreddit": sub, "category": row.get("category", ""),
                             "kind": kind, "id": ids[i], "month": mon[i], "terms": terms[i] or "",
                             "text": snippet(x or "", finder if terms[i] else None)} for i, x in zip(idx, sel)]

                stratum = "main"
                matched = np.flatnonzero(ai & usable)
                precision[kind].offer(rows_for(matched))
                # strata: rows matched by one new term only, or by "AI" written only in lower case
                by_term = defaultdict(list)
                for i in matched:
                    if terms[i] in watch:
                        by_term[terms[i]].append(i)
                    elif terms[i] == "AI":
                        by_term["AI"].append(i)
                if by_term.get("AI"):
                    idx = np.array(by_term.pop("AI"))
                    upper = match(text.take(pa.array(idx)), r"\bAI\b|\bA\.I\.")
                    by_term["ai (lower case only)"] = list(idx[~upper])
                for key, idx in by_term.items():
                    if idx:
                        stratum = key
                        strata.setdefault(key, Reservoir(n_sample, seed + 11 + len(strata))).offer(
                            rows_for(np.array(idx)))
                stratum = "recall"
                if recall.n and kind == "submissions":
                    recall.offer(rows_for(np.flatnonzero(~ai & usable)))

            stats[kind]["rows"] += len(t)
            stats[kind]["ai"] += int(ai.sum())
            bar.set_postfix_str(f"{stats[kind]['rows']:,} rows, {stats[kind]['ai']:,} AI")
        bar.close()
        if writer is not None:
            writer.close()
            tmp.replace(dest)
        elif dest.exists():          # nothing kept this time (e.g. all before a new series start): no stale flags
            dest.unlink()

    # monthly table for this subreddit
    if counts:
        a = pd.Series(authors.counts(), dtype="int64")
        e = pd.Series(ai_authors.counts(), dtype="int64")
        monthly = pd.DataFrame.from_dict({m: dict(v) for m, v in counts.items()}, orient="index").fillna(0)
        for c in ("submissions", "comments", "bot_submissions", "bot_comments"):
            if c not in monthly:
                monthly[c] = 0
        monthly["authors"] = a.reindex(monthly.index).fillna(0)
        monthly["ai_authors"] = e.reindex(monthly.index).fillna(0)
        monthly = monthly.astype(int).sort_index().rename_axis("month").reset_index()
        monthly.insert(0, "subreddit", sub)
        (out / "monthly").mkdir(parents=True, exist_ok=True)
        monthly.to_csv(out / "monthly" / f"{s}.csv", index=False)

    (out / "samples").mkdir(parents=True, exist_ok=True)
    cols = ["stratum", "subreddit", "category", "kind", "id", "month", "terms", "text"]
    pool = precision["submissions"].rows + precision["comments"].rows + [r for z in strata.values() for r in z.rows]
    pd.DataFrame(pool, columns=cols).to_parquet(out / "samples" / f"{s}_precision.parquet")
    pd.DataFrame(recall.rows, columns=cols).to_parquet(out / "samples" / f"{s}_recall.parquet")
    return stats


MONTHLY_ORDER = ["subreddit", "category", "community_type", "month", "submissions", "comments",
                 "ai_submissions", "ai_comments", "comments_in_ai_threads", "ai_comments_outside_ai_threads",
                 "data_centre_submissions", "data_centre_comments", "removed_submissions", "removed_comments",
                 "authors", "ai_authors", "bot_submissions", "bot_comments"]
FILTER_VERSION = 2          # 2: bot accounts left out; series_start honoured. A change rebuilds every subreddit.


def built_with(out: Path, s: str) -> dict:
    p = out / "monthly" / f"{s}.json"
    try:
        return json.loads(p.read_text()) if p.exists() else {}
    except json.JSONDecodeError:
        return {}


def git_version() -> str:
    try:
        r = subprocess.run(["git", "-C", str(REPO), "describe", "--always", "--dirty"],
                           capture_output=True, text=True, timeout=10)
        return r.stdout.strip() or "unknown"
    except (OSError, subprocess.SubprocessError):
        return "unknown"


def save_csv(df: pd.DataFrame, path: Path) -> None:
    try:
        df.to_csv(path, index=False, encoding="utf-8-sig")
    except PermissionError:
        print(f"  Could not write {path.name}: it is probably open in Excel. Close it and run the same "
              "command again without --years (finished subreddits are skipped; only the tables are rebuilt).")


SHAREABLE = ["monthly_counts.csv", "run_info.json", "keywords.csv", "subreddits.csv",
             "precision_sample.csv", "recall_sample.csv"]   # samples hold post text (no usernames)
SAMPLE_COLS = ["subreddit", "category", "kind", "id", "stratum", "month", "terms", "text", "relevant", "notes"]


def _lower(col: pd.Series) -> pd.Series:
    return col.str.lower() if col.dtype == object else col


def combine(out: Path, run_dir: Path, subs: list[dict], n_sample: int, seed: int) -> None:
    """Build the combined tables from the per-subreddit files into this run's folder."""
    meta = pd.DataFrame([{"key": norm_sub(r["subreddit"]), "category": r.get("category", ""),
                          "community_type": r.get("community_type", "")} for r in subs])
    parts = [pd.read_csv(p) for p in sorted((out / "monthly").glob("*.csv"))]
    if parts:
        m = pd.concat(parts, ignore_index=True)
        m["key"] = m["subreddit"].str.lower()
        m = m.merge(meta, on="key", how="inner").drop(columns="key")   # only subreddits still included
        for c in MONTHLY_ORDER:
            if c not in m:
                m[c] = 0
        counts_cols = MONTHLY_ORDER[4:]                 # a subreddit with none of something has no column for it
        m[counts_cols] = m[counts_cols].fillna(0).astype("int64")
        save_csv(m[MONTHLY_ORDER].sort_values(["category", "subreddit", "month"]), run_dir / "monthly_counts.csv")
    keep = set(meta["key"])
    for name in ("precision", "recall"):
        files = [p for p in sorted((out / "samples").glob(f"*_{name}.parquet")) if p.name.rsplit("_", 1)[0] in keep]
        if not files:
            continue
        df = pd.concat([pd.read_parquet(p) for p in files], ignore_index=True)
        if "stratum" not in df:
            df.insert(0, "stratum", "main" if name == "precision" else "recall")
        if name == "precision":   # n per category and kind, plus n per extra stratum
            df = df.sample(frac=1, random_state=seed)          # shuffle, then take up to n per group
            main = df[df.stratum == "main"].groupby(["category", "kind"]).head(n_sample)
            extra = df[df.stratum != "main"].groupby("stratum").head(n_sample)
            df = pd.concat([main, extra], ignore_index=True)
        df["relevant"] = ""
        df["notes"] = ""
        df["_main_first"] = df["stratum"].ne("main")
        df = df.sort_values(["subreddit", "_main_first", "stratum", "kind", "month"], key=_lower)
        save_csv(df[SAMPLE_COLS], run_dir / f"{name}_sample.csv")


def main() -> None:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--subreddits", nargs="+", help="only these (default: every include = yes row)")
    ap.add_argument("--years", nargs="+", type=int, help="only these years (for testing; counts are partial)")
    ap.add_argument("--redo", action="store_true", help="process subreddits that already have flags")
    ap.add_argument("--sample", type=int, default=25,
                    help="precision sample: rows per category and kind, and per check stratum (default 25)")
    ap.add_argument("--recall-sample", type=int, default=25,
                    help="recall sample: unmatched posts per AI community (default 25)")
    ap.add_argument("--seed", type=int, default=20261117)
    ap.add_argument("--out", type=Path, help="default: <work_root>/ai_filter")
    ap.add_argument("--keywords", type=Path, help="default: config/keywords.csv")
    ap.add_argument("--config")
    args = ap.parse_args()

    cfg = load_paths(args.config)
    derived = cfg["derived_root"]
    if not args.out and "work_root" not in cfg:
        raise SystemExit("Set work_root in config/paths.yaml (the laptop analysis folder), or pass --out")
    out = args.out or cfg["work_root"] / "ai_filter"
    out.mkdir(parents=True, exist_ok=True)
    d = load_dictionary(args.keywords)
    started = datetime.now()
    run_id = started.strftime("%Y%m%d_%H%M%S")
    print(f"Run {run_id}. Dictionary {d.fingerprint}: {len(d.alone)} terms count alone, {len(d.context_terms)} "
          f"need a context word ({', '.join(d.context_words)}), {len(d.separate)} separate measure(s)")

    everyone = load_subreddits()
    todo = load_subreddits(only=args.subreddits) if args.subreddits else everyone
    years = set(args.years) if args.years else None
    log_path = out / "run_log.csv"
    t_all = time.time()
    for k, row in enumerate(todo, 1):
        sub, s = row["subreddit"], norm_sub(row["subreddit"])
        print(f"\n[{k}/{len(todo)}] r/{sub}")
        if not (derived / s).exists():
            print("  no Parquet for this subreddit yet; skipping")
            continue
        has_flags = all((out / "flags" / f"{s}_{kind}.parquet").exists() for kind in ("submissions", "comments"))
        info = built_with(out, s)
        if has_flags and not (args.redo or years):
            if info.get("filter_version") != FILTER_VERSION:
                print(f"  built with filter version {info.get('filter_version', 1)}, now {FILTER_VERSION}: rebuilding")
            elif info.get("dictionary") != d.fingerprint:
                print(f"  built with dictionary {info.get('dictionary', 'unknown')}, now {d.fingerprint}: rebuilding")
            elif info.get("series_start", "") != (row.get("series_start") or "").strip():
                print(f"  built from series start '{info.get('series_start', '')}', now "
                      f"'{(row.get('series_start') or '').strip()}': rebuilding")
            elif info.get("years") != "all":
                print(f"  built for test years only ({info.get('years')}): rebuilding for all years")
            else:
                print("  already done with this dictionary (use --redo to rebuild); skipping")
                continue
        t0 = time.time()
        stats = process_subreddit(row, d, derived, out, years, args.sample, args.seed, args.recall_sample)
        secs = time.time() - t0
        for kind, st in stats.items():
            share = st["ai"] / st["rows"] if st["rows"] else 0
            print(f"  {kind:11} {st['rows']:>12,} rows  {st['ai']:>10,} AI ({share:.2%})")
        print(f"  {secs / 60:.1f} min")
        (out / "monthly").mkdir(parents=True, exist_ok=True)
        (out / "monthly" / f"{s}.json").write_text(json.dumps({
            "dictionary": d.fingerprint, "filter_version": FILTER_VERSION,
            "series_start": (row.get("series_start") or "").strip(),
            "years": sorted(years) if years else "all", "run_id": run_id,
            "built": datetime.now().isoformat(timespec="seconds"), "rows": stats}, indent=2))
        new = not log_path.exists()
        pd.DataFrame([{"run_id": run_id, "dictionary": d.fingerprint,
                       "run_at": datetime.now().isoformat(timespec="seconds"), "subreddit": sub,
                       "years": " ".join(map(str, sorted(years))) if years else "all",
                       "submissions": stats.get("submissions", {}).get("rows", 0),
                       "ai_submissions": stats.get("submissions", {}).get("ai", 0),
                       "comments": stats.get("comments", {}).get("rows", 0),
                       "ai_comments": stats.get("comments", {}).get("ai", 0),
                       "minutes": round(secs / 60, 1)}]).to_csv(log_path, mode="a", header=new, index=False)

    run_dir = out / "runs" / run_id
    n = 2
    while run_dir.exists():                    # two runs in the same second: never reuse a folder
        run_dir = out / "runs" / f"{run_id}_{n}"
        n += 1
    run_dir.mkdir(parents=True)
    combine(out, run_dir, everyone, args.sample, args.seed)
    shutil.copy2(args.keywords or CONFIG / "keywords.csv", run_dir / "keywords.csv")
    shutil.copy2(CONFIG / "subreddits.csv", run_dir / "subreddits.csv")
    built = {r["subreddit"]: built_with(out, norm_sub(r["subreddit"])) for r in everyone}
    built = {k: {"dictionary": v.get("dictionary"), "years": v.get("years"), "run_id": v.get("run_id")}
             for k, v in built.items() if v}
    mixed = sorted(k for k, v in built.items() if v["dictionary"] != d.fingerprint or v["years"] != "all")
    (run_dir / "run_info.json").write_text(json.dumps({
        "run_id": run_id, "started": started.isoformat(timespec="seconds"),
        "finished": datetime.now().isoformat(timespec="seconds"), "command": sys.argv,
        "code_version": git_version(), "dictionary": d.fingerprint, "sample_size": args.sample,
        "subreddits_in_tables": built, "not_current_or_partial": mixed}, indent=2))
    latest = out / "latest"
    latest.mkdir(exist_ok=True)
    for f in run_dir.iterdir():
        try:
            shutil.copy2(f, latest / f.name)
        except PermissionError:
            print(f"  latest/{f.name} is open (Excel?); the run folder has the new copy")
    # Tables and hand-check samples (no user IDs) also go to the repo's outputs/ folder, which is
    # outside Git but inside OneDrive: backed up to the cloud and readable by analysis code on any computer.
    shared = cfg.get("outputs_root", REPO / "outputs") / "ai_filter"
    for dest in (shared / "runs" / run_dir.name, shared / "latest"):
        dest.mkdir(parents=True, exist_ok=True)
        for name in SHAREABLE:
            if (run_dir / name).exists():
                try:
                    shutil.copy2(run_dir / name, dest / name)
                except PermissionError:
                    print(f"  {dest / name} is open (Excel?); not updated")
    print(f"\nDone in {(time.time() - t_all) / 60:.1f} min. Tables in {run_dir} (copied to {latest}); "
          f"counts also in {shared}")
    if mixed:
        print(f"Note: {len(mixed)} subreddit(s) in these tables were built with an older dictionary or test years "
              f"only: {', '.join(mixed)}. Run without --years to bring them up to date.")



if __name__ == "__main__":
    main()
