"""Stage 2: pseudonymous user activity tables, for the user-level and network analysis.

    python scripts/02_user_activity.py --create-key                                  # once: makes the pseudonym key
    python scripts/02_user_activity.py --subreddits antiai technology accelerate     # small test first
    python scripts/02_user_activity.py                                               # all subreddits (resumable)

Run 01_ai_filter.py first: this script takes the AI flags from its flag files, and only counts the posts
and comments that 01 kept (so bot accounts and months before a subreddit's series start are left out
here too). Templates found by 01b_bot_texts.py are not counted as AI matches.

Pseudonyms: each username becomes "u" + 16 hex characters, a keyed hash (HMAC-SHA256) with a secret key
kept in <private_root>/pseudonym_key.bin on the external drive. The same user gets the same pseudonym in
every subreddit and every run, but without the key nobody can link a pseudonym to a username, even with a
list of usernames. Usernames are never written. The key is made once with --create-key and never
overwritten: if it were lost or replaced, every pseudonym would change. Back it up (a second copy on the
drive or a password manager), never to GitHub or OneDrive.

Output (on the laptop: <work_root>/users/, outside OneDrive and Git; back it up to the drive):
  user_month/<subreddit>.parquet   one row per user, subreddit and month: posts, comments, AI-matched
                                   posts and comments, comments in AI threads, posts and comments made
                                   as a moderator (distinguished = "moderator")
  user_thread/<subreddit>.parquet  for --thread-subs only: one row per user and thread commented in
                                   (comments, first month), for the thread co-participation networks
  threads/<subreddit>.parquet      for --thread-subs only: one row per thread (post): month, author's
                                   pseudonym, flair, whether it is an AI thread
  crossposts.parquet               every crosspost in the sample: post, subreddit, month, author's
                                   pseudonym, parent post and the parent's subreddit (blank when the
                                   parent is outside the 150 subreddits)
  built/<subreddit>.json           what each subreddit was built with (skipped next time if unchanged)
  runs/<YYYYMMDD_HHMMSS>/run_info.json
<outputs_root>/users/summary.csv   per subreddit: rows, distinct users, posts and comments counted, and the
                                   share by [deleted] authors (not linkable). Aggregates only, no IDs.

Window: Nov 2021 to Oct 2026 by default (--start, --end).
"""
from __future__ import annotations

import argparse
import hashlib
import hmac
import json
import os
import subprocess
import sys
from datetime import datetime
from pathlib import Path

import numpy as np
import pandas as pd
import pyarrow as pa
import pyarrow.compute as pc
import pyarrow.parquet as pq
from tqdm import tqdm

from common import REPO, is_bot, load_bot_ids, load_paths, load_subreddits, norm_sub, parquet_files, read_columns

COLS = {
    "submissions": ["id", "created_utc", "author", "distinguished", "link_flair_text", "crosspost_parent"],
    "comments": ["id", "created_utc", "author", "distinguished", "link_id"],
}
DELETED = {"[deleted]", "[removed]", ""}
THREAD_SUBS = ["antiai", "technology", "accelerate"]
VERSION = 1            # a change rebuilds every subreddit
KEY_NAME = "pseudonym_key.bin"
COUNT_COLS = ["posts", "comments", "ai_posts", "ai_comments", "comments_in_ai_threads", "mod_posts", "mod_comments"]


# --------------------------------------------------------------------------- pseudonyms

def load_key(private_root: Path | None, create: bool) -> bytes:
    if private_root is None:
        raise SystemExit("private_root is not set in config/paths.yaml (the folder on the external drive for the key)")
    path = Path(private_root) / KEY_NAME
    if path.exists():
        key = path.read_bytes()
        if len(key) < 32:
            raise SystemExit(f"{path} is shorter than 32 bytes: not a key made by this script")
        if create:
            print(f"Key already exists at {path}; using it (it is never overwritten).")
        return key
    if not create:
        raise SystemExit(f"No pseudonym key at {path}. Is the external drive connected? If this is the first run, "
                         "make the key with --create-key (once only: a new key changes every pseudonym).")
    path.parent.mkdir(parents=True, exist_ok=True)
    key = os.urandom(32)
    path.write_bytes(key)
    print(f"Made a new pseudonym key at {path}. Back it up now (a second copy on the drive or a password "
          "manager); never put it on GitHub or OneDrive.")
    return key


def fingerprint(key: bytes) -> str:
    """Identifies the key in build records without revealing it."""
    return hashlib.sha256(b"fingerprint:" + key).hexdigest()[:12]


class Pseudonyms:
    """username -> 'u' + 16 hex characters (HMAC-SHA256 with the secret key, first 64 bits), cached."""

    def __init__(self, key: bytes):
        self.key, self.cache = key, {}

    def of(self, names: np.ndarray) -> np.ndarray:
        uniq, inv = np.unique(names.astype(str), return_inverse=True)
        out = np.empty(len(uniq), dtype=object)
        for i, n in enumerate(uniq):
            p = self.cache.get(n)
            if p is None:
                p = "u" + hmac.new(self.key, n.encode("utf-8"), hashlib.sha256).hexdigest()[:16]
                self.cache[n] = p
            out[i] = p
        return out[inv]


# --------------------------------------------------------------------------- months as integers
# Months are kept as integers (months since Jan 1970) while counting, which is far faster to group than
# "YYYY-MM" strings, and written out as "YYYY-MM" at the end.

def month_index(created_utc: np.ndarray) -> np.ndarray:
    return created_utc.astype("datetime64[s]").astype("datetime64[M]").astype("int64").astype("int32")


def index_of(month: str) -> int:
    y, m = month.split("-")
    return (int(y) - 1970) * 12 + int(m) - 1


def as_month(idx) -> pd.Series:
    idx = pd.Series(idx)
    labels = {i: f"{1970 + i // 12}-{i % 12 + 1:02d}" for i in idx.dropna().unique().astype(int)}
    return idx.map(labels)


# --------------------------------------------------------------------------- one subreddit

class IdFlag:
    """Which ids have a flag set, from 01's flag file. Holds whichever side is smaller (in AI communities most
    comments are in AI threads), so memory stays bounded."""

    def __init__(self, ids: pa.ChunkedArray, flag: pa.ChunkedArray):
        flag = pc.fill_null(flag, False)
        n_true = pc.sum(flag).as_py() or 0
        self.invert = n_true > len(ids) / 2
        side = pc.invert(flag) if self.invert else flag
        self.ids = ids.filter(side).combine_chunks()

    def of(self, ids: pa.Array) -> np.ndarray:
        hit = pc.is_in(ids, value_set=self.ids).to_numpy(zero_copy_only=False)
        return ~hit if self.invert else hit


def flag_sets(flags_dir: Path, s: str, templates: set[str]) -> dict[str, dict[str, IdFlag] | None]:
    """AI matches and comments in AI threads, from 01's flag files. Templates found by 01b are not AI."""
    out = {}
    tmpl = pa.array(sorted(templates)) if templates else None
    for kind in ("submissions", "comments"):
        f = flags_dir / f"{s}_{kind}.parquet"
        if not f.exists():
            out[kind] = None
            continue
        t = pq.read_table(f, columns=["id", "ai", "in_ai_thread"])
        ai = t["ai"]
        if tmpl is not None:
            ai = pc.and_(pc.fill_null(ai, False), pc.invert(pc.is_in(t["id"], value_set=tmpl)))
        out[kind] = {"ai": IdFlag(t["id"], ai), "in_thread": IdFlag(t["id"], t["in_ai_thread"])}
    return out


def process_subreddit(row: dict, derived: Path, flags_dir: Path, users: Path, pseud: Pseudonyms,
                      templates: set[str], start: str, end: str, threads_wanted: bool) -> dict:
    sub = row["subreddit"]
    s = norm_sub(sub)
    sets = flag_sets(flags_dir, s, templates)
    series_start = (row.get("series_start") or "").strip()
    first = max(start, series_start) if series_start else start
    first_i, end_i = index_of(first), index_of(end)
    parts, thread_parts, thread_rows, xposts = [], [], [], []
    stats = {"subreddit": sub, "posts": 0, "comments": 0, "deleted_posts": 0, "deleted_comments": 0}

    for kind in ("submissions", "comments"):
        files = parquet_files(derived, sub, kind)
        if not files or sets.get(kind) is None:
            continue
        k = "posts" if kind == "submissions" else "comments"
        for _, f in tqdm(files, desc=f"  {kind:11}", unit="file", leave=False, dynamic_ncols=True):
            t = read_columns(f, COLS[kind])
            if len(t) == 0:
                continue
            mon = month_index(t["created_utc"].to_numpy(zero_copy_only=False).astype("int64"))
            # as 01 does: inside the window and series start, bot accounts left out
            keep = (mon >= first_i) & (mon <= end_i)
            if not keep.any():
                continue
            idx = pa.array(np.flatnonzero(keep))
            t, mon = t.take(idx), mon[keep]
            author = t["author"].to_pandas().fillna("")
            bot = is_bot(author)
            if bot.any():
                ok = np.flatnonzero(~bot)
                t, mon, author = t.take(pa.array(ok)), mon[ok], author.iloc[ok].reset_index(drop=True)
            gone = author.isin(DELETED).to_numpy()       # [deleted] authors: counted, not linkable
            stats[f"deleted_{k}"] += int(gone.sum())
            stats[k] += len(t)
            if gone.all():
                continue
            ok = np.flatnonzero(~gone)
            t, mon, author = t.take(pa.array(ok)), mon[ok], author.iloc[ok].to_numpy()
            user = pseud.of(author)
            ai = sets[kind]["ai"].of(t["id"])
            mod = pc.fill_null(pc.equal(t["distinguished"], "moderator"), False).to_numpy(zero_copy_only=False)
            df = pd.DataFrame({"user": user, "month": mon})
            if kind == "submissions":
                df["posts"], df["ai_posts"], df["mod_posts"] = 1, ai.astype(int), mod.astype(int)
                ids = t["id"].to_numpy(zero_copy_only=False)
                if threads_wanted:
                    thread_rows.append(pd.DataFrame({
                        "thread": ids, "month": mon, "op_user": user,
                        "flair": t["link_flair_text"].to_pandas(), "ai_thread": ai}))
                parent = t["crosspost_parent"].to_pandas()
                has = parent.notna().to_numpy() & (parent.fillna("") != "").to_numpy()
                if has.any():
                    xposts.append(pd.DataFrame({"post": ids[has], "subreddit": sub, "month": mon[has],
                                                "user": user[has],
                                                "parent": parent[has].str.removeprefix("t3_").to_numpy()}))
            else:
                in_thread = sets[kind]["in_thread"].of(t["id"])
                df["comments"], df["ai_comments"] = 1, ai.astype(int)
                df["comments_in_ai_threads"], df["mod_comments"] = in_thread.astype(int), mod.astype(int)
                if threads_wanted:
                    link = pc.fill_null(t["link_id"], "").to_pandas().str.removeprefix("t3_").to_numpy()
                    ut = pd.DataFrame({"user": user, "thread": link, "month": mon, "comments": 1})
                    thread_parts.append(ut.groupby(["user", "thread"], sort=False)
                                        .agg(comments=("comments", "sum"), first_month=("month", "min")).reset_index())
            parts.append(df.groupby(["user", "month"], sort=False).sum(numeric_only=True).reset_index())

    # combine the per-file pieces
    if parts:
        um = pd.concat(parts, ignore_index=True)
        for c in COUNT_COLS:
            if c not in um:
                um[c] = 0
        um = um.fillna(0).groupby(["user", "month"], sort=True)[COUNT_COLS].sum().astype("int32").reset_index()
        um["month"] = as_month(um["month"])
        um.insert(1, "subreddit", sub)
    else:
        um = pd.DataFrame(columns=["user", "subreddit", "month", *COUNT_COLS])
    (users / "user_month").mkdir(parents=True, exist_ok=True)
    um.to_parquet(users / "user_month" / f"{s}.parquet", index=False)
    stats["rows"], stats["users"] = len(um), int(um["user"].nunique()) if len(um) else 0

    if threads_wanted:
        for name, frames, keys in (("user_thread", thread_parts, ["user", "thread"]), ("threads", thread_rows, None)):
            (users / name).mkdir(parents=True, exist_ok=True)
            if not frames:
                pd.DataFrame().to_parquet(users / name / f"{s}.parquet")
                continue
            d = pd.concat(frames, ignore_index=True)
            if keys:
                d = d.groupby(keys).agg(comments=("comments", "sum"), first_month=("first_month", "min")).reset_index()
                d["comments"] = d["comments"].astype("int32")
                d["first_month"] = as_month(d["first_month"])
                d.insert(2, "subreddit", sub)
            else:
                d["month"] = as_month(d["month"])
                d.insert(1, "subreddit", sub)
            d.to_parquet(users / name / f"{s}.parquet", index=False)
        stats["threads"] = int(sum(len(x) for x in thread_rows))

    # check: the same posts and comments as 01's monthly counts, deleted authors included
    mf = flags_dir.parent / "monthly" / f"{s}.csv"
    if mf.exists():
        m = pd.read_csv(mf)
        m = m[(m["month"] >= first) & (m["month"] <= end)]
        stats["matches_01"] = bool(int(m["submissions"].sum()) == stats["posts"]
                                   and int(m["comments"].sum()) == stats["comments"])
        if not stats["matches_01"]:
            tqdm.write(f"  r/{sub}: WARNING counts differ from 01_ai_filter.py's monthly table "
                       f"(posts {stats['posts']:,} vs {int(m['submissions'].sum()):,}, comments "
                       f"{stats['comments']:,} vs {int(m['comments'].sum()):,}); was 01 run on the same data?")

    (users / "crossposts").mkdir(parents=True, exist_ok=True)
    xp = pd.concat(xposts, ignore_index=True) if xposts else pd.DataFrame(
        columns=["post", "subreddit", "month", "user", "parent"])
    if len(xp):
        xp["month"] = as_month(xp["month"])
    xp.to_parquet(users / "crossposts" / f"{s}.parquet", index=False)
    stats["crossposts"] = len(xp)
    return stats


def resolve_crossposts(users: Path, flags_dir: Path, rows: list[dict]) -> pd.DataFrame:
    """Joins every subreddit's crossposts and finds each parent post's subreddit within the sample."""
    files = sorted((users / "crossposts").glob("*.parquet"))
    xp = pd.concat([pd.read_parquet(f) for f in files], ignore_index=True) if files else pd.DataFrame()
    if xp.empty:
        return xp
    want = pa.array(sorted(set(xp["parent"])))
    where = {}
    for r in rows:
        f = flags_dir / f"{norm_sub(r['subreddit'])}_submissions.parquet"
        if f.exists():
            ids = pq.read_table(f, columns=["id"])["id"]
            for i in ids.filter(pc.is_in(ids, value_set=want)).to_pylist():
                where[i] = r["subreddit"]
    xp["parent_subreddit"] = xp["parent"].map(where)
    return xp


# --------------------------------------------------------------------------- main

def git_version() -> str:
    try:
        return subprocess.run(["git", "rev-parse", "--short", "HEAD"], cwd=REPO, capture_output=True,
                              text=True).stdout.strip() or "unknown"
    except OSError:
        return "unknown"


def main() -> None:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--subreddits", nargs="+", help="only these (default: all with include = yes)")
    ap.add_argument("--thread-subs", nargs="+", default=THREAD_SUBS,
                    help=f"subreddits that also get the thread tables (default: {' '.join(THREAD_SUBS)})")
    ap.add_argument("--start", default="2021-11", help="first month (YYYY-MM)")
    ap.add_argument("--end", default="2026-10", help="last month (YYYY-MM)")
    ap.add_argument("--create-key", action="store_true", help="make the pseudonym key if there is none (once)")
    ap.add_argument("--redo", action="store_true", help="rebuild subreddits already built")
    ap.add_argument("--config")
    args = ap.parse_args()

    paths = load_paths(args.config)
    key = load_key(paths.get("private_root"), args.create_key)
    fp = fingerprint(key)
    work = paths["work_root"]
    flags_dir = work / "ai_filter" / "flags"
    users = work / "users"
    rows = load_subreddits(only=args.subreddits)
    thread_subs = {norm_sub(x) for x in args.thread_subs}
    templates = load_bot_ids(work)
    started = datetime.now()
    pseud = Pseudonyms(key)
    print(f"{len(rows)} subreddits, {args.start} to {args.end}; thread tables for {', '.join(sorted(thread_subs))}; "
          f"key {fp}; {len(templates):,} template ids from 01b")

    done = []
    for r in tqdm(rows, desc="Subreddits", unit="sub", dynamic_ncols=True):
        s = norm_sub(r["subreddit"])
        flags = [flags_dir / f"{s}_{k}.parquet" for k in ("submissions", "comments")]
        if not any(f.exists() for f in flags):
            tqdm.write(f"  r/{r['subreddit']}: no flag files from 01_ai_filter.py; skipped")
            continue
        info = {"version": VERSION, "key": fp, "start": args.start, "end": args.end,
                "threads": s in thread_subs, "templates": len(templates),
                "flags_mtime": max(int(f.stat().st_mtime) for f in flags if f.exists())}
        built = users / "built" / f"{s}.json"
        if built.exists() and not args.redo:
            old = json.loads(built.read_text())
            if {k: old.get(k) for k in info} == info:
                done.append(old["stats"])
                continue
            tqdm.write(f"  r/{r['subreddit']}: inputs or settings changed; rebuilding")
        pseud.cache.clear()                     # bounded memory: one subreddit's usernames at a time
        stats = process_subreddit(r, paths["derived_root"], flags_dir, users, pseud, templates,
                                  args.start, args.end, s in thread_subs)
        stats["category"] = r.get("category", "")
        built.parent.mkdir(parents=True, exist_ok=True)
        built.write_text(json.dumps({**info, "built": datetime.now().isoformat(timespec="seconds"),
                                     "stats": stats}, indent=2))
        done.append(stats)
        tqdm.write(f"  r/{r['subreddit']}: {stats['rows']:,} user-months, {stats['users']:,} users")

    xp = resolve_crossposts(users, flags_dir, load_subreddits())
    if not xp.empty:
        xp.to_parquet(users / "crossposts.parquet", index=False)

    summary = pd.DataFrame(done)
    if not summary.empty:
        summary["deleted_share"] = ((summary.deleted_posts + summary.deleted_comments)
                                    / (summary.posts + summary.comments).where(lambda x: x > 0)).round(4)
        out_dir = paths.get("outputs_root", REPO / "outputs") / "users"
        out_dir.mkdir(parents=True, exist_ok=True)
        summary.to_csv(out_dir / "summary.csv", index=False)
        summary.to_csv(users / "summary.csv", index=False)

    run_dir = users / "runs" / started.strftime("%Y%m%d_%H%M%S")
    run_dir.mkdir(parents=True, exist_ok=True)
    (run_dir / "run_info.json").write_text(json.dumps({
        "started": started.isoformat(timespec="seconds"), "finished": datetime.now().isoformat(timespec="seconds"),
        "command": sys.argv, "code_version": git_version(), "version": VERSION, "key_fingerprint": fp,
        "window": [args.start, args.end], "thread_subs": sorted(thread_subs),
        "subreddits": len(done), "crossposts": len(xp)}, indent=2))
    print(f"Done: {len(done)} subreddits in {users}; {len(xp):,} crossposts "
          f"({int(xp['parent_subreddit'].notna().sum()) if len(xp) else 0:,} with the parent in the sample)")


if __name__ == "__main__":
    main()
