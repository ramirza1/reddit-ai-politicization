"""Stage 12: who meets whom in each forum's threads, by home community (mixing and brokerage).

    python scripts/12_mixing.py                       # r/antiai, r/technology, r/accelerate
    python scripts/12_mixing.py --forums antiai       # one forum, quicker

Run 02 and 03 first (03 on all subreddits: home communities come from 03's user_quarter tables).

The idea (the karate-club logic from EDUC 7847): the "factions" are users' home communities outside the forum,
the shared activity is commenting in the same thread. Brokerage then means people from different communities
meeting in the same threads, not just being very active.

1. Home community, for each user, forum and quarter: the community group where the user posted or commented most
   that quarter OUTSIDE the forum, among the 150 subreddits. The forum itself never counts, so "AI communities" means
   other AI communities; the single AI subreddit they are most active in is kept too (ai_sub), so sociograms can name
   the main ones. Groups: AI communities, Politics (general, partisan, ideological and cross-partisan Q&A combined),
   Tech, Work and creative, Environment, State and local, AskReddit, Other (r/mentalhealth). AskReddit is the home only
   when it is the user's only other community (it is so big that it would otherwise be many people's home by default).
   No activity elsewhere = "No other activity in the sample". Also kept: the second community, whether the user is a
   regular (03's tier) in 2+ community types, and forum_share, the share of the user's posts and comments in the
   sample that are in this forum (1 = only here).
2. Ties. Everyone who commented in the forum that quarter (all tiers) is a node. Each thread adds 1/(n-1) to every
   pair of its n commenters, as in 03 (fractional weights; no thread cap and no minimum of shared threads here,
   because the mixing measures are computed from each thread's composition without listing every pair).
3. Measures (all aggregate tables in <outputs_root>/mixing/, no IDs):
     mixing_matrix.csv     tie weight between each pair of home communities, observed and expected if ties
                           ignored community (a_i * a_j), and their ratio; all commenters and regulars only
     assortativity.csv     Newman's assortativity by home community (0 = mixed at random, 1 = only within)
     home_composition.csv  commenters by home community and tier, with their comments
     ei_by_group.csv       mean E-I index by home community and tier: (external - internal) / (external +
                           internal) tie weight, -1 = meets only own community, +1 = only others
     brokers.csv           anonymized profiles of the regulars whose ties reach the most other communities
                           (then the highest E-I); counts rounded to two significant figures
     primary_forum.csv     by tier and quarter: how many participants do most (over half) or all of their posting
                           and commenting in the sample in this forum, and the median share
     thread_mix.csv        by post flair: threads, mean diversity of commenters' home communities (normalized
                           entropy, 0 = one community, 1 = evenly mixed) and each community's share of comments
4. For the sociograms (pseudonymous; <work_root>/networks/mixing/, laptop only):
     <forum>_<quarter>_sample_edges.csv.gz / _sample_nodes.csv.gz   a random sample of commenters (default 300
                           regulars, 300 occasional, 150 one-off) and the ties among them, for 13_sociograms.R
     <forum>_<quarter>_regulars_home.csv.gz   every regular's home community and E-I, for 10_key_actors.R
     <forum>_users.parquet  every commenter's home community, tier, activity and E-I, all quarters

--split-politics: the same, with Politics split into partisan and non-partisan (community_type in subreddits.csv).
   Only the partisan subreddits count as left or right: the question is partisan sorting, not ideology.
     Politics: left           partisan (left): r/democrats, r/Liberal, r/progressive
     Politics: right          partisan (right): r/Conservative, r/Republican
     Politics: non-partisan   every other political subreddit: general, ideological (left, right, labour),
                              ideological debate, cross-partisan Q&A
   Written to <outputs_root>/mixing_politics/ and <work_root>/networks/mixing_politics/, so the main run is kept.
   Also writes politics_activity.csv: for users whose home is political, by forum, quarter, lean and tier, how
   their posting and commenting splits between the forum and political subreddits (medians and shares).

Both runs also write political_profile.csv: for users of each home community (Politics and State and local are the
ones to read), by forum, quarter and tier, whether they also post or comment in partisan subreddits that quarter:
   Partisan left and right   r/democrats, r/Liberal, r/progressive and r/Conservative, r/Republican
   Partisan left only, Partisan right only
   Other political only      general, ideological, debate, labour and cross-partisan Q&A subreddits, no partisan ones
   No political subreddits
and political_subreddits.csv: the same users, by forum, quarter and home community, with the share who posted or
commented in each political subreddit, named (with its community type); subreddits with under --min-cell users left out.
"""
from __future__ import annotations

import argparse
import json
import sys
from datetime import datetime

import numpy as np
import pandas as pd
import scipy.sparse as sp
from tqdm import tqdm

from common import (REPO, load_paths, load_subreddits, month_int, norm_sub, quarter_label, quarter_of_month,
                    read_with_uids, uid_str)

FORUMS = ["antiai", "technology", "accelerate"]
POLITICS = {"Politics: general", "Politics: partisan", "Politics: ideological", "Cross-partisan Q&A"}
ASK = "AskReddit"
ONLY = "No other activity in the sample"
AI = "AI communities"
HOMES = [AI, "Politics", "Tech", "Work and creative", "Environment", "State and local", ASK, "Other", ONLY]
LEANS = ["Politics: left", "Politics: right", "Politics: non-partisan"]
HOMES_SPLIT = [AI, *LEANS, *HOMES[2:]]
LEAN_OF = {"Partisan (left)": LEANS[0], "Partisan (right)": LEANS[1]}   # every other political type: non-partisan
TIERS = ["one-off", "occasional", "regular"]
PARTISAN = {"Partisan (left)": "left", "Partisan (right)": "right"}
PROFILE = ["Partisan left and right", "Partisan left only", "Partisan right only", "Other political only",
           "No political subreddits"]


def home_type(category: str, community_type: str = "", split: bool = False) -> str:
    if category in POLITICS:
        return LEAN_OF.get(community_type, LEANS[2]) if split else "Politics"
    if category == "General (comparator)":
        return ASK
    if category in HOMES:
        return category
    return "Other"


def assign_homes(other: pd.DataFrame, homes: list[str] | None = None) -> pd.DataFrame:
    """other: uid, quarter, sub, home (group), items, regular for activity outside the forum -> one row per
    uid-quarter: home, home2, items elsewhere, regular_types, and ai_sub (the AI subreddit they are most active in)."""
    g = other.groupby(["uid", "quarter", "home"], sort=False).agg(items=("items", "sum"),
                                                                 regular=("regular", "max")).reset_index()
    n_types = g.groupby(["uid", "quarter"])["home"].transform("size")
    g = g[~((g.home == ASK) & (n_types > 1))]                       # AskReddit only when it is the only one
    g["rank_key"] = g.home.map({h: i for i, h in enumerate(homes or HOMES)})
    g = g.sort_values(["uid", "quarter", "items", "rank_key"], ascending=[True, True, False, True])
    first = g.groupby(["uid", "quarter"]).nth(0)[["uid", "quarter", "home", "items"]]
    second = g.groupby(["uid", "quarter"]).nth(1)[["uid", "quarter", "home"]].rename(columns={"home": "home2"})
    tot = g.groupby(["uid", "quarter"]).items.sum().rename("items_elsewhere").reset_index()
    regs = (g[g.regular].groupby(["uid", "quarter"]).size().rename("regular_types").reset_index())
    h = (first.merge(second, on=["uid", "quarter"], how="left").merge(tot, on=["uid", "quarter"])
         .merge(regs, on=["uid", "quarter"], how="left"))
    h["home_share"] = (h["items"] / h.items_elsewhere).round(3)
    pol = (other[other.home.str.startswith("Politics")].groupby(["uid", "quarter"])["items"].sum()
           .rename("politics_items").reset_index())
    h = h.merge(pol, on=["uid", "quarter"], how="left")
    h["politics_items"] = h.politics_items.fillna(0).astype(np.int32)
    h["regular_types"] = h.regular_types.fillna(0).astype(np.int8)
    # the single AI subreddit where the user is most active outside the forum (for naming AI homes in sociograms)
    ai = other[other.home == AI]
    if len(ai):
        ai = ai.sort_values(["uid", "quarter", "items"], ascending=[True, True, False]).drop_duplicates(["uid", "quarter"])
        h = h.merge(ai[["uid", "quarter", "sub"]].rename(columns={"sub": "ai_sub"}), on=["uid", "quarter"], how="left")
    else:
        h["ai_sub"] = None
    return h.drop(columns="items")


def mixing_from_threads(t: pd.DataFrame, homes: list[str]) -> tuple[np.ndarray, pd.DataFrame]:
    """t: one row per user x thread (uid, thread, home, n_all). Returns the home x home tie-weight matrix (upper
    triangle holds pairs across communities, diagonal pairs within) and per-user internal/external weight."""
    k = len(homes)
    hi = t.home.map({h: i for i, h in enumerate(homes)}).to_numpy()
    th_codes, _ = pd.factorize(t.thread)
    nt = th_codes.max() + 1 if len(t) else 0
    counts = sp.csr_matrix((np.ones(len(t)), (th_codes, hi)), shape=(nt, k)).toarray()   # threads x homes
    n_all = t.groupby(th_codes).n_all.first().to_numpy()
    w = np.where(n_all > 1, 1.0 / np.maximum(n_all - 1, 1), 0.0)
    m = (counts * w[:, None]).T @ counts                       # sum over threads of w * c_g * c_h
    m[np.diag_indices(k)] = ((counts * (counts - 1) / 2) * w[:, None]).sum(axis=0)
    m = np.triu(m)
    # per user: co-commenters (of this sample of nodes) in own vs other communities, weighted
    own = counts[th_codes, hi] - 1
    n_nodes = counts.sum(axis=1)[th_codes]
    tw = w[th_codes]
    present = (counts > 0)[th_codes]                            # communities present in each of the user's threads
    u = pd.DataFrame({"uid": t.uid.to_numpy(), "internal": own * tw, "external": (n_nodes - 1 - own) * tw})
    u = u.groupby("uid").sum()
    mask = pd.DataFrame(present, columns=homes).groupby(t.uid.to_numpy()).max().reindex(u.index)
    own_i = t.groupby("uid").home.first().reindex(u.index).map({h: i for i, h in enumerate(homes)}).to_numpy()
    mv = mask.to_numpy()
    u["communities_met"] = mv.sum(axis=1) - mv[np.arange(len(mv)), own_i]     # other communities met
    tot = u.internal + u.external
    u["ei"] = ((u.external - u.internal) / tot.where(tot > 0)).round(4)
    return m, u


def assortativity(m: np.ndarray) -> tuple[float, np.ndarray, np.ndarray]:
    """Newman (2003) assortativity for categories, from an upper-triangular tie-weight matrix."""
    e = (m + m.T) / 2
    e[np.diag_indices(len(e))] = np.diag(m)
    s = e.sum()
    if s == 0:
        return np.nan, e, np.zeros(len(e))
    e = e / s
    a = e.sum(axis=1)
    denom = 1 - (a ** 2).sum()
    return (float((np.trace(e) - (a ** 2).sum()) / denom) if denom > 0 else np.nan), e, a


def signif2(x) -> float:
    """Counts in public profiles rounded to two significant figures."""
    if x != x or x == 0:
        return x
    return float(round(x, 1 - int(np.floor(np.log10(abs(x))))))


def diversity(counts: np.ndarray) -> np.ndarray:
    p = counts / counts.sum(axis=1, keepdims=True)
    with np.errstate(divide="ignore", invalid="ignore"):
        h = -(np.where(p > 0, p * np.log(p), 0)).sum(axis=1)
    k = (counts > 0).sum(axis=1)
    return np.where(k > 1, h / np.log(counts.shape[1]), 0.0)


def main() -> None:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--forums", nargs="+", default=FORUMS)
    ap.add_argument("--min-commenters", type=int, default=100, help="quarters with fewer commenters are skipped")
    ap.add_argument("--sample", nargs=3, type=int, default=[300, 300, 150], metavar=("REGULAR", "OCCASIONAL", "ONEOFF"),
                    help="users sampled per forum-quarter for the sociograms")
    ap.add_argument("--top-brokers", type=int, default=20)
    ap.add_argument("--min-cell", type=int, default=10)
    ap.add_argument("--seed", type=int, default=7847)
    ap.add_argument("--split-politics", action="store_true",
                    help="split the Politics home into partisan left, partisan right and non-partisan; writes to mixing_politics/")
    ap.add_argument("--config")
    args = ap.parse_args()
    global HOMES
    if args.split_politics:
        HOMES = HOMES_SPLIT
    tag = "mixing_politics" if args.split_politics else "mixing"

    paths = load_paths(args.config)
    work = paths["work_root"]
    users, net = work / "users", work / "networks"
    mix_dir = net / tag
    out = paths.get("outputs_root", REPO / "outputs") / tag
    for d in (mix_dir, out):
        d.mkdir(parents=True, exist_ok=True)
    rows = [r for r in load_subreddits() if (net / "user_quarter" / f"{norm_sub(r['subreddit'])}.parquet").exists()]
    if not rows:
        raise SystemExit("No 03 tables: run 03_networks.py first")
    cat = {norm_sub(r["subreddit"]): home_type(r.get("category", ""), r.get("community_type", ""), args.split_politics)
           for r in rows}
    name = {norm_sub(r["subreddit"]): r["subreddit"] for r in rows}
    forums = [norm_sub(f) for f in args.forums if norm_sub(f) in cat]
    rng = np.random.default_rng(args.seed)
    started = datetime.now()

    # forum users per quarter (all tiers), from 03
    fq = {s: pd.read_parquet(net / "user_quarter" / f"{s}.parquet",
                             columns=["uid", "quarter", "tier", "items", "posts", "comments", "mod_items"])
          for s in forums}
    keys = pd.concat([fq[s][["uid", "quarter"]] for s in forums]).drop_duplicates()

    # 1. activity outside each forum, one pass over every subreddit
    parts = []
    for r in tqdm(rows, desc="Home communities", unit="sub", dynamic_ncols=True):
        o = norm_sub(r["subreddit"])
        d = pd.read_parquet(net / "user_quarter" / f"{o}.parquet", columns=["uid", "quarter", "items", "tier"])
        d = d.merge(keys, on=["uid", "quarter"])
        if len(d):
            parts.append(pd.DataFrame({"uid": d.uid.to_numpy(), "quarter": d.quarter.to_numpy(np.int32),
                                       "sub": o, "home": cat[o], "items": d["items"].to_numpy(np.int32),
                                       "regular": (d.tier == "regular").to_numpy()}))
    allo = pd.concat(parts, ignore_index=True) if parts else pd.DataFrame(
        columns=["uid", "quarter", "sub", "home", "items", "regular"])
    del parts

    # political subreddits by type: partisan left / partisan right / other political
    ptype = {norm_sub(r["subreddit"]): PARTISAN.get(r.get("community_type", ""), "other")
             for r in rows if r.get("category", "") in POLITICS}
    ctype = {norm_sub(r["subreddit"]): r.get("community_type", "") or r.get("category", "") for r in rows
             if r.get("category", "") in POLITICS}
    pol_all = allo[allo["sub"].isin(list(ptype))].assign(pt=lambda x: x["sub"].map(ptype))
    pol_long = pol_all[["uid", "quarter", "sub"]].drop_duplicates()        # who posted where, for political_subreddits.csv
    psub_rows = []
    pol_all = (pol_all.pivot_table(index=["uid", "quarter"], columns="pt", values="items", aggfunc="sum", fill_value=0)
               .reindex(columns=["left", "right", "other"], fill_value=0).reset_index()) if len(pol_all) else None
    prof_rows = []
    mm_rows, as_rows, comp_rows, ei_rows, brk_rows, th_rows, prim_rows, pol_rows = [], [], [], [], [], [], [], []
    for s in forums:
        for old in list(mix_dir.glob(f"{s}_*_sample_*.csv.gz")) + list(mix_dir.glob(f"{s}_*_regulars_home.csv.gz")):
            old.unlink()                              # files from an earlier run, possibly for quarters now skipped
        f = fq[s]
        h = assign_homes(allo[allo["sub"] != s], HOMES)
        f = f.merge(h, on=["uid", "quarter"], how="left")
        f["home"] = f.home.fillna(ONLY)
        f["regular_types"] = f.regular_types.fillna(0).astype(int)
        f["ai_sub"] = f.ai_sub.map(lambda x: name.get(x, x) if isinstance(x, str) else "")
        # how much of each user's activity in the sample is in this forum (1 = only here)
        f["forum_share"] = (f["items"] / (f["items"] + f.items_elsewhere.fillna(0))).round(4)
        g = f.groupby(["quarter", "tier"]).agg(users=("uid", "size"),
                                              mainly_here=("forum_share", lambda x: int((x > 0.5).sum())),
                                              only_here=("forum_share", lambda x: int((x >= 1).sum())),
                                              median_forum_share=("forum_share", "median")).reset_index()
        g["mainly_here_share"] = (g.mainly_here / g.users).round(4)
        g["only_here_share"] = (g.only_here / g.users).round(4)
        g["quarter"] = g.quarter.map(quarter_label)
        g.insert(0, "forum", name[s])
        prim_rows.append(g)
        # users whose home is political: their activity in the forum vs in political subreddits
        p_ = f[f.home.str.startswith("Politics")].copy()
        if len(p_):
            p_["politics_share"] = p_.politics_items / (p_["items"] + p_.items_elsewhere)
            p_["forum_vs_politics"] = p_["items"] / (p_["items"] + p_.politics_items)
            g = p_.groupby(["quarter", "home", "tier"]).agg(
                users=("uid", "size"), items_in_forum=("items", "sum"), items_in_politics=("politics_items", "sum"),
                median_forum_share=("forum_share", "median"), median_politics_share=("politics_share", "median"),
                median_forum_vs_politics=("forum_vs_politics", "median"),
                more_in_forum=("forum_vs_politics", lambda x: float((x > 0.5).mean()))).reset_index()
            g["forum_vs_politics_items"] = (g.items_in_forum / (g.items_in_forum + g.items_in_politics)).round(4)
            g = g.round(4)
            g["quarter"] = g.quarter.map(quarter_label)
            g.insert(0, "forum", name[s])
            pol_rows.append(g)
        # do users of each home community also post or comment in partisan subreddits?
        pf = f[["uid", "quarter", "home", "tier"]]
        pf = pf.merge(pol_all, on=["uid", "quarter"], how="left") if pol_all is not None else pf.assign(
            left=0, right=0, other=0)
        lf, rt, ot = (pf[c].fillna(0).to_numpy() > 0 for c in ("left", "right", "other"))
        pf = pf.assign(profile=np.select([lf & rt, lf, rt, ot], PROFILE[:4], PROFILE[4]))
        for tier_, x in [("all", pf), *pf.groupby("tier")]:
            g = x.groupby(["quarter", "home"]).profile.value_counts().unstack(fill_value=0).reindex(
                columns=PROFILE, fill_value=0)
            g.insert(0, "users", g.sum(axis=1))
            g = g.reset_index()
            g.insert(2, "tier", tier_)
            g["quarter"] = g.quarter.map(quarter_label)
            g.insert(0, "forum", name[s])
            prof_rows.append(g)
        # the same users: which political subreddits, by name (each user counted once per subreddit)
        if len(pol_long):
            x = f[["uid", "quarter", "home"]].merge(pol_long, on=["uid", "quarter"])
            if len(x):
                g = x.groupby(["quarter", "home", "sub"]).uid.nunique().rename("users_there").reset_index()
                g = g.merge(f.groupby(["quarter", "home"]).uid.size().rename("users").reset_index(), on=["quarter", "home"])
                g["share"] = (g.users_there / g.users).round(4)
                g["subreddit"] = g["sub"].map(lambda v: name.get(v, v))
                g["community_type"] = g["sub"].map(ctype)
                g["partisan"] = g["sub"].map(ptype)
                g["quarter"] = g.quarter.map(quarter_label)
                g.insert(0, "forum", name[s])
                psub_rows.append(g.drop(columns="sub"))
        ut = read_with_uids(users / "user_thread" / f"{s}.parquet", ["user", "thread", "comments", "first_month"])
        ut["fm"] = month_int(ut.first_month)
        tm = ut.groupby("thread").fm.min()
        flair = pd.Series(dtype=object)
        th_f = users / "threads" / f"{s}.parquet"
        if th_f.exists():
            th = pd.read_parquet(th_f, columns=["thread", "month", "flair"])
            if len(th):
                tm.update(pd.Series(month_int(th.month), index=th.thread.to_numpy()))
                flair = th.set_index("thread").flair
        ut = ut.join((tm // 3).astype(np.int32).rename("quarter"), on="thread")
        ut = ut.join(ut.groupby("thread").size().rename("n_all"), on="thread")
        ut = ut.join(flair.rename("flair"), on="thread")
        ut["flair"] = ut.flair.fillna("(no flair)")
        ut = ut.merge(f[["uid", "quarter", "home", "tier"]], on=["uid", "quarter"], how="left")
        ut["home"] = ut.home.fillna(ONLY)
        ut["tier"] = ut.tier.fillna("one-off")
        user_rows = []
        for q, t in tqdm(ut.groupby("quarter"), desc=f"r/{s}", unit="quarter", dynamic_ncols=True, leave=False):
            ql = quarter_label(q)
            fqq = f[f.quarter == q]
            if t.uid.nunique() < args.min_commenters:
                continue
            for version, tt in (("all commenters", t), ("regulars only", t[t.tier == "regular"])):
                if tt.uid.nunique() < 2:
                    continue
                m, u = mixing_from_threads(tt, HOMES)
                r_, e, a = assortativity(m)
                as_rows.append({"forum": name[s], "quarter": ql, "version": version, "users": tt.uid.nunique(),
                                "assortativity": round(r_, 4) if r_ == r_ else None,
                                "within_community_share": round(float(np.trace(e)), 4)})
                for i, gi in enumerate(HOMES):
                    for j, gj in enumerate(HOMES):
                        if j < i or (a[i] == 0 and a[j] == 0):
                            continue
                        obs = e[i, j] if i == j else 2 * e[i, j]
                        exp = a[i] * a[j] if i == j else 2 * a[i] * a[j]
                        mm_rows.append({"forum": name[s], "quarter": ql, "version": version, "home_a": gi,
                                        "home_b": gj, "tie_share": round(float(obs), 5),
                                        "expected_share": round(float(exp), 5),
                                        "ratio": round(float(obs / exp), 3) if exp > 0 else None})
                if version == "all commenters":
                    u = u.join(fqq.set_index("uid")[["home", "tier", "items", "posts", "comments", "mod_items",
                                                     "regular_types", "home2", "ai_sub", "forum_share"]], how="left")
                    u["home"] = u.home.fillna(ONLY)
                    u["tier"] = u.tier.fillna("one-off")
                    u["threads"] = t.groupby("uid").thread.nunique()
                    u["quarter"] = ql
                    user_rows.append(u.reset_index())
                    for (hm, tr), g in u.groupby(["home", "tier"]):
                        ei_rows.append({"forum": name[s], "quarter": ql, "home": hm, "tier": tr, "users": len(g),
                                        "mean_ei": round(float(g.ei.mean()), 4),
                                        "external_share": round(float(g.external.sum() / (g.external.sum() + g.internal.sum())), 4)
                                        if (g.external.sum() + g.internal.sum()) > 0 else None,
                                        "mean_communities_met": round(float(g.communities_met.mean()), 3)})
                    top = (u[u.tier == "regular"].sort_values(["communities_met", "ei"], ascending=False)
                           .head(args.top_brokers))
                    for rank, (_, b) in enumerate(top.iterrows(), 1):
                        brk_rows.append({"forum": name[s], "quarter": ql, "rank": rank, "home": b.home,
                                         "second_community": b.home2 if isinstance(b.home2, str) else "",
                                         "tier": b.tier, "communities_met": int(b.communities_met),
                                         "ei": b.ei, "items": signif2(b["items"]),
                                         "threads": int(b.threads), "regular_in_types": int(b.regular_types),
                                         "moderator": bool(b.mod_items > 0) if b.mod_items == b.mod_items else False})
            # composition
            c = t.groupby(["home", "tier"]).agg(users=("uid", "nunique"), comments=("comments", "sum")).reset_index()
            c.insert(0, "quarter", ql)
            c.insert(0, "forum", name[s])
            comp_rows.append(c)
            # threads by flair
            th_codes, th_ids = pd.factorize(t.thread)
            hi = t.home.map({h_: i for i, h_ in enumerate(HOMES)}).to_numpy()
            cnt = sp.csr_matrix((np.ones(len(t)), (th_codes, hi)), shape=(len(th_ids), len(HOMES))).toarray()
            dv = pd.Series(diversity(cnt), index=th_ids)
            fl = t.groupby("thread").flair.first().reindex(th_ids)
            top_fl = t.groupby("flair").comments.sum().nlargest(15).index
            fl = fl.where(fl.isin(top_fl), "(other flairs)")
            tf = pd.DataFrame({"flair": fl.to_numpy(), "diversity": dv.to_numpy(),
                               "commenters": cnt.sum(axis=1)})
            tf = tf[tf.commenters >= 2]
            share = (t.assign(flair=t.flair.where(t.flair.isin(top_fl), "(other flairs)"))
                     .pivot_table(index="flair", columns="home", values="comments", aggfunc="sum", fill_value=0))
            share = share.div(share.sum(axis=1), axis=0).round(4)
            g = tf.groupby("flair").agg(threads=("diversity", "size"), mean_diversity=("diversity", "mean"),
                                        median_commenters=("commenters", "median"))
            g = g.join(share, how="left").reset_index()
            g.insert(0, "quarter", ql)
            g.insert(0, "forum", name[s])
            th_rows.append(g)
            # sociogram sample
            nodes = t.groupby("uid").agg(tier=("tier", "first"), home=("home", "first")).reset_index()
            pick = []
            for tr, k in zip(["regular", "occasional", "one-off"], args.sample):
                ids = nodes.loc[nodes.tier == tr, "uid"].to_numpy()
                if len(ids):
                    pick.append(rng.choice(ids, size=min(k, len(ids)), replace=False))
            pick = np.concatenate(pick) if pick else np.array([], dtype=np.uint64)
            ts = t[t.uid.isin(pick)]
            if len(ts) > 1:
                u_ix = pd.Index(np.unique(ts.uid.to_numpy()))
                tc, tu = pd.factorize(ts.thread)
                w = (1.0 / (ts.groupby("thread").n_all.first() - 1)).reindex(tu).to_numpy()
                b = sp.csr_matrix((np.ones(len(ts)), (u_ix.get_indexer(ts.uid), tc)), shape=(len(u_ix), len(tu)))
                shared = sp.triu(b @ b.T, k=1).tocsr(); shared.sort_indices()
                frac = sp.triu(b @ sp.diags(w) @ b.T, k=1).tocsr(); frac.sort_indices()
                co = shared.tocoo()
                pd.DataFrame({"user_a": uid_str(u_ix[co.row]), "user_b": uid_str(u_ix[co.col]),
                              "shared_threads": co.data.astype(int), "weight_frac": frac.data.round(6)}
                             ).to_csv(mix_dir / f"{s}_{ql}_sample_edges.csv.gz", index=False)
                un = user_rows[-1].set_index("uid").reindex(u_ix)[["home", "ai_sub", "forum_share", "tier", "items",
                                                                   "mod_items", "ei", "communities_met"]]
                un.insert(0, "user", uid_str(u_ix.to_numpy()))
                un.to_csv(mix_dir / f"{s}_{ql}_sample_nodes.csv.gz", index=False)
            # every regular's home community, for 10's sociogram
            rg = user_rows[-1] if user_rows and user_rows[-1].quarter.iloc[0] == ql else None
            if rg is not None:
                rg = rg[rg.tier == "regular"][["uid", "home", "home2", "ai_sub", "forum_share", "ei", "communities_met",
                                               "regular_types"]]
                rg.insert(0, "user", uid_str(rg.pop("uid").to_numpy()))
                rg.to_csv(mix_dir / f"{s}_{ql}_regulars_home.csv.gz", index=False)
        if user_rows:
            ur = pd.concat(user_rows, ignore_index=True)
            ur.insert(0, "user", uid_str(ur.pop("uid").to_numpy()))
            ur.to_parquet(mix_dir / f"{s}_users.parquet", index=False)
        tqdm.write(f"  r/{s}: {len(user_rows)} quarters")

    k = args.min_cell
    pd.DataFrame(mm_rows).to_csv(out / "mixing_matrix.csv", index=False)
    if prim_rows:
        pd.concat(prim_rows, ignore_index=True).to_csv(out / "primary_forum.csv", index=False)
    pd.DataFrame(as_rows).to_csv(out / "assortativity.csv", index=False)
    if comp_rows:
        c = pd.concat(comp_rows, ignore_index=True)
        c["share_of_users"] = (c.users / c.groupby(["forum", "quarter"]).users.transform("sum")).round(4)
        c["users"] = c.users.astype(float).where(c.users >= k)
        c.to_csv(out / "home_composition.csv", index=False)
    if ei_rows:
        e = pd.DataFrame(ei_rows)
        e = e[e.users >= k]
        e.to_csv(out / "ei_by_group.csv", index=False)
    pd.DataFrame(brk_rows).to_csv(out / "brokers.csv", index=False)
    if pol_rows:
        pa_ = pd.concat(pol_rows, ignore_index=True)
        pa_ = pa_[pa_.users >= k]
        pa_.to_csv(out / "politics_activity.csv", index=False)
    if prof_rows:
        pr = pd.concat(prof_rows, ignore_index=True)
        pr = pr[pr.users >= k].copy()
        for c_ in PROFILE:                                         # counts under the cell minimum blanked
            pr[c_ + " (share)"] = (pr[c_] / pr.users).round(4)
            pr[c_] = pr[c_].astype(float).where(pr[c_] >= k)
        pr.to_csv(out / "political_profile.csv", index=False)
    if psub_rows:
        ps = pd.concat(psub_rows, ignore_index=True)
        ps = ps[(ps.users >= k) & (ps.users_there >= k)]          # cells under the minimum left out
        ps = ps[["forum", "quarter", "home", "users", "subreddit", "community_type", "partisan", "users_there", "share"]]
        ps.sort_values(["forum", "quarter", "home", "share"], ascending=[True, True, True, False]).to_csv(
            out / "political_subreddits.csv", index=False)
    if th_rows:
        pd.concat(th_rows, ignore_index=True).to_csv(out / "thread_mix.csv", index=False)
    info = {"started": started.isoformat(timespec="seconds"), "finished": datetime.now().isoformat(timespec="seconds"),
            "command": sys.argv, "forums": forums, "homes": HOMES, "split_politics": args.split_politics,
            "leans": {**LEAN_OF, "(other political types)": LEANS[2]} if args.split_politics else None, "sample": args.sample, "seed": args.seed,
            "min_commenters": args.min_commenters}
    (out / "run_info.json").write_text(json.dumps(info, indent=2))
    print(f"Done: {out}")


if __name__ == "__main__":
    main()
