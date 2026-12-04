"""Stage 8: migration, concurrent participation and "community or catch-all", as aggregate tables (no IDs).

    python scripts/08_migration.py                       # r/antiai, r/technology, r/accelerate
    python scripts/08_migration.py --forums antiai       # one forum, quicker

Run 02_user_activity.py and 03_networks.py first (all subreddits, so that "where else" covers the sample).
Every output is a count or share; cells counting fewer than --min-cell users (default 10) are blanked.
Outputs in <outputs_root>/migration/:

  concentration.csv        per subreddit (forums and --compare) and month: users, items, share of items by the
                           top 1% and top 10% of users, Gini
  feed_signatures.csv      per forum and month: commenters, newcomer share (first month in the forum), drive-by
                           share (users whose only item in the forum in the whole window is this month's one),
                           share of comments in the month's top 1% of threads by comments
  cohorts.csv              per forum and monthly cohort (first month in the forum): newcomers; active again
                           within 1, 3 and 6 months; ever regular in a later quarter; months observed after
  cohort_origins.csv       per forum and cohort: where newcomers were active in the 6 months before, by
                           community type ("none in the sample" = no activity in the 150 subreddits)
  cohort_origin_subreddits.csv  the same by subreddit
  tier_transitions.csv     per forum and quarter: newcomers by first tier, and where they are next quarter
  concurrent.csv           per forum, quarter and forum tier: users also active that quarter in each other
                           subreddit (all activity, and AI-matched activity only)
  concurrent_types.csv     the same by community type (distinct users)
  carried_in.csv           per forum and quarter: regulars of another subreddit who are one-off or occasional in
                           the forum, by home subreddit, with their comments in the forum
  carried_in_threads.csv   their comments by post flair and in the top 1% of threads, against all commenters
  crossposts.csv           crossposts into and out of each forum, by quarter and other subreddit
  cohort_origins_groups.csv, concurrent_groups.csv   the same as cohort_origins / concurrent_types with the four
                           political types combined ("Politics") and r/AskReddit named
  participation_distribution.csv   per forum and quarter: users and their posts and comments by activity band
                           (1, 2, 3-4, 5-9, ... 500+ items)
  regulars_origins.csv     each quarter's regulars, worked back: the tier they started in and how many quarters ago
  top_threads_by_tier.csv  share of each tier's comments in the month's top 1% of threads
  flairs_by_tier.csv       comments, users and posts by post flair and the participant's tier
"""
from __future__ import annotations

import argparse
import json
import sys
from datetime import datetime

import numpy as np
import pandas as pd
from tqdm import tqdm

from common import (REPO, load_paths, load_subreddits, month_int, month_label, norm_sub, quarter_label,
                    quarter_of_month, read_with_uids, uid64)

FORUMS = ["antiai", "technology", "accelerate"]
COMPARE = ["ChatGPT", "aiwars", "singularity", "AskReddit", "politics", "Conservative", "democrats",
           "PoliticalDiscussion"]
POLITICS = {"Politics: general", "Politics: partisan", "Politics: ideological", "Cross-partisan Q&A"}
BIN_EDGES = [0, 1, 2, 4, 9, 19, 49, 99, 199, 499, np.inf]
BIN_LABELS = ["1", "2", "3-4", "5-9", "10-19", "20-49", "50-99", "100-199", "200-499", "500+"]


def group_of(category: str) -> str:
    """Community types grouped for figures: the four political types combined; r/AskReddit by name."""
    if category in POLITICS:
        return "Politics"
    if category == "General (comparator)":
        return "AskReddit"
    if category == "Mental health":
        return "Other"
    return category
NONE = "none in the sample"
TIERS = ["one-off", "occasional", "regular"]
TYPES: list[str] = []


def suppress(df: pd.DataFrame, cols: list[str], k: int) -> pd.DataFrame:
    for c in cols:
        df[c] = df[c].astype("float").where(df[c] >= k)
    return df


def gini(x: np.ndarray) -> float:
    x = np.sort(x.astype(float))
    n = len(x)
    if n == 0 or x.sum() == 0:
        return np.nan
    return float((2 * np.arange(1, n + 1) - n - 1) @ x / (n * x.sum()))


def top_share(x: np.ndarray, p: float) -> float:
    x = np.sort(x)[::-1]
    k = max(1, int(np.ceil(len(x) * p)))
    return float(x[:k].sum() / x.sum()) if x.sum() else np.nan


def read_um(users, s: str) -> pd.DataFrame:
    um = read_with_uids(users / "user_month" / f"{s}.parquet",
                        ["user", "month", "posts", "comments", "ai_posts", "ai_comments"])
    return pd.DataFrame({"uid": um.uid.to_numpy(), "m": month_int(um.month),
                         "items": (um.posts + um.comments).to_numpy(np.int32),
                         "comments": um.comments.to_numpy(np.int32),
                         "ai": (um.ai_posts + um.ai_comments).to_numpy(np.int32)})


def thread_table(users, s: str) -> pd.DataFrame | None:
    """user x thread with each thread's month, flair and size."""
    f = users / "user_thread" / f"{s}.parquet"
    if not f.exists():
        return None
    ut = read_with_uids(f, ["user", "thread", "comments", "first_month"])
    ut["fm"] = month_int(ut.first_month)
    tm = ut.groupby("thread")["fm"].min().rename("tm")
    flair = pd.Series(dtype=object)
    th_f = users / "threads" / f"{s}.parquet"
    if th_f.exists():
        th = pd.read_parquet(th_f, columns=["thread", "month", "flair"])
        if len(th):
            tm.update(pd.Series(month_int(th.month), index=th.thread.to_numpy()))
            flair = th.set_index("thread")["flair"]
    ut = ut.join(tm, on="thread").join(flair.rename("flair"), on="thread")
    ut["flair"] = ut["flair"].fillna("(no flair)")
    ut["tq"] = quarter_of_month(ut.tm)
    size = ut.groupby("thread").comments.sum()
    month_of = ut.groupby("thread").tm.first()
    # top 1% of threads by comments, within each month
    rank = size.groupby(month_of).rank(ascending=False, method="first")
    n = size.groupby(month_of).transform("size")
    ut["top1"] = ut.thread.map(rank <= np.ceil(n * 0.01))
    return ut.drop(columns=["first_month"])


def main() -> None:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--forums", nargs="+", default=FORUMS)
    ap.add_argument("--compare", nargs="+", default=COMPARE, help="extra subreddits for concentration only")
    ap.add_argument("--min-cell", type=int, default=10)
    ap.add_argument("--lookback", type=int, default=6, help="months before a newcomer's first month (6)")
    ap.add_argument("--start", default="2021-11")
    ap.add_argument("--end", default="2026-10")
    ap.add_argument("--config")
    args = ap.parse_args()

    paths = load_paths(args.config)
    work = paths["work_root"]
    users, net = work / "users", work / "networks"
    out = paths.get("outputs_root", REPO / "outputs") / "migration"
    out.mkdir(parents=True, exist_ok=True)
    rows = [r for r in load_subreddits() if (users / "user_month" / f"{norm_sub(r['subreddit'])}.parquet").exists()]
    cat = {norm_sub(r["subreddit"]): r.get("category", "") for r in rows}
    TYPES.extend(sorted(set(cat.values())))
    name = {norm_sub(r["subreddit"]): r["subreddit"] for r in rows}
    forums = [norm_sub(f) for f in args.forums if norm_sub(f) in cat]
    if not forums:
        raise SystemExit("None of the forums has a 02 user table")
    if not (net / "user_quarter").exists():
        raise SystemExit("Run 03_networks.py first (activity tiers)")
    start_m, end_m = (int(month_int(pd.Series([m]))[0]) for m in (args.start, args.end))
    k = args.min_cell
    started = datetime.now()
    print(f"Forums: {', '.join(forums)}; {len(rows)} subreddits for 'where else'")

    # ---- concentration
    conc = []
    for s in tqdm(forums + [norm_sub(c) for c in args.compare if norm_sub(c) in cat], desc="Concentration"):
        d = read_um(users, s)
        for m, g in d.groupby("m"):
            x = g["items"].to_numpy()
            conc.append({"subreddit": name[s], "month": month_label(m), "users": len(x), "items": int(x.sum()),
                         "top1_share": round(top_share(x, 0.01), 4), "top10_share": round(top_share(x, 0.10), 4),
                         "gini": round(gini(x), 4)})
    pd.DataFrame(conc).to_csv(out / "concentration.csv", index=False)

    um = {s: read_um(users, s) for s in forums}
    uq = {s: pd.read_parquet(net / "user_quarter" / f"{s}.parquet") for s in forums}
    threads = {s: thread_table(users, s) for s in forums}

    # ---- feed signatures, cohorts and retention
    feed, coh, trans = [], [], []
    newcomers = {}
    for s in forums:
        d = um[s]
        first = d.groupby("uid").m.min().rename("first")
        total = d.groupby("uid")["items"].sum().rename("total")
        d = d.join(first, on="uid").join(total, on="uid")
        ut = threads[s]
        for m, g in d[d.comments > 0].groupby("m"):
            row = {"forum": name[s], "month": month_label(m), "commenters": len(g),
                   "newcomer_share": round(float((g["first"] == m).mean()), 4),
                   "driveby_share": round(float((g["total"] == 1).mean()), 4)}
            if ut is not None:
                t = ut[ut.tm == m]
                row["top1pct_thread_comment_share"] = (round(float(t.loc[t.top1, "comments"].sum() / t.comments.sum()), 4)
                                                       if len(t) else None)
            feed.append(row)
        # monthly cohorts; the first `lookback` months of the window are left-censored (not real newcomers)
        q = uq[s]
        nc = first[first >= start_m + args.lookback]
        newcomers[s] = nc
        later = d[d.m > d["first"]]
        gap = (later.m - later["first"]).groupby(later.uid).min()          # months until first return
        fq = (first // 3).rename("fq")
        rq = q.loc[q.tier == "regular", ["uid", "quarter"]].join(fq, on="uid")
        reg_later = set(rq.loc[rq.quarter > rq.fq, "uid"])
        cdf = pd.DataFrame({"uid": nc.index.to_numpy(), "cohort": nc.to_numpy()})
        cdf["gap"] = cdf.uid.map(gap)
        cdf["reg_later"] = cdf.uid.isin(reg_later)
        for m, g in cdf.groupby("cohort"):
            row = {"forum": name[s], "cohort_month": month_label(m), "newcomers": len(g),
                   "months_observed_after": end_m - m}
            for w in (1, 3, 6):
                row[f"active_again_within_{w}m"] = round(float((g.gap <= w).mean()), 4) if end_m - m >= w else None
            row["regular_in_a_later_quarter"] = round(float(g.reg_later.mean()), 4)
            coh.append(row)
        # tier transitions by quarter
        first_q = q[q.quarter == q.first_quarter][["uid", "quarter", "tier"]]
        first_q = first_q[first_q.quarter >= (start_m + args.lookback) // 3 + 1]
        nxt = q[["uid", "quarter", "tier"]].rename(columns={"tier": "next"})
        nxt["quarter"] -= 1
        tt = first_q.merge(nxt, on=["uid", "quarter"], how="left")
        tt["next"] = tt["next"].fillna("not active")
        tt = tt[tt.quarter < end_m // 3]
        for (qq, t1, t2), g in tt.groupby(["quarter", "tier", "next"]):
            trans.append({"forum": name[s], "quarter": quarter_label(qq), "first_tier": t1,
                          "next_quarter": t2, "users": len(g)})
    pd.DataFrame(feed).to_csv(out / "feed_signatures.csv", index=False)
    pd.DataFrame(coh).to_csv(out / "cohorts.csv", index=False)
    tr = pd.DataFrame(trans)
    if len(tr):
        tr["share"] = (tr.users / tr.groupby(["forum", "quarter", "first_tier"]).users.transform("sum")).round(4)
        suppress(tr, ["users"], k).to_csv(out / "tier_transitions.csv", index=False)

    # ---- one pass over every subreddit: cohort origins, concurrent participation, carried-in regulars
    nc_all = {s: pd.DataFrame({"uid": v.index.to_numpy(), "cohort": v.to_numpy()}) for s, v in newcomers.items()}
    fq_all = {s: uq[s][["uid", "quarter", "tier"]].rename(columns={"tier": "forum_tier"}) for s in forums}
    orig, conc_rows, conc_type, carried = [], [], [], []
    for r in tqdm(rows, desc="Where else", unit="sub", dynamic_ncols=True):
        o = norm_sub(r["subreddit"])
        d = read_um(users, o)
        oq = pd.read_parquet(net / "user_quarter" / f"{o}.parquet", columns=["uid", "quarter", "tier", "ai_items"])
        for s in forums:
            if o == s:
                continue
            # origins: active in o in the lookback months before the cohort month
            j = d[["uid", "m"]].merge(nc_all[s], on="uid")
            j = j[(j.m < j.cohort) & (j.m >= j.cohort - args.lookback)].drop_duplicates(["uid", "cohort"])
            if len(j):
                orig.append(j.assign(sub=o)[["uid", "cohort", "sub"]])
            # concurrent: active in o in the same quarter as in the forum
            c = fq_all[s].merge(oq, on=["uid", "quarter"])
            if len(c):
                g = c.groupby(["quarter", "forum_tier"]).agg(users=("uid", "size"),
                                                             users_ai=("ai_items", lambda x: int((x > 0).sum())))
                conc_rows.append(g.reset_index().assign(subreddit=o, forum=s))
                conc_type.append(pd.DataFrame({"forum": pd.Categorical([s] * len(c), categories=forums),
                                                  "uid": c.uid.to_numpy(), "quarter": c.quarter.to_numpy(np.int32),
                                                  "forum_tier": pd.Categorical(c.forum_tier, categories=TIERS),
                                                  "type": pd.Categorical([cat[o]] * len(c), categories=TYPES),
                                                  "ai": (c.ai_items > 0).to_numpy()}))
                ci = c[(c.tier == "regular") & c.forum_tier.isin(["one-off", "occasional"])]
                if len(ci):
                    carried.append(ci[["uid", "quarter"]].assign(home=o, forum=s))

    # origins by type and subreddit
    oc, os_ = [], []
    if orig:
        org = pd.concat(orig, ignore_index=True)
        org["type"] = org["sub"].map(cat)
        org["group"] = org["type"].map(group_of)
    og = []
    for s in forums:
        base = nc_all[s].groupby("cohort").size().rename("newcomers")
        if orig:
            sel = org.merge(nc_all[s][["uid", "cohort"]], on=["uid", "cohort"])
        else:
            sel = pd.DataFrame(columns=["uid", "cohort", "sub", "type"])
        if "group" not in sel:
            sel["group"] = pd.Series(dtype=object)
        anyw = sel.drop_duplicates(["uid", "cohort"]).groupby("cohort").size().reindex(base.index, fill_value=0)
        for level, dest in (("type", oc), ("group", og)):
            bt = sel.drop_duplicates(["uid", "cohort", level]).groupby(["cohort", level]).size().rename("users")
            t = bt.reset_index()
            t = pd.concat([t, pd.DataFrame({"cohort": base.index, level: NONE,
                                            "users": (base - anyw).to_numpy()})], ignore_index=True)
            t = t.join(base, on="cohort")
            t["share"] = (t.users / t.newcomers).round(4)
            t.insert(0, "forum", name[s])
            dest.append(t.rename(columns={"group": "type"}))
        bs = sel.groupby(["cohort", "sub"]).size().rename("users").reset_index().join(base, on="cohort")
        bs["share"] = (bs.users / bs.newcomers).round(4)
        bs.insert(0, "forum", name[s])
        os_.append(bs)
    for frames, f in ((oc, "cohort_origins.csv"), (og, "cohort_origins_groups.csv"),
                      (os_, "cohort_origin_subreddits.csv")):
        if frames:
            t = pd.concat(frames, ignore_index=True)
            t["cohort"] = t.cohort.map(month_label)
            t = t.rename(columns={"cohort": "cohort_month", "type": "community_type", "sub": "subreddit"})
            if "subreddit" in t:
                t["subreddit"] = t.subreddit.map(name)
            suppress(t, ["users"], k).to_csv(out / f, index=False)

    # concurrent participation
    tot = pd.concat([fq_all[s].groupby(["quarter", "forum_tier"]).size().rename("forum_users").reset_index()
                     .assign(forum=s) for s in forums], ignore_index=True)
    if conc_rows:
        cr = pd.concat(conc_rows, ignore_index=True).merge(tot, on=["forum", "quarter", "forum_tier"])
        cr["share"] = (cr.users / cr.forum_users).round(4)
        cr["share_ai"] = (cr.users_ai / cr.forum_users).round(4)
        cr["category"] = cr.subreddit.map(cat)
        cr["subreddit"] = cr.subreddit.map(name)
        cr["forum"] = cr.forum.map(name)
        cr["quarter"] = cr.quarter.map(quarter_label)
        cr = cr[["forum", "quarter", "forum_tier", "forum_users", "subreddit", "category", "users", "share",
                 "users_ai", "share_ai"]]
        suppress(cr, ["users", "users_ai"], k).to_csv(out / "concurrent.csv", index=False)
        ct = pd.concat(conc_type, ignore_index=True)
        del conc_type
        ct["group"] = ct["type"].astype(str).map(group_of).astype("category")
        for level, f_out in (("type", "concurrent_types.csv"), ("group", "concurrent_groups.csv")):
            keys = ["forum", "quarter", "forum_tier", level]
            a = ct.drop_duplicates(["forum", "uid", "quarter", level]).groupby(keys, observed=True).size().rename("users")
            b = ct[ct.ai].drop_duplicates(["forum", "uid", "quarter", level]).groupby(
                keys, observed=True).size().rename("users_ai")
            anyo = ct.drop_duplicates(["forum", "uid", "quarter"]).groupby(keys[:3], observed=True).agg(
                users=("uid", "size"), users_ai=("ai", "sum")).reset_index().assign(**{level: "(any other subreddit)"})
            t = pd.concat([pd.concat([a, b], axis=1).fillna(0).reset_index(), anyo], ignore_index=True)
            for c in ("forum", "forum_tier", level):
                t[c] = t[c].astype(str)
            t = t.merge(tot, on=["forum", "quarter", "forum_tier"])
            t["share"] = (t.users / t.forum_users).round(4)
            t["share_ai"] = (t.users_ai / t.forum_users).round(4)
            t["forum"], t["quarter"] = t.forum.map(name), t.quarter.map(quarter_label)
            t = t.rename(columns={level: "community_type" if level == "type" else "community_group"})
            suppress(t, ["users", "users_ai"], k).to_csv(out / f_out, index=False)

    # carried in: regulars elsewhere who are one-off or occasional in the forum
    if carried:
        ca = pd.concat(carried, ignore_index=True)
        cin, cth = [], []
        for s in forums:
            c = ca[ca.forum == s]
            ut = threads[s]
            fqs = uq[s][["uid", "quarter", "comments"]]
            if c.empty:
                continue
            g = (c.merge(fqs, on=["uid", "quarter"]).groupby(["quarter", "home"])
                 .agg(users=("uid", "size"), comments_in_forum=("comments", "sum")).reset_index())
            g["home_category"] = g.home.map(cat)
            g.insert(0, "forum", name[s])
            cin.append(g)
            if ut is None:
                continue
            groups = {"all commenters": ut}
            for ty, cc in c.assign(t=c.home.map(cat)).groupby("t"):
                key = cc[["uid", "quarter"]].drop_duplicates().rename(columns={"quarter": "tq"})
                groups[f"carried in: {ty}"] = ut.merge(key, on=["uid", "tq"])
            key = c[["uid", "quarter"]].drop_duplicates().rename(columns={"quarter": "tq"})
            groups["carried in: any"] = ut.merge(key, on=["uid", "tq"])
            top = ut.groupby("flair").comments.sum().nlargest(15).index
            for gname, x in groups.items():
                x = x.assign(flair=x.flair.where(x.flair.isin(top), "(other flairs)"))
                f = x.groupby(["tq", "flair"]).agg(comments=("comments", "sum"), users=("uid", "nunique")).reset_index()
                f["share"] = (f.comments / f.groupby("tq").comments.transform("sum")).round(4)
                t1 = x.groupby("tq").apply(lambda z: z.loc[z.top1, "comments"].sum() / z.comments.sum(),
                                           include_groups=False).round(4).rename("top1pct_thread_comment_share")
                f = f.join(t1, on="tq")
                f.insert(0, "group", gname)
                f.insert(0, "forum", name[s])
                cth.append(f)
        if cin:
            t = pd.concat(cin, ignore_index=True)
            t["quarter"], t["home"] = t.quarter.map(quarter_label), t.home.map(name)
            t = t.rename(columns={"home": "home_subreddit"})
            suppress(t, ["users"], k).to_csv(out / "carried_in.csv", index=False)
        if cth:
            t = pd.concat(cth, ignore_index=True).rename(columns={"tq": "quarter"})
            t["quarter"] = t.quarter.map(quarter_label)
            suppress(t, ["users"], k).to_csv(out / "carried_in_threads.csv", index=False)

    # ---- participation distribution, regulars' first tier, top threads and flairs by tier (the forums)
    pdist, rorig, ttier, ftier = [], [], [], []
    win_first_q = (start_m // 3)
    for s in forums:
        q = uq[s]
        b = pd.cut(q["items"], bins=BIN_EDGES, labels=BIN_LABELS)
        g = (q.assign(bin=b).groupby(["quarter", "bin"], observed=True)
             .agg(users=("uid", "size"), items=("items", "sum")).reset_index())
        g["users_share"] = (g.users / g.groupby("quarter").users.transform("sum")).round(5)
        g["items_share"] = (g["items"] / g.groupby("quarter")["items"].transform("sum")).round(5)
        g.insert(0, "forum", name[s])
        pdist.append(g)
        # today's regulars, worked back: their first quarter in the forum and how active they were then
        first = q.loc[q.quarter == q.first_quarter, ["uid", "tier"]].rename(columns={"tier": "first_tier"})
        r = q.loc[q.tier == "regular", ["uid", "quarter", "first_quarter"]].merge(first, on="uid")
        r["quarters_since_first"] = r.quarter - r.first_quarter
        r["since_window_start"] = r.first_quarter == win_first_q            # may have started earlier
        g = (r.groupby(["quarter", "first_tier", "quarters_since_first", "since_window_start"]).size()
             .rename("regulars").reset_index())
        g.insert(0, "forum", name[s])
        rorig.append(g)
        ut = threads[s]
        if ut is None:
            continue
        j = ut.merge(q[["uid", "quarter", "tier"]].rename(columns={"quarter": "tq"}), on=["uid", "tq"], how="left")
        j["tier"] = j.tier.fillna("one-off")
        j["top1_comments"] = j.comments.where(j.top1.astype(bool), 0)
        g = j.groupby(["tq", "tier"]).agg(comments=("comments", "sum"), top1_comments=("top1_comments", "sum"),
                                          users=("uid", "nunique")).reset_index()
        g["top1_share"] = (g.top1_comments / g.comments).round(4)
        g.insert(0, "forum", name[s])
        ttier.append(g)
        top = j.groupby("flair").comments.sum().nlargest(15).index
        j["flair"] = j.flair.where(j.flair.isin(top), "(other flairs)")
        g = j.groupby(["tq", "flair", "tier"]).agg(comments=("comments", "sum"), users=("uid", "nunique")).reset_index()
        th_f = users / "threads" / f"{s}.parquet"
        if th_f.exists():
            th = pd.read_parquet(th_f, columns=["thread", "month", "flair", "op_user"]).dropna(subset=["op_user"])
            if len(th):
                th = pd.DataFrame({"uid": uid64(th.op_user.to_numpy()),
                                   "tq": quarter_of_month(month_int(th.month)),
                                   "flair": th.flair.fillna("(no flair)")})
                th["flair"] = th.flair.where(th.flair.isin(top), "(other flairs)")
                th = th.merge(q[["uid", "quarter", "tier"]].rename(columns={"quarter": "tq"}), on=["uid", "tq"], how="left")
                th["tier"] = th.tier.fillna("one-off")
                p_ = th.groupby(["tq", "flair", "tier"]).size().rename("posts").reset_index()
                g = g.merge(p_, on=["tq", "flair", "tier"], how="outer").fillna({"comments": 0, "users": 0, "posts": 0})
        g.insert(0, "forum", name[s])
        ftier.append(g)
    for frames, f_out, qcol in ((pdist, "participation_distribution.csv", "quarter"), (rorig, "regulars_origins.csv", "quarter"),
                                (ttier, "top_threads_by_tier.csv", "tq"), (ftier, "flairs_by_tier.csv", "tq")):
        if frames:
            t = pd.concat(frames, ignore_index=True)
            t[qcol] = t[qcol].map(quarter_label)
            if "first_quarter" in t:
                t["first_quarter"] = t.first_quarter.map(quarter_label)
            t = t.rename(columns={"tq": "quarter"})
            if f_out == "regulars_origins.csv":
                t = suppress(t, ["regulars"], k)
            if f_out == "flairs_by_tier.csv":
                t = suppress(t, ["users"], k)
            t.to_csv(out / f_out, index=False)

    # crossposts
    xf = users / "crossposts.parquet"
    if xf.exists():
        xp = pd.read_parquet(xf)
        xp["sub_n"] = xp.subreddit.map(norm_sub)
        xp["par_n"] = xp.parent_subreddit.fillna("").map(lambda x: norm_sub(x) if x else "")
        xp["quarter"] = quarter_of_month(month_int(xp.month))
        xo = []
        for s in forums:
            into = xp[(xp.sub_n == s) & (xp.par_n != s)].assign(
                direction="into", other=lambda x: x.parent_subreddit.fillna("(outside the sample)"))
            outof = xp[(xp.par_n == s) & (xp.sub_n != s)].assign(direction="out of", other=lambda x: x.subreddit)
            for d in (into, outof):
                if len(d):
                    g = d.groupby(["quarter", "direction", "other"]).size().rename("crossposts").reset_index()
                    g.insert(0, "forum", name[s])
                    xo.append(g)
        if xo:
            t = pd.concat(xo, ignore_index=True)
            t["quarter"] = t.quarter.map(quarter_label)
            t.rename(columns={"other": "other_subreddit"}).to_csv(out / "crossposts.csv", index=False)

    info = {"started": started.isoformat(timespec="seconds"), "finished": datetime.now().isoformat(timespec="seconds"),
            "command": sys.argv, "forums": forums, "lookback": args.lookback, "min_cell": k,
            "window": [args.start, args.end]}
    (out / "run_info.json").write_text(json.dumps(info, indent=2))
    print(f"Done: {out}")


if __name__ == "__main__":
    main()
