"""Bot and template texts among the AI matches: find them, and correct the counts without the drive.

    python scripts/01b_bot_texts.py                      # find them and write adjusted counts (minutes)
    python scripts/01b_bot_texts.py --min-repeats 25     # stricter or looser template rule

The AI filter (01_ai_filter.py) leaves bots out of the active-user counts but not out of the AI
match counts. AutoModerator's reply on every r/ChatGPT post mentions ChatGPT, so r/ChatGPT's AI
share includes thousands of them. The flag files hold no authors, so this script finds bot texts
by their wording, in the AI working set from 05_ai_texts.py (laptop):

  rule "bot text"   the usual wording: "I am a bot", "this action was performed automatically",
                    "contact the moderators of this subreddit", ...
  rule "template"   the same text, at least --min-words words long, posted at least --min-repeats
                    times in one subreddit (after removing u/ mentions, links, numbers and case).
                    Moderator templates and copypasta, not discussion.

Downstream scripts (04_term_counts.py, 06_issue_counts.py, 09_topics.py) skip these texts
automatically once this has run. Rerun them afterwards.

Output, one folder per run: <work_root>/bots/runs/<id>/ and latest/; the CSVs are also copied to
<repo>/outputs/bots/ (OneDrive, outside Git):
  bot_ids.parquet               id, subreddit, kind, month, in_ai_thread, rule (laptop only)
  bot_templates.csv             each bot wording or template: subreddit, rule, matches, months,
                                an example (first 300 characters). Read these before using the counts
  monthly_counts_adjusted.csv   monthly_counts.csv with the bot AI matches taken out of ai_submissions,
                                ai_comments, ai_comments_outside_ai_threads, comments_in_ai_threads,
                                submissions and comments; plus bot_ai_posts and bot_ai_comments.
                                Also copied to <repo>/outputs/ai_filter/latest/, where 07_figures.R
                                uses it in place of monthly_counts.csv
  run_info.json

Limits: only AI-matched texts are in the working set. Bot comments that do not mention AI stay in
the comment totals, and comments in threads started by a bot post still count as in AI threads.
The full fix (leave bot authors out of every count) is in the next run of 01_ai_filter.py.
"""
from __future__ import annotations

import argparse
import json
import re
import shutil
import subprocess
import sys
from datetime import datetime

import pandas as pd
import pyarrow.parquet as pq
from tqdm import tqdm

from common import BOT_TEXT_RE, REPO, load_paths, load_subreddits, norm_sub

NORM_DROP = re.compile(r"(?i)(?<![\w/])/?u/[\w-]+|https?://\S+|www\.\S+|&#x200b;|[0-9]+")
NONWORD = re.compile(r"[^a-z ]+")
SPACES = re.compile(r"\s+")


def normalise(text: str) -> str:
    t = NORM_DROP.sub(" ", (text or "").lower())
    return SPACES.sub(" ", NONWORD.sub(" ", t)).strip()


def git_version() -> str:
    try:
        r = subprocess.run(["git", "-C", str(REPO), "describe", "--always", "--dirty"],
                           capture_output=True, text=True, timeout=10)
        return r.stdout.strip() or "unknown"
    except (OSError, subprocess.SubprocessError):
        return "unknown"


def main() -> None:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--min-repeats", type=int, default=25, help="template rule: times the same text appears (default 25)")
    ap.add_argument("--min-words", type=int, default=12, help="template rule: minimum length in words (default 12)")
    ap.add_argument("--config")
    args = ap.parse_args()

    started = datetime.now()
    cfg = load_paths(args.config)
    work = cfg["work_root"]
    texts = work / "ai_texts"

    found = []
    for row in tqdm(load_subreddits(), desc="Scanning AI texts", unit="subreddit"):
        sub, s = row["subreddit"], norm_sub(row["subreddit"])
        for kind in ("submissions", "comments"):
            f = texts / f"{s}_{kind}.parquet"
            if not f.exists():
                continue
            df = pq.read_table(f, columns=["id", "month", "ai", "in_ai_thread", "text"]).to_pandas()
            df = df[df["ai"]]
            if df.empty:
                continue
            bot = df["text"].fillna("").str.contains(BOT_TEXT_RE)
            norm = df["text"].map(normalise)
            long_enough = norm.str.count(" ") + 1 >= args.min_words
            repeats = norm.map(norm.value_counts())
            template = long_enough & (repeats >= args.min_repeats) & ~bot
            hit = df[bot | template].assign(subreddit=sub, kind=kind,
                                            rule=["bot text" if b else "template" for b in bot[bot | template]],
                                            norm=norm[bot | template])
            if len(hit):
                found.append(hit)

    cols = ["id", "subreddit", "kind", "month", "in_ai_thread", "rule"]
    bots = pd.concat(found, ignore_index=True) if found else pd.DataFrame(columns=cols + ["text", "norm"])
    print(f"{len(bots):,} bot or template texts among the AI matches "
          f"({(bots['rule'] == 'bot text').sum():,} by wording, {(bots['rule'] == 'template').sum():,} repeated templates)")

    # one row per wording or template, to read by hand
    key = bots["norm"].str.slice(0, 120)
    templates = (bots.assign(key=key)
                 .groupby(["subreddit", "rule", "key"])
                 .agg(matches=("id", "size"), first_month=("month", "min"), last_month=("month", "max"),
                      example=("text", lambda x: (x.iloc[0] or "")[:300].replace("\n", " ")))
                 .reset_index().drop(columns="key").sort_values("matches", ascending=False))

    # adjusted monthly counts
    mc_path = work / "ai_filter" / "latest" / "monthly_counts.csv"
    adjusted = None
    if mc_path.exists():
        mc = pd.read_csv(mc_path, encoding="utf-8-sig")
        b = bots.assign(posts=(bots["kind"] == "submissions").astype(int),
                        comm=(bots["kind"] == "comments").astype(int),
                        in_thread=((bots["kind"] == "comments") & bots["in_ai_thread"]).astype(int),
                        outside=((bots["kind"] == "comments") & ~bots["in_ai_thread"]).astype(int))
        g = b.groupby(["subreddit", "month"])[["posts", "comm", "in_thread", "outside"]].sum().reset_index()
        adjusted = mc.merge(g, on=["subreddit", "month"], how="left").fillna({"posts": 0, "comm": 0, "in_thread": 0, "outside": 0})
        for col, minus in (("ai_submissions", "posts"), ("submissions", "posts"), ("ai_comments", "comm"),
                           ("comments", "comm"), ("comments_in_ai_threads", "in_thread"),
                           ("ai_comments_outside_ai_threads", "outside")):
            adjusted[col] = (adjusted[col] - adjusted[minus]).clip(lower=0).astype(int)
        adjusted = adjusted.rename(columns={"posts": "bot_ai_posts", "comm": "bot_ai_comments"}).drop(columns=["in_thread", "outside"])
        adjusted[["bot_ai_posts", "bot_ai_comments"]] = adjusted[["bot_ai_posts", "bot_ai_comments"]].astype(int)
        unmatched = len(g.merge(mc[["subreddit", "month"]], how="left", indicator=True).query("_merge == 'left_only'"))
        if unmatched:
            print(f"  note: {unmatched} subreddit-months with bot texts are not in monthly_counts.csv")
    else:
        print(f"  {mc_path} not found: no adjusted counts written (run 01_ai_filter.py)")

    root = work / "bots"
    run_id = started.strftime("%Y%m%d_%H%M%S")
    run_dir, n = root / "runs" / run_id, 2
    while run_dir.exists():
        run_dir, n = root / "runs" / f"{run_id}_{n}", n + 1
    run_dir.mkdir(parents=True)
    bots[cols].to_parquet(run_dir / "bot_ids.parquet", index=False)
    templates.to_csv(run_dir / "bot_templates.csv", index=False, encoding="utf-8-sig")
    if adjusted is not None:
        adjusted.to_csv(run_dir / "monthly_counts_adjusted.csv", index=False, encoding="utf-8")
    by_sub = bots.groupby(["subreddit", "kind"]).size().unstack(fill_value=0)
    (run_dir / "run_info.json").write_text(json.dumps({
        "run_id": run_dir.name, "started": started.isoformat(timespec="seconds"),
        "finished": datetime.now().isoformat(timespec="seconds"), "command": sys.argv,
        "code_version": git_version(), "min_repeats": args.min_repeats, "min_words": args.min_words,
        "bot_texts": int(len(bots)), "by_rule": bots["rule"].value_counts().to_dict(),
        "by_subreddit": {s: {k: int(v) for k, v in r.items()} for s, r in by_sub.iterrows()}}, indent=2))

    shared = cfg.get("outputs_root", REPO / "outputs")
    latest = root / "latest"
    shutil.rmtree(latest, ignore_errors=True)
    shutil.copytree(run_dir, latest)
    for dest in (shared / "bots" / "runs" / run_dir.name, shared / "bots" / "latest"):
        dest.mkdir(parents=True, exist_ok=True)
        for f in run_dir.iterdir():
            if f.suffix != ".parquet":
                shutil.copy2(f, dest / f.name)
    if adjusted is not None:
        (shared / "ai_filter" / "latest").mkdir(parents=True, exist_ok=True)
        shutil.copy2(run_dir / "monthly_counts_adjusted.csv", shared / "ai_filter" / "latest" / "monthly_counts_adjusted.csv")

    print("\nMost bot texts by subreddit:")
    top = bots["subreddit"].value_counts().head(8)
    for s_, v in top.items():
        print(f"  r/{s_}: {v:,}")
    print(f"\n-> {run_dir} (copied to {latest} and {shared / 'bots'})\n"
          "Read bot_templates.csv, then rerun 04_term_counts.py and 06_issue_counts.py (they now skip these texts).")


if __name__ == "__main__":
    main()
