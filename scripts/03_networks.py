"""Stage 3: network inputs from 02's user tables: activity tiers, subreddit overlap, breadth, thread co-participation.

    python scripts/03_networks.py --subreddits antiai technology accelerate jobs ChatGPT    # small test first
    python scripts/03_networks.py                                                            # everything

Run 02_user_activity.py first. Quarters are calendar quarters (2025Q2 = Apr-Jun 2025); the window's first and
last quarters are partial (Nov-Dec 2021, Oct 2026) and marked partial = True in the outputs.

1. Activity tiers. Each user in each subreddit and quarter, by items (posts + comments):
     one-off      1 item
     occasional   2-4 items, or --regular or more within a single month (a burst in one viral thread)
     regular      --regular (default 5) or more, in at least --min-months (default 2) of the quarter's months
   The same tiers on AI-matched items only (tier_ai) for the robustness version.
2. Subreddit overlap (the subreddit projection of the bipartite user x subreddit graph): for each quarter and
   pair of subreddits, the users active in both, and Jaccard similarity. Three versions: all activity, regulars
   only, AI-matched activity only.
3. Breadth (for bridging): for each user and quarter, how many subreddits and community types they were active
   in, and how evenly their items spread across types (normalized entropy).
4. Thread co-participation, inside each --thread-subs subreddit (default r/antiai, r/technology, r/accelerate),
   by quarter: two regulars are linked when they commented in the same thread. Each thread adds 1/(n-1) to the
   pair, n = everyone who commented in it (fractional weights, Newman 2001), so megathreads count for little;
   shared_threads is the plain count. Threads with more than --max-thread-regulars regulars commenting are left
   out of the projection (counted in the summary), and pairs sharing fewer than --min-shared threads dropped.
   A thread belongs to the quarter of its post (or of its first comment when the post is not in the tables).

Outputs on the laptop (pseudonymous; <work_root>/networks/, outside OneDrive and Git):
  user_quarter/<subreddit>.parquet    uid, quarter, posts, comments, ai_posts, ai_comments, mod_items,
                                      months_active, first_quarter (in this subreddit), tier, tier_ai
  breadth.parquet                     uid, quarter, n_subs, n_types, n_subs_regular, n_types_regular, items,
                                      type_spread
  coparticipation/<sub>_<quarter>_edges.csv.gz   user_a, user_b, shared_threads, weight_frac
  coparticipation/<sub>_<quarter>_nodes.csv.gz   user, items, posts, comments, months_active, mod_items,
                                      first_quarter, threads, n_subs, n_types (every regular in the quarter)
  (uid is the pseudonym as a 64-bit number; edge and node files carry the pseudonym itself, for R)
Aggregates (no IDs; <outputs_root>/networks/):
  tiers_summary.csv, subreddit_overlap.csv, breadth_summary.csv, coparticipation_summary.csv, run_info.json
"""
from __future__ import annotations

import argparse
import json
import subprocess
import sys
from datetime import datetime
from pathlib import Path

import numpy as np
import pandas as pd
import scipy.sparse as sp
from tqdm import tqdm

from common import (REPO, load_paths, load_subreddits, month_int, norm_sub, quarter_index, quarter_label,
                    quarter_of_month, read_with_uids, uid_str)

THREAD_SUBS = ["antiai", "technology", "accelerate"]
TIERS = ["one-off", "occasional", "regular"]
VERSION = 1


def tier_of(items: np.ndarray, months_active: np.ndarray, regular: int, min_months: int) -> np.ndarray:
    t = np.where(items >= 2, 1, 0)
    t = np.where((items >= regular) & (months_active >= min_months), 2, t)
    out = np.array(TIERS, dtype=object)[t]
    out[items == 0] = None
    return out


def user_quarters(um: pd.DataFrame, regular: int, min_months: int) -> pd.DataFrame:
    """02's user x month rows for one subreddit -> user x quarter with tiers."""
    d = pd.DataFrame({"uid": um["uid"].to_numpy(), "month": month_int(um["month"])})
    d["quarter"] = quarter_of_month(d["month"])
    for c in ("posts", "comments", "ai_posts", "ai_comments"):
        d[c] = um[c].to_numpy(np.int32)
    d["mod_items"] = (um["mod_posts"] + um["mod_comments"]).to_numpy(np.int32)
    d["items"] = d.posts + d.comments
    d["ai_items"] = d.ai_posts + d.ai_comments
    d["ai_month"] = (d.ai_items > 0).astype(np.int8)
    g = d.groupby(["uid", "quarter"], sort=True)
    q = g[["posts", "comments", "ai_posts", "ai_comments", "mod_items", "items", "ai_items"]].sum()
    q["months_active"] = g.size().astype(np.int8)
    q["ai_months"] = g["ai_month"].sum().astype(np.int8)
    q = q.reset_index()
    q["first_quarter"] = q.groupby("uid")["quarter"].transform("min").astype(np.int32)
    q["tier"] = tier_of(q["items"].to_numpy(), q["months_active"].to_numpy(), regular, min_months)
    q["tier_ai"] = tier_of(q["ai_items"].to_numpy(), q["ai_months"].to_numpy(), regular, min_months)
    return q.drop(columns=["ai_months"])


def overlap(pairs: pd.DataFrame, subs: list[str], quarter: int, version: str) -> pd.DataFrame:
    """Users shared by each pair of subreddits in one quarter (incidence x its transpose)."""
    if pairs.empty:
        return pd.DataFrame()
    u, ui = np.unique(pairs["uid"].to_numpy(), return_inverse=True)
    b = sp.csr_matrix((np.ones(len(pairs), dtype=np.int32), (ui, pairs["sub"].to_numpy())),
                      shape=(len(u), len(subs)))
    m = (b.T @ b).toarray()
    n = np.diag(m)
    a_, b_ = np.triu_indices(len(subs), k=1)
    keep = (n[a_] > 0) & (n[b_] > 0)
    a_, b_ = a_[keep], b_[keep]
    shared = m[a_, b_]
    return pd.DataFrame({"quarter": quarter_label(quarter), "version": version,
                         "subreddit_a": np.array(subs)[a_], "subreddit_b": np.array(subs)[b_],
                         "users_a": n[a_], "users_b": n[b_], "shared_users": shared,
                         "jaccard": (shared / (n[a_] + n[b_] - shared)).round(5)})


def entropy_spread(d: pd.DataFrame) -> pd.Series:
    """Normalized entropy of each user-quarter's items across community types (0 = all in one type)."""
    tot = d.groupby(["uid", "quarter"])["items"].transform("sum")
    p = d["items"] / tot
    h = (-(p * np.log(p))).groupby([d["uid"], d["quarter"]]).sum()
    k = d.groupby(["uid", "quarter"]).size()
    return (h / np.log(k.where(k > 1))).fillna(0.0).round(4)


def coparticipation(s: str, users: Path, uq: pd.DataFrame, args, out_dir: Path, breadth: pd.DataFrame | None
                    ) -> list[dict]:
    ut_f, th_f = users / "user_thread" / f"{s}.parquet", users / "threads" / f"{s}.parquet"
    if not ut_f.exists():
        tqdm.write(f"  r/{s}: no user_thread table from 02 (was it in --thread-subs?); no co-participation")
        return []
    ut = read_with_uids(ut_f, ["user", "thread", "comments", "first_month"])
    if ut.empty:
        return []
    ut["fm"] = month_int(ut["first_month"])
    # thread quarter: the post's month, else the first comment's
    tq = ut.groupby("thread")["fm"].min()
    if th_f.exists():
        th = pd.read_parquet(th_f, columns=["thread", "month"])
        if len(th):
            tq.update(pd.Series(month_int(th["month"]), index=th["thread"].to_numpy()))
    ut = ut.join((tq // 3).astype(np.int32).rename("quarter"), on="thread")
    n_all = ut.groupby("thread").size().rename("n_all")
    ut = ut.join(n_all, on="thread")
    reg = uq.loc[uq.tier == "regular", ["uid", "quarter"]].assign(regular=True)
    ut = ut.merge(reg, on=["uid", "quarter"], how="left")
    ut["regular"] = ut["regular"].fillna(False).astype(bool)
    rows = []
    for q, d in ut.groupby("quarter"):
        r = d[d.regular]
        n_reg = r.groupby("thread").size()
        capped = n_reg[n_reg > args.max_thread_regulars].index if args.max_thread_regulars else pd.Index([])
        use = r[~r.thread.isin(capped) & r.thread.map(n_reg).ge(2) & r.n_all.gt(1)]
        stats = {"subreddit": s, "quarter": quarter_label(q), "threads": int(d.thread.nunique()),
                 "comments": int(d.comments.sum()), "commenters": int(d.uid.nunique()),
                 "regulars_commenting": int(r.uid.nunique()),
                 "regular_comment_share": round(float(r.comments.sum() / max(d.comments.sum(), 1)), 4),
                 "threads_capped": len(capped),
                 "comments_in_capped_threads_share": round(float(d.loc[d.thread.isin(capped), "comments"].sum()
                                                                 / max(d.comments.sum(), 1)), 4),
                 "threads_projected": int(use.thread.nunique())}
        nodes_u = np.unique(r.uid.to_numpy())
        if len(use):
            u_ix = pd.Index(nodes_u)
            t_codes, t_uniq = pd.factorize(use.thread)
            w = (1.0 / (use.groupby("thread").n_all.first() - 1)).reindex(t_uniq).to_numpy()
            b = sp.csr_matrix((np.ones(len(use)), (u_ix.get_indexer(use.uid), t_codes)),
                              shape=(len(u_ix), len(t_uniq)))
            shared = sp.triu(b @ b.T, k=1).tocsr()
            frac = sp.triu(b @ sp.diags(w) @ b.T, k=1).tocsr()
            shared.sort_indices()
            frac.sort_indices()
            assert shared.nnz == frac.nnz            # same pairs (every weight is > 0), same order
            shared = shared.tocoo()
            keep = shared.data >= args.min_shared
            ia, ib, ns = shared.row[keep], shared.col[keep], shared.data[keep].astype(np.int32)
            wf = frac.data[keep].round(6)
            edges = pd.DataFrame({"user_a": uid_str(u_ix[ia]), "user_b": uid_str(u_ix[ib]),
                                  "shared_threads": ns, "weight_frac": wf})
        else:
            edges = pd.DataFrame(columns=["user_a", "user_b", "shared_threads", "weight_frac"])
        nodes = uq[(uq.quarter == q) & (uq.tier == "regular")][
            ["uid", "items", "posts", "comments", "months_active", "mod_items", "first_quarter"]].copy()
        nodes = nodes.merge(r.groupby("uid").thread.nunique().rename("threads").reset_index(), on="uid", how="left")
        if breadth is not None:
            nodes = nodes.merge(breadth.loc[breadth.quarter == q, ["uid", "n_subs", "n_types"]], on="uid", how="left")
        nodes["threads"] = nodes["threads"].fillna(0).astype(int)
        nodes["first_quarter"] = nodes["first_quarter"].map(quarter_label)
        nodes.insert(0, "user", uid_str(nodes.pop("uid").to_numpy()))
        stem = f"{s}_{quarter_label(q)}"
        edges.to_csv(out_dir / f"{stem}_edges.csv.gz", index=False)
        nodes.to_csv(out_dir / f"{stem}_nodes.csv.gz", index=False)
        in_edges = len(set(edges.user_a) | set(edges.user_b)) if len(edges) else 0
        stats.update({"nodes": len(nodes), "nodes_with_edges": in_edges, "edges": len(edges),
                      "density": round(2 * len(edges) / (len(nodes) * (len(nodes) - 1)), 6) if len(nodes) > 1 else None})
        rows.append(stats)
    return rows


def git_version() -> str:
    try:
        return subprocess.run(["git", "rev-parse", "--short", "HEAD"], cwd=REPO, capture_output=True,
                              text=True).stdout.strip() or "unknown"
    except OSError:
        return "unknown"


def main() -> None:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--subreddits", nargs="+", help="only these (default: all with include = yes and a 02 table)")
    ap.add_argument("--thread-subs", nargs="+", default=THREAD_SUBS)
    ap.add_argument("--regular", type=int, default=5, help="items in a quarter to count as regular (default 5)")
    ap.add_argument("--min-months", type=int, default=2, help="months of the quarter a regular is active in (2)")
    ap.add_argument("--max-thread-regulars", type=int, default=500,
                    help="leave threads with more regulars commenting than this out of the projection (0 = no cap)")
    ap.add_argument("--min-shared", type=int, default=2, help="threads a pair must share to be linked (2)")
    ap.add_argument("--start", default="2021-11")
    ap.add_argument("--end", default="2026-10")
    ap.add_argument("--config")
    args = ap.parse_args()

    paths = load_paths(args.config)
    work, users = paths["work_root"], paths["work_root"] / "users"
    net = work / "networks"
    out = paths.get("outputs_root", REPO / "outputs") / "networks"
    for d in (net / "user_quarter", net / "coparticipation", out):
        d.mkdir(parents=True, exist_ok=True)
    rows = [r for r in load_subreddits(only=args.subreddits)
            if (users / "user_month" / f"{norm_sub(r['subreddit'])}.parquet").exists()]
    if not rows:
        raise SystemExit(f"No user tables in {users / 'user_month'}: run 02_user_activity.py first")
    started = datetime.now()
    first_q, last_q = (int(quarter_of_month(month_int(pd.Series([m])))[0]) for m in (args.start, args.end))
    partial = {first_q: args.start[5:] not in ("01", "04", "07", "10"),
               last_q: args.end[5:] not in ("03", "06", "09", "12")}
    subs = [norm_sub(r["subreddit"]) for r in rows]
    cat = {norm_sub(r["subreddit"]): r.get("category", "") for r in rows}
    display = [r["subreddit"] for r in rows]
    types = sorted(set(cat.values()))
    print(f"{len(rows)} subreddits; regular = {args.regular}+ items in {args.min_months}+ months of a quarter")

    # 1. tiers, per subreddit
    tier_rows, keep = [], []
    uqs = {}
    for i, s in enumerate(tqdm(subs, desc="Tiers", unit="sub", dynamic_ncols=True)):
        um = read_with_uids(users / "user_month" / f"{s}.parquet",
                            ["user", "month", "posts", "comments", "ai_posts", "ai_comments", "mod_posts", "mod_comments"])
        if um.empty:
            continue
        uq = user_quarters(um, args.regular, args.min_months)
        uq.to_parquet(net / "user_quarter" / f"{s}.parquet", index=False)
        if s in {norm_sub(x) for x in args.thread_subs}:
            uqs[s] = uq
        for (q, t), g in uq.groupby(["quarter", "tier"]):
            tier_rows.append({"subreddit": display[i], "category": cat[s], "quarter": quarter_label(q),
                              "partial": partial.get(q, False), "tier": t, "users": len(g),
                              "items": int(g["items"].sum()), "posts": int(g.posts.sum()),
                              "comments": int(g.comments.sum()), "ai_items": int(g.ai_items.sum())})
        keep.append(pd.DataFrame({"uid": uq.uid.to_numpy(), "quarter": uq.quarter.to_numpy(),
                                  "sub": np.int16(i), "type": np.int8(types.index(cat[s])),
                                  "items": uq["items"].to_numpy(np.int32),
                                  "regular": (uq.tier == "regular").to_numpy(),
                                  "ai": (uq.ai_items > 0).to_numpy()}))
    ts = pd.DataFrame(tier_rows)
    if len(ts):
        tot = ts.groupby(["subreddit", "quarter"])[["users", "items", "comments"]].transform("sum")
        for c in ("users", "items", "comments"):
            ts[f"{c}_share"] = (ts[c] / tot[c].where(tot[c] > 0)).round(4)
        ts.to_csv(out / "tiers_summary.csv", index=False)
    allq = pd.concat(keep, ignore_index=True)
    print(f"  {len(allq):,} user-subreddit-quarters, {allq.uid.nunique():,} users")

    # 2. subreddit overlap
    ov = []
    for q, d in tqdm(allq.groupby("quarter"), desc="Overlap", unit="quarter", dynamic_ncols=True):
        for version, dd in (("all", d), ("regulars", d[d.regular]), ("ai_matched", d[d.ai])):
            ov.append(overlap(dd, display, q, version))
    ov = pd.concat(ov, ignore_index=True) if ov else pd.DataFrame()
    if len(ov):
        ov.insert(1, "partial", ov.quarter.map(lambda x: partial.get(quarter_index(x), False)))
        ov.to_csv(out / "subreddit_overlap.csv", index=False)

    # 3. breadth, quarter by quarter (bounded memory)
    brs, bsum = [], []
    for q, d in tqdm(allq.groupby("quarter"), desc="Breadth", unit="quarter", dynamic_ncols=True):
        bt = d.groupby(["uid", "type"], sort=False)["items"].sum().reset_index().assign(quarter=q)
        br = d.groupby("uid").agg(n_subs=("sub", "size"), items=("items", "sum"))
        br["n_types"] = bt.groupby("uid").size()
        rg = d[d.regular]
        br["n_subs_regular"] = rg.groupby("uid").size()
        br["n_types_regular"] = rg.groupby("uid")["type"].nunique()
        br["type_spread"] = entropy_spread(bt).droplevel("quarter")
        br = br.fillna(0).astype({"n_subs": np.int16, "n_types": np.int8, "n_subs_regular": np.int16,
                                  "n_types_regular": np.int8}).reset_index()
        br.insert(1, "quarter", np.int32(q))
        brs.append(br)
        g = br.assign(n_types=br.n_types.clip(upper=5)).groupby("n_types").agg(
            users=("uid", "size"), items=("items", "sum")).reset_index()
        bsum.append(g.assign(quarter=quarter_label(q)))
    br = pd.concat(brs, ignore_index=True)
    br.to_parquet(net / "breadth.parquet", index=False)
    bs = pd.concat(bsum, ignore_index=True)[["quarter", "n_types", "users", "items"]]
    bs = bs.rename(columns={"n_types": "community_types_active_in (5 = 5+)"})
    bs.to_csv(out / "breadth_summary.csv", index=False)
    del allq, brs

    # 4. thread co-participation
    co = []
    for s in [norm_sub(x) for x in args.thread_subs]:
        if s not in uqs:
            continue
        co += coparticipation(s, users, uqs[s], args, net / "coparticipation", br)
        tqdm.write(f"  r/{s}: co-participation for {sum(1 for r in co if r['subreddit'] == s)} quarters")
    if co:
        cs = pd.DataFrame(co)
        cs.insert(2, "partial", cs.quarter.map(lambda x: partial.get(quarter_index(x), False)))
        cs.to_csv(out / "coparticipation_summary.csv", index=False)

    info = {"started": started.isoformat(timespec="seconds"), "finished": datetime.now().isoformat(timespec="seconds"),
            "command": sys.argv, "code_version": git_version(), "version": VERSION, "subreddits": len(subs),
            "regular": args.regular, "min_months": args.min_months, "max_thread_regulars": args.max_thread_regulars,
            "min_shared": args.min_shared, "window": [args.start, args.end]}
    (out / "run_info.json").write_text(json.dumps(info, indent=2))
    (net / "run_info.json").write_text(json.dumps(info, indent=2))
    print(f"Done: {out}")


if __name__ == "__main__":
    main()
