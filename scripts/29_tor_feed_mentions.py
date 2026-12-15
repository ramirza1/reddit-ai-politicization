"""Stage 29: how often r/TheoryOfReddit discusses changes to Reddit's feed, by month. Counts only.

    python scripts/29_tor_feed_mentions.py                                   # Parquet under derived_root/theoryofreddit
    python scripts/29_tor_feed_mentions.py --derived "C:/RedditTemp/derived" # Parquet built somewhere else
    python scripts/29_tor_feed_mentions.py --files TheoryOfReddit_submissions.zst TheoryOfReddit_comments.zst tor_2026.jsonl
    python scripts/29_tor_feed_mentions.py --files ... --sample 10            # also write a validation sample, 10 per group

Motivation for the networks independent study: users' own accounts of Reddit's move from subscription-driven to
recommendation-driven feeds, dated against the documented changes (28_note_figures.R, N4). This is evidence of what
users perceived, not of how the algorithm works.

Input: the pipeline's Parquet for r/TheoryOfReddit (submissions and comments, year=YYYY folders), or raw archive files
(.zst per-subreddit dumps, .jsonl/.ndjson from the API; one JSON object per line). Submissions are matched on title and
selftext, comments on body. Texts are lower-cased and matched against the keyword groups below; a text can match
several groups. Removed and deleted texts are counted in the denominator only if they still have text.

Output (outputs_root/tor_feed/, no text, no usernames):
    monthly_mentions.csv   month, kind, texts, any_group, one column per group
    run_info.json          inputs, groups and patterns, totals, bot texts dropped
and in work_root/tor_feed/ (outside the repo):
    matched_ids.csv        ids, month, kind, groups
    validation_sample.csv  with --sample N: up to N matches per group, with the words matched and the text, plus empty
                           relevant and note columns to fill in. Holds Reddit text: keep it out of Git.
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

from common import load_paths, parquet_files, read_columns

SUB = "theoryofreddit"

# Keyword groups (case-insensitive), one per issue. Tightened on 15 Dec 2026 after a hand check of 40 matches: bare
# "recommendation", r/all or r/popular mentioned in passing, and "zero/negative karma" (an AutoModerator message)
# were mostly false positives. r/all and r/popular now count only near words about change (removed, killed...).
SUBS = r"(?:subs?|subreddits?|communit(?:y|ies))"
CHANGE = r"(?:remov\w*|gone|kill\w*|deprecat\w*|got\s+rid|get(?:ting)?\s+rid|no\s+longer|replac\w*|disappear\w*|hid(?:den|e|ing)|chang\w*|broke\w*|ruin\w*)"
GROUPS = {
    "feed_algorithm": (r"\b(?:home\s?feeds?|my\s+feed|(?:the|reddit'?s|new|their)\s+algorithms?|algorithmic(?:ally)?\s+(?:feed|rank\w*|sort\w*|curat\w*|recommend\w*)"
                       r"|front\s?page|main\s+feed|(?:hot|top|best|new)\s+(?:and\s+(?:hot|top|best|new)\s+)?sort(?:ing)?(?:\s+options?)?|sorting\s+options?|best\s+(?:sort|algorithm)|sort(?:ed|ing)?\s+by\s+best|personali[sz]ed\s+(?:feed|home|content|posts?))\b"),
    "recommendations": (r"\b(?:recommended\s+(?:posts?|subs?|subreddits?|communit(?:y|ies)|content|threads?|for\s+you)"
                        r"|suggested\s+(?:posts?|communit(?:y|ies)|subs?|subreddits?)|because\s+you\s+(?:visited|joined|showed|liked)"
                        r"|(?:reddit'?s|personal(?:i[sz]ed)?|my|home\s?feed|feed)\s+recommendations?|recommendations?\s+(?:feed|tab|algorithm|engine|system|from\s+reddit|on\s+reddit)"
                        r"|turn(?:ed|ing)?\s+off\s+(?:the\s+)?recommend\w*"
                        rf"|{SUBS}\s+(?:i|you)\s+(?:don'?t|do\s+not|never|didn'?t)\s+(?:follow|subscribe|join)\w*"
                        rf"|{SUBS}\s+(?:i'?m|i\s+am|you'?re|you\s+are)\s+not\s+(?:subscribed|following|in)|unsubscribed\s+{SUBS})\b"),
    "for_you_all_popular": (r"(?:\bfor\s+you\s+(?:feed|tab|page)|\bfor\s+you\W{0,3}\s*(?:,|or|and|/|&)\s*\W{0,3}following\b|\bfyp\b|\bfollowing\s+(?:feed|tab)"
                            rf"|\br/(?:all|popular)\b[^.?!\n]{{0,80}}\b{CHANGE}|\b{CHANGE}[^.?!\n]{{0,80}}\br/(?:all|popular)\b)"),
    "engagement_bait": (r"\b(?:rage\s?-?bait\w*|engagement\s?-?bait\w*|outrage\s?-?bait\w*|engagement[-\s](?:based|driven|optimi[sz]ed|farming)"
                        r"|optimi[sz]ed\s+for\s+engagement|(?:push\w*|promot\w*|boost\w*|recommend\w*)\s+(?:controversial|divisive|inflammatory)"
                        r"|controversial\s+posts?\s+(?:in|on|to)\s+(?:my\s+|the\s+)?(?:feed|home|front\s?page))\b"),
    "politics_spill": (r"\b(?:politic(?:s|al)\s+(?:posts?|content|stuff)?\s*(?:in|on|into|everywhere)\s+(?:my\s+)?(?:feed|home|every\s+sub|non-?political)"
                       r"|political\s+posts?\s+(?:in|on)\s+(?:non-?political|unrelated)|politics\s+everywhere"
                       r"|politics\s+(?:in|on|into)\s+(?:every|all|non-?political)\s+(?:subs?|subreddits?|communit(?:y|ies)))\b"),
}
# Bot texts (AutoModerator notices) are dropped from counts and denominators.
BOT = r"(?:i\s+am\s+a\s+bot|this\s+action\s+was\s+performed\s+automatically)"

COMPILED = {g: re.compile(p, re.IGNORECASE) for g, p in GROUPS.items()}
BOT_RX = re.compile(BOT, re.IGNORECASE)
BOT_AUTHORS = {"automoderator"}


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
    ap.add_argument("--sample", type=int, default=0, help="write a validation sample of up to N matches per group")
    ap.add_argument("--seed", type=int, default=1, help="random seed for the validation sample")
    a = ap.parse_args()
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
    seen, matched, pool = set(), [], defaultdict(list)  # pool: group -> matches kept for the validation sample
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
        if str(rec.get("author") or "").lower() in BOT_AUTHORS or BOT_RX.search(txt):
            bots += 1
            continue
        c = counts[(m, kind)]
        c["texts"] += 1
        found = {g: rx.search(txt) for g, rx in COMPILED.items()}
        hits = [g for g, mt in found.items() if mt]
        for g in hits:
            c[g] += 1
        if hits:
            c["any_group"] += 1
            matched.append({"id": rid, "month": m, "kind": kind, "groups": ";".join(hits)})
            if a.sample:
                for g in hits:
                    pool[g].append({"group": g, "id": rid, "month": m, "kind": kind, "groups": ";".join(hits),
                                    "match": found[g].group(0), "text": " | ".join(txt.split("\n"))[:1500]})

    if not counts:
        raise SystemExit("No texts read: check --derived or --files")
    rows = [{"month": m, "kind": k, "texts": c["texts"], "any_group": c["any_group"],
             **{g: c[g] for g in GROUPS}} for (m, k), c in sorted(counts.items())]
    df = pd.DataFrame(rows)
    df.to_csv(out / "monthly_mentions.csv", index=False)
    pd.DataFrame(matched).to_csv(work / "matched_ids.csv", index=False)
    if a.sample:
        rng = random.Random(a.seed)
        sample = [r for g in GROUPS for r in rng.sample(pool[g], min(a.sample, len(pool[g])))]
        vs = pd.DataFrame(sample, columns=["group", "id", "month", "kind", "groups", "match", "text"])
        vs["relevant"], vs["note"] = "", ""
        vs.to_csv(work / "validation_sample.csv", index=False, encoding="utf-8-sig")   # utf-8-sig: opens cleanly in Excel
        print(f"  wrote {len(vs)} rows to {work / 'validation_sample.csv'} (contains Reddit text: keep out of Git)")
    info = {"run_at": datetime.now(timezone.utc).isoformat(timespec="seconds"), "source": source,
            "groups": GROUPS, "bot_pattern": BOT, "bot_texts_dropped": bots,
            "texts": int(df.texts.sum()), "matched": int(df.any_group.sum()),
            "months": [df.month.min(), df.month.max()]}
    (out / "run_info.json").write_text(json.dumps(info, indent=2), encoding="utf-8")
    print(f"  {bots:,} bot texts dropped")
    print(f"  {info['texts']:,} texts, {info['matched']:,} matching ({df.month.min()} to {df.month.max()})")
    print(f"  wrote {out / 'monthly_mentions.csv'}")


if __name__ == "__main__":
    main()
