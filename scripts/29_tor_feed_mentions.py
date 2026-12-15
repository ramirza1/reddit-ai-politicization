"""Stage 29: how often r/TheoryOfReddit discusses changes to Reddit's feed, by month. Counts only.

    python scripts/29_tor_feed_mentions.py                                   # Parquet under derived_root/theoryofreddit
    python scripts/29_tor_feed_mentions.py --derived "C:/RedditTemp/derived" # Parquet built somewhere else
    python scripts/29_tor_feed_mentions.py --files TheoryOfReddit_submissions.zst TheoryOfReddit_comments.zst tor_2026.jsonl
    python scripts/29_tor_feed_mentions.py --files ... --sample 20 --seed 3  # precision sample: 20 per category

Motivation for the networks independent study: users' own accounts of Reddit's move from subscription-driven to
recommendation-driven feeds, dated against the documented changes (28_note_figures.R, N4). This is evidence of what
users perceived, not of how the algorithm works.

Terms: config/tor_feed_keywords.csv (category, label, term, pattern, case_sensitive, include, notes). Precision comes
before recall: a term goes in only if its matches are mostly about Reddit's feed. Rows with category 'exclude' (bot
notices) drop a text from counts and denominators, as do texts by AutoModerator.

Input: the pipeline's Parquet for r/TheoryOfReddit (submissions and comments, year=YYYY folders), or raw archive files
(.zst per-subreddit dumps, .jsonl/.ndjson from the API; one JSON object per line). Submissions are matched on title and
selftext, comments on body. A text can match several categories.

Output (outputs_root/tor_feed/; outputs/ is ignored by Git):
    monthly_mentions.csv   month, kind, texts, any_category, one column per category (counts only)
    run_info.json          inputs, terms, totals, bot texts dropped
    precision_sample.csv   up to --sample matches per category (default 15): category, kind, id, month, terms matched,
                           text, and empty relevant and notes columns to fill in. Holds post text (no usernames), like
                           01_ai_filter.py's precision_sample.csv
and work_root/tor_feed/matched_ids.csv (ids, month, kind, categories, terms).
"""
from __future__ import annotations

import argparse
import io
import json
import random
import re
from collections import defaultdict
from datetime import datetime, timezone
from pathlib import Path

import pandas as pd

from common import CONFIG, load_paths, parquet_files, read_columns, read_csv_rows

SUB = "theoryofreddit"

TERMS_CSV = CONFIG / "tor_feed_keywords.csv"
BOT_AUTHORS = {"automoderator"}


def load_terms(path: Path = TERMS_CSV):
    """(category -> label, [(term, compiled pattern)]) for included rows; 'exclude' rows kept apart."""
    cats: dict[str, dict] = {}
    for r in read_csv_rows(path):
        if r.get("include", "yes").lower() != "yes":
            continue
        flags = 0 if r.get("case_sensitive", "no").lower() == "yes" else re.IGNORECASE
        c = cats.setdefault(r["category"], {"label": r["label"], "terms": []})
        c["terms"].append((r["term"], re.compile(r["pattern"], flags)))
    excl = cats.pop("exclude", {"terms": []})["terms"]
    return cats, excl

def month_of(ts) -> str | None:
    try:
        return datetime.fromtimestamp(int(float(ts)), tz=timezone.utc).strftime("%Y-%m")
    except (TypeError, ValueError, OverflowError, OSError):
        return None


def kind_of(name: str) -> str:
    n = name.lower()
    return "submissions" if ("submission" in n or "_rs_" in n or n.startswith("rs_")) else "comments"


def text_of(rec: dict, kind: str) -> str:
    if kind == "submissions":
        return f"{rec.get('title') or ''}\n{rec.get('selftext') or ''}"
    return rec.get("body") or ""


def iter_raw(path: Path):
    """Records from a .zst dump or a .jsonl/.ndjson file, one JSON object per line."""
    if path.suffix == ".zst":
        try:
            import zstandard
        except ImportError as e:
            raise SystemExit("Reading .zst needs zstandard: pip install zstandard") from e
        with open(path, "rb") as fh:
            reader = zstandard.ZstdDecompressor(max_window_size=2 ** 31).stream_reader(fh)
            for line in io.TextIOWrapper(reader, encoding="utf-8", errors="replace"):
                if line.strip():
                    yield json.loads(line)
    else:
        with open(path, encoding="utf-8", errors="replace") as fh:
            for line in fh:
                if line.strip():
                    yield json.loads(line)


def iter_parquet(derived: Path):
    for kind in ("submissions", "comments"):
        cols = ["id", "created_utc"] + (["title", "selftext"] if kind == "submissions" else ["body"])
        for _, f in parquet_files(derived, SUB, kind):
            for rec in read_columns(f, cols).to_pylist():
                yield kind, rec


def main() -> None:
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("--config", default=None)
    ap.add_argument("--derived", default=None, help="Parquet root (default: derived_root in paths.yaml)")
    ap.add_argument("--files", nargs="*", default=None, help="raw .zst / .jsonl files instead of Parquet")
    ap.add_argument("--terms", default=None, help="keyword file (default config/tor_feed_keywords.csv)")
    ap.add_argument("--sample", type=int, default=15, help="precision sample: up to N matches per category (0: none)")
    ap.add_argument("--seed", type=int, default=1, help="random seed for the precision sample")
    a = ap.parse_args()
    cats, excl = load_terms(Path(a.terms) if a.terms else TERMS_CSV)
    paths = load_paths(a.config)
    out = Path(paths.get("outputs_root", Path(__file__).resolve().parents[1] / "outputs")) / "tor_feed"
    work = Path(paths["work_root"]) / "tor_feed"
    out.mkdir(parents=True, exist_ok=True)
    work.mkdir(parents=True, exist_ok=True)

    if a.files:
        def records():
            for f in map(Path, a.files):
                k = kind_of(f.name)
                print(f"  reading {f.name} as {k}")
                for rec in iter_raw(f):
                    if k == "comments" and "body" not in rec and "title" in rec:
                        k2 = "submissions"            # a mixed API export: tell the kinds apart per record
                    elif k == "submissions" and "body" in rec and "title" not in rec:
                        k2 = "comments"
                    else:
                        k2 = k
                    yield k2, rec
        source = [str(f) for f in a.files]
    else:
        derived = Path(a.derived) if a.derived else Path(paths["derived_root"])
        records = lambda: iter_parquet(derived)  # noqa: E731
        source = [str(derived / SUB)]

    counts = defaultdict(lambda: defaultdict(int))     # (month, kind) -> column -> n
    seen, matched, pool = set(), [], defaultdict(list)  # pool: category -> matches kept for the precision sample
    bots = 0
    for kind, rec in records():
        rid = rec.get("id")
        if rid is not None:
            if (kind, rid) in seen:                     # the torrent and the API can overlap at the seam
                continue
            seen.add((kind, rid))
        m = month_of(rec.get("created_utc"))
        txt = text_of(rec, kind)
        if m is None or txt.strip() in ("", "[deleted]", "[removed]"):
            continue
        if str(rec.get("author") or "").lower() in BOT_AUTHORS or any(rx.search(txt) for _, rx in excl):
            bots += 1
            continue
        c = counts[(m, kind)]
        c["texts"] += 1
        terms = {g: [t for t, rx in v["terms"] if rx.search(txt)] for g, v in cats.items()}
        hits = [g for g, t in terms.items() if t]
        for g in hits:
            c[g] += 1
        if hits:
            c["any_category"] += 1
            all_terms = ";".join(t for g in hits for t in terms[g])
            matched.append({"id": rid, "month": m, "kind": kind, "categories": ";".join(hits), "terms": all_terms})
            if a.sample:
                for g in hits:
                    pool[g].append({"category": g, "kind": kind, "id": rid, "month": m, "terms": ";".join(terms[g]),
                                    "text": " | ".join(txt.split("\n"))[:1500]})

    if not counts:
        raise SystemExit("No texts read: check --derived or --files")
    rows = [{"month": m, "kind": k, "texts": c["texts"], "any_category": c["any_category"],
             **{g: c[g] for g in cats}} for (m, k), c in sorted(counts.items())]
    df = pd.DataFrame(rows)
    df.to_csv(out / "monthly_mentions.csv", index=False)
    pd.DataFrame(matched).to_csv(work / "matched_ids.csv", index=False)
    if a.sample:
        rng = random.Random(a.seed)
        sample = [r for g in cats for r in rng.sample(pool[g], min(a.sample, len(pool[g])))]
        ps = pd.DataFrame(sample, columns=["category", "kind", "id", "month", "terms", "text"])
        ps["relevant"], ps["notes"] = "", ""
        try:
            ps.to_csv(out / "precision_sample.csv", index=False, encoding="utf-8-sig")   # opens cleanly in Excel
            print(f"  wrote {len(ps)} rows to {out / 'precision_sample.csv'}: mark relevant (yes/no) for each")
        except PermissionError:
            print("  Could not write precision_sample.csv: it is probably open in Excel. Close it and run again.")
    info = {"run_at": datetime.now(timezone.utc).isoformat(timespec="seconds"), "source": source,
            "terms_file": str(Path(a.terms) if a.terms else TERMS_CSV),
            "categories": {g: {"label": v["label"], "terms": {t: rx.pattern for t, rx in v["terms"]}} for g, v in cats.items()},
            "exclude": {t: rx.pattern for t, rx in excl}, "bot_texts_dropped": bots,
            "texts": int(df.texts.sum()), "matched": int(df.any_category.sum()),
            "months": [df.month.min(), df.month.max()]}
    (out / "run_info.json").write_text(json.dumps(info, indent=2), encoding="utf-8")
    print(f"  {bots:,} bot texts dropped")
    print(f"  {info['texts']:,} texts, {info['matched']:,} matching ({df.month.min()} to {df.month.max()})")
    print(f"  wrote {out / 'monthly_mentions.csv'}")


if __name__ == "__main__":
    main()
