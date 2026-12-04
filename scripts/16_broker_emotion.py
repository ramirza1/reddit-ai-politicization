"""Stage 16: do brokers amplify or calm the threads they join? Collective emotion around key actors.

    python scripts/16_broker_emotion.py                                   # each forum's latest quarter from 10
    python scripts/16_broker_emotion.py --forums antiai --quarters 2026Q3

Run 10_key_actors.R (who is a broker) and 12_mixing.py (who bridges home communities) first. Reads the forum's
comments for the quarter (text, thread, parent, time), pseudonymizes authors in memory with 02's key, and scores
each comment's valence. Writes aggregates only: no text, no IDs.

Valence, for now: VADER's compound score, one scale from -1 (negative) to +1 (positive) (Hutto & Gilbert 2014).
Intensity = |valence|. Both are placeholders for the LLM measure planned in docs/valence-arousal (VADER measures
neither arousal nor emotion directed at a target); swap the score column when that exists (--scores, below).

Groups (regulars in the quarter, from 10's per-node file for the largest component of 03's network):
  Broker                 lowest --quantile (default 10%) of the eigenvector-on-betweenness residual
  Central                highest --quantile of the residual ("central among the central")
  Cross-community        the --quantile of regulars meeting the most other home communities in their threads (12)
  Other regulars         the rest of the largest component (comparison group)
  Occasional, One-off    non-regulars (12's tiers)
A user can be both broker and cross-community; each group is compared with Other regulars.

The collective-emotion dimensions (Goldenberg & Cao 2026) at thread level: volume (commenters), valence (mean),
intensity (mean |valence|) and unity (1 - SD of valence: 1 = everyone in the same tone).

1. own_expression.csv   per group: users, comments, mean valence, intensity, share of comments negative (< -0.05)
                        and positive (> 0.05); user-level means with bootstrap 95% intervals (resampling users)
2. thread_context.csv   threads (with --min-thread comments) with and without a broker / central / cross-community
                        user, by thread size: the four dimensions
3. entry_change.csv     when a group member first comments in a thread: the --window comments by others after it
                        minus the --window before it (valence, intensity, unity). Calming = intensity down / unity up.
                        Compared with the same change after other regulars' entries (bootstrap 95% intervals)
4. replies.csv          direct replies to group members' comments: valence and intensity of the replies, shares
                        negative and positive, and how closely reply valence follows the parent's (correlation)
5. emotion_network.csv  the quarter's co-participation network (users with --active comments, ties = --min-shared
                        shared threads, fractional weights as in 03; the --max-nodes most active if larger), each user
                        scored by the mean valence (and intensity) of their own comments that quarter:
                        emotional assortativity = weighted correlation of tied users' scores, against the same with
                        the scores shuffled across users (--perms times): does who meets whom sort by tone?
6. neighbour_spread.csv per group: how much the scores of the people each member shares threads with vary (weighted
                        SD of neighbours' scores) and their mean. Brokers who bridge emotionally different people should
                        have a higher spread than other regulars. Bootstrap 95% intervals (resampling users).
Figures (outputs/figures/broker_emotion/<run id>/), one panel per forum, the same scale in every panel:
  E1   mean valence of each group's own comments (user means, then the group mean); E1b shares negative / positive
  E3   mean valence of the replies each group receives
  E4   sociogram coloured by each user's mean valence, key actors marked, with the network numbers; E4b by intensity
  E2_entry_change_table.csv: entry change minus Other regulars' (no figure: the changes are near zero)

--scores PATH: a Parquet or CSV of id, valence (and optionally intensity) to use instead of VADER, e.g. LLM ratings.
"""
from __future__ import annotations

import argparse
import importlib
import json
import sys
from itertools import islice
from datetime import datetime, timezone

import numpy as np
import pandas as pd
import scipy.sparse as sp
from tqdm import tqdm

from common import (REPO, is_bot, load_bot_ids, load_paths, norm_sub, parquet_files, quarter_index, read_columns,
                    uid64)

ua = importlib.import_module("02_user_activity")
FORUMS = ["antiai", "technology", "accelerate"]
GROUPS = ["Broker", "Central", "Cross-community", "Other regulars", "Occasional", "One-off"]
FLAGS = ["Broker", "Central", "Cross-community"]
GONE = {"[deleted]", "[removed]", ""}
SIZE_BINS = [5, 10, 20, 50, np.inf]
SIZE_LAB = ["5-9", "10-19", "20-49", "50+"]


def quarter_bounds(label: str) -> tuple[int, int]:
    q = quarter_index(label)
    y, m = 1970 + q // 4, (q % 4) * 3 + 1
    lo = datetime(y, m, 1, tzinfo=timezone.utc)
    hi = datetime(y + (m == 10), (m + 3 - 1) % 12 + 1, 1, tzinfo=timezone.utc)
    return int(lo.timestamp()), int(hi.timestamp())


def vader_scores(text: pd.Series) -> np.ndarray:
    try:
        from vaderSentiment.vaderSentiment import SentimentIntensityAnalyzer
    except ImportError:
        raise SystemExit("VADER is not installed: pip install vaderSentiment (or pass --scores)")
    an = SentimentIntensityAnalyzer()
    return np.array([an.polarity_scores(x)["compound"] for x in tqdm(text, desc="  VADER", unit="comment",
                                                                      dynamic_ncols=True, leave=False, mininterval=5)])


def load_comments(derived, s: str, lo: int, hi: int, pseud, templates: set[str]) -> pd.DataFrame:
    parts = []
    years = set(range(datetime.fromtimestamp(lo, timezone.utc).year, datetime.fromtimestamp(hi - 1, timezone.utc).year + 1))
    for _, f in parquet_files(derived, s, "comments", years):
        t = read_columns(f, ["id", "created_utc", "author", "link_id", "parent_id", "body"])
        ts = t["created_utc"].to_numpy(zero_copy_only=False).astype("int64")
        a = t["author"].to_pandas()
        body = t["body"].to_pandas().fillna("")
        ok = ((ts >= lo) & (ts < hi) & ~a.fillna("").isin(GONE).to_numpy() & ~is_bot(a)
              & ~body.str.strip().isin(GONE).to_numpy())
        if templates:
            ok &= ~t["id"].to_pandas().isin(templates).to_numpy()
        if not ok.any():
            continue
        parts.append(pd.DataFrame({"id": t["id"].to_pandas()[ok].to_numpy(), "ts": ts[ok],
                                   "uid": uid64(pseud.of(a.to_numpy()[ok])),
                                   "thread": t["link_id"].to_pandas()[ok].str.removeprefix("t3_").to_numpy(),
                                   "parent": t["parent_id"].to_pandas()[ok].to_numpy(),
                                   "text": body[ok].to_numpy()}))
    return pd.concat(parts, ignore_index=True) if parts else pd.DataFrame(
        columns=["id", "ts", "uid", "thread", "parent", "text"])


def boot_ci(x: np.ndarray, rng, reps: int = 1000) -> tuple[float, float]:
    x = np.asarray(x, dtype=float)
    x = x[~np.isnan(x)]
    if len(x) < 2:
        return (np.nan, np.nan)
    m = rng.choice(x, size=(reps, len(x)), replace=True).mean(axis=1) if len(x) * reps <= 5e7 else \
        np.array([rng.choice(x, size=len(x)).mean() for _ in range(reps)])
    return tuple(np.round(np.percentile(m, [2.5, 97.5]), 4))


def unity(v: np.ndarray) -> float:
    return float(1 - np.std(v)) if len(v) > 1 else np.nan


def main() -> None:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--forums", nargs="+", default=FORUMS)
    ap.add_argument("--quarters", nargs="+", help="default: each forum's latest quarter with a key-actor file")
    ap.add_argument("--quantile", type=float, default=0.10)
    ap.add_argument("--min-thread", type=int, default=5, help="comments for a thread to count in the thread measures")
    ap.add_argument("--window", type=int, default=5, help="comments by others before and after an entry")
    ap.add_argument("--scores", help="Parquet/CSV with id, valence[, intensity] to use instead of VADER")
    ap.add_argument("--active", type=int, default=3, help="comments in the quarter to be in the emotion network")
    ap.add_argument("--min-shared", type=int, default=2, help="shared threads for a tie")
    ap.add_argument("--max-nodes", type=int, default=5000, help="network on the most active users if larger")
    ap.add_argument("--sociogram-n", type=int, default=300, help="users drawn: key actors, top 150 by ties, random rest")
    ap.add_argument("--perms", type=int, default=200, help="shuffles for the chance level of emotional assortativity")
    ap.add_argument("--min-cell", type=int, default=10)
    ap.add_argument("--seed", type=int, default=7847)
    ap.add_argument("--config")
    args = ap.parse_args()

    paths = load_paths(args.config)
    derived, work = paths["derived_root"], paths["work_root"]
    ka_dir, mix_dir = work / "networks" / "key_actors", work / "networks" / "mixing"
    out = paths.get("outputs_root", REPO / "outputs") / "broker_emotion"
    fig = paths.get("outputs_root", REPO / "outputs") / "figures" / "broker_emotion" / datetime.now().strftime("%Y%m%d_%H%M%S")
    for d_ in (out, fig):
        d_.mkdir(parents=True, exist_ok=True)
    pseud = ua.Pseudonyms(ua.load_key(paths.get("private_root"), create=False))
    templates = load_bot_ids(work)
    rng = np.random.default_rng(args.seed)
    ext = None
    if args.scores:
        ext = pd.read_parquet(args.scores) if args.scores.endswith(".parquet") else pd.read_csv(args.scores)
        ext = ext.set_index("id")
    started = datetime.now()
    own_rows, ctx_rows, ent_rows, rep_rows, net_rows, spr_rows, info = [], [], [], [], [], [], {}
    ent_diff_rows, socio = [], {}

    for s in [norm_sub(f) for f in args.forums]:
        qs = args.quarters or sorted(p.stem.split("_")[-1] for p in ka_dir.glob(f"{s}_*.csv"))[-1:]
        for q in qs:
            kf = ka_dir / f"{s}_{q}.csv"
            if not kf.exists():
                tqdm.write(f"r/{s} {q}: no key-actor file (run 10_key_actors.R); skipped")
                continue
            k = pd.read_csv(kf, usecols=["user", "res"])
            k["uid"] = uid64(k.user.to_numpy())
            lo_r, hi_r = k.res.quantile(args.quantile), k.res.quantile(1 - args.quantile)
            flags = pd.DataFrame(False, index=k.uid.to_numpy(), columns=FLAGS)
            flags["Broker"] = (k.res <= lo_r).to_numpy()
            flags["Central"] = (k.res >= hi_r).to_numpy()
            tiers = pd.Series(dtype=object)
            uf = mix_dir / f"{s}_users.parquet"
            if uf.exists():
                u = pd.read_parquet(uf, columns=["user", "quarter", "tier", "communities_met", "ei"])
                u = u[u.quarter == q]
                u["uid"] = uid64(u.user.to_numpy())
                tiers = u.set_index("uid").tier
                reg = u[u.tier == "regular"].sort_values(["communities_met", "ei"], ascending=False)
                cc = set(reg.uid.head(max(1, int(round(len(reg) * args.quantile)))))
                flags["Cross-community"] = flags.index.isin(list(cc))
            else:
                tqdm.write(f"  r/{s}: no 12 output; Cross-community and non-regular groups left out")
            lo, hi = quarter_bounds(q)
            tqdm.write(f"r/{s} {q}: reading comments")
            c = load_comments(derived, s, lo, hi, pseud, templates)
            if not len(c):
                continue
            if ext is not None:
                c = c.join(ext[["valence"] + (["intensity"] if "intensity" in ext else [])], on="id")
                c = c[c.valence.notna()]
            else:
                c["valence"] = vader_scores(c.text)
            if "intensity" not in c:
                c["intensity"] = c.valence.abs()
            c = c.drop(columns="text").sort_values(["thread", "ts"]).reset_index(drop=True)
            # group of each comment's author (flags can overlap; non-regulars by 12's tier)
            in_lc = c.uid.isin(flags.index)
            tier = c.uid.map(tiers)
            c["base"] = np.where(in_lc, "Other regulars", np.where(tier == "occasional", "Occasional",
                                 np.where(tier == "one-off", "One-off", np.where(tier == "regular", "Regular outside the core", ""))))
            for fl in FLAGS:
                c[fl] = c.uid.map(flags[fl]).fillna(False).astype(bool)

            def members(g):
                if g in FLAGS:
                    return c[g].to_numpy()
                if g == "Other regulars":
                    return (c.base == g).to_numpy() & ~c[FLAGS].any(axis=1).to_numpy()
                return (c.base == g).to_numpy()

            # 1. own expression
            for g in GROUPS:
                x = c[members(g)]
                if x.uid.nunique() < args.min_cell:
                    continue
                um = x.groupby("uid").agg(v=("valence", "mean"), i=("intensity", "mean"))
                own_rows.append({"forum": s, "quarter": q, "group": g, "users": x.uid.nunique(), "comments": len(x),
                                 "mean_valence": round(um.v.mean(), 4), "valence_ci": boot_ci(um.v, rng),
                                 "mean_intensity": round(um.i.mean(), 4), "intensity_ci": boot_ci(um.i, rng),
                                 "share_negative": round(float((x.valence < -0.05).mean()), 4),
                                 "share_positive": round(float((x.valence > 0.05).mean()), 4)})
            # 2. thread context
            th = c.groupby("thread").agg(n=("id", "size"), commenters=("uid", "nunique"), valence=("valence", "mean"),
                                         intensity=("intensity", "mean"), sd=("valence", "std"),
                                         **{fl: (fl, "max") for fl in FLAGS})
            th = th[th.n >= args.min_thread]
            th["unity"] = 1 - th.sd
            th["size"] = pd.cut(th.n, SIZE_BINS, right=False, labels=SIZE_LAB)
            for fl in FLAGS:
                for (sz, has), d_ in th.groupby(["size", fl], observed=True):
                    if len(d_) < args.min_cell:
                        continue
                    ctx_rows.append({"forum": s, "quarter": q, "group": fl, "with_member": bool(has), "size": sz,
                                     "threads": len(d_), "median_commenters": float(d_.commenters.median()),
                                     "mean_valence": round(d_.valence.mean(), 4), "mean_intensity": round(d_.intensity.mean(), 4),
                                     "mean_unity": round(d_.unity.mean(), 4)})
            # 3. entry change: first comment of each member in a thread; others' comments before vs after
            c["pos"] = c.groupby("thread").cumcount()
            w = args.window
            vv, ii, uu = c.valence.to_numpy(), c.intensity.to_numpy(), c.uid.to_numpy()
            starts = c.groupby("thread").pos.transform("size").to_numpy()
            idx_of_thread_start = (np.arange(len(c)) - c.pos.to_numpy())
            base_ch = None
            for g in ["Other regulars", *FLAGS]:
                m = members(g)
                first = c[m].drop_duplicates(["thread", "uid"]).index.to_numpy()
                ch = []
                for r in first:
                    a0 = idx_of_thread_start[r]
                    before = list(islice((j for j in range(r - 1, a0 - 1, -1) if uu[j] != uu[r]), w))
                    after = list(islice((j for j in range(r + 1, a0 + starts[r]) if uu[j] != uu[r]), w))
                    if len(before) < w or len(after) < w:
                        continue
                    ch.append((vv[after].mean() - vv[before].mean(), ii[after].mean() - ii[before].mean(),
                               unity(vv[after]) - unity(vv[before]), np.abs(vv[after]).mean() - np.abs(vv[before]).mean()))
                if len(ch) < args.min_cell:
                    continue
                ch = np.array(ch)
                row = {"forum": s, "quarter": q, "group": g, "entries": len(ch)}
                for j, nm in enumerate(["valence_change", "intensity_change", "unity_change"]):
                    row[nm] = round(float(ch[:, j].mean()), 4)
                    row[nm + "_ci"] = boot_ci(ch[:, j], rng)
                ent_rows.append(row)
                if g == "Other regulars":
                    base_ch = ch
                elif base_ch is not None:                # the change after a key actor's entry minus after others'
                    d_row = {"forum": s, "quarter": q, "group": g, "entries": len(ch), "other_regulars_entries": len(base_ch)}
                    for j, nm in enumerate(["valence", "intensity", "unity"]):
                        diff = ch[:, j].mean() - base_ch[:, j].mean()
                        bs = [rng.choice(ch[:, j], len(ch)).mean() - rng.choice(base_ch[:, j], len(base_ch)).mean()
                              for _ in range(1000)]
                        d_row[f"{nm}_change_vs_others"] = round(float(diff), 4)
                        d_row[f"{nm}_lo"], d_row[f"{nm}_hi"] = np.round(np.percentile(bs, [2.5, 97.5]), 4)
                    ent_diff_rows.append(d_row)
            # 4. replies to members' comments
            parent_val = pd.Series(vv, index="t1_" + c.id)
            c["parent_valence"] = c.parent.map(parent_val)
            author_of = pd.Series(uu, index="t1_" + c.id)
            c["parent_uid"] = c.parent.map(author_of)
            rp = c[c.parent_valence.notna() & (c.parent_uid != c.uid)]
            for g in [*FLAGS, "Other regulars", "Occasional", "One-off"]:
                pm = c[members(g)]
                x = rp[rp.parent.isin("t1_" + pm.id)]
                if len(x) < args.min_cell:
                    continue
                rep_rows.append({"forum": s, "quarter": q, "group": g, "replies": len(x),
                                 "mean_reply_valence": round(x.valence.mean(), 4),
                                 "reply_valence_ci": boot_ci(x.valence.to_numpy(), rng),
                                 "mean_reply_intensity": round(x.intensity.mean(), 4),
                                 "reply_intensity_ci": boot_ci(x.intensity.to_numpy(), rng),
                                 "reply_share_negative": round(float((x.valence < -0.05).mean()), 4),
                                 "reply_share_positive": round(float((x.valence > 0.05).mean()), 4),
                                 "mean_parent_valence": round(x.parent_valence.mean(), 4),
                                 "reply_parent_correlation": round(float(np.corrcoef(x.valence, x.parent_valence)[0, 1]), 4)
                                 if x.valence.std() > 0 and x.parent_valence.std() > 0 else None})
            # 5-6. emotion network: who shares threads with whom, each user scored by their own comments
            grp_of = pd.Series("", index=pd.Index(c.uid.unique()))
            for g_ in ["One-off", "Occasional", "Other regulars", *FLAGS[::-1]]:
                grp_of.loc[c.uid[members(g_)].unique()] = g_
            nr, sr, sc = emotion_network(c, grp_of, args, rng)
            if nr:
                net_rows += [{"forum": s, "quarter": q, **r_} for r_ in nr]
                spr_rows += [{"forum": s, "quarter": q, **r_} for r_ in sr]
                socio[(s, q)] = sc
            info[f"{s}_{q}"] = {"comments": len(c), "regulars_in_core": len(k),
                                "flags": {fl: int(flags[fl].sum()) for fl in FLAGS},
                                "measure": "external scores" if ext is not None else "VADER compound"}
            tqdm.write(f"  {len(c):,} comments scored; brokers {int(flags['Broker'].sum())}, central "
                       f"{int(flags['Central'].sum())}, cross-community {int(flags['Cross-community'].sum())}")

    tabs = {"own_expression": own_rows, "thread_context": ctx_rows, "entry_change": ent_rows, "replies": rep_rows,
            "emotion_network": net_rows, "neighbour_spread": spr_rows}
    for nm, r in tabs.items():
        d_ = pd.DataFrame(r)
        for col in [x for x in d_.columns if x.endswith("_ci")]:
            d_[col.replace("_ci", "_lo")] = d_[col].map(lambda t: t[0])
            d_[col.replace("_ci", "_hi")] = d_[col].map(lambda t: t[1])
            d_ = d_.drop(columns=col)
        d_.to_csv(out / f"{nm}.csv", index=False)
        tabs[nm] = d_
    pd.DataFrame(ent_diff_rows).to_csv(fig / "E2_entry_change_table.csv", index=False)
    figures(tabs, fig, socio)
    (out / "run_info.json").write_text(json.dumps({
        "started": started.isoformat(timespec="seconds"), "finished": datetime.now().isoformat(timespec="seconds"),
        "command": sys.argv, "quantile": args.quantile, "window": args.window, "min_thread": args.min_thread,
        "active": args.active, "min_shared": args.min_shared, "max_nodes": args.max_nodes, "perms": args.perms,
        "runs": info}, indent=2))
    print(f"Done: {out}\nFigures: {fig}")


def wcorr(x: np.ndarray, y: np.ndarray, w: np.ndarray) -> float:
    mx_, my_ = np.average(x, weights=w), np.average(y, weights=w)
    cov = np.average((x - mx_) * (y - my_), weights=w)
    sx, sy = np.sqrt(np.average((x - mx_) ** 2, weights=w)), np.sqrt(np.average((y - my_) ** 2, weights=w))
    return float(cov / (sx * sy)) if sx > 0 and sy > 0 else float("nan")


def emotion_network(c: pd.DataFrame, grp_of: pd.Series, args, rng):
    """Co-participation among active users in the quarter's threads, users scored by their own comments.
    Returns network rows (assortativity of valence and intensity vs shuffled), neighbour-spread rows by group, and a
    sociogram sample (node table and edges, pseudonymous IDs never written)."""
    n_c = c.groupby("uid").size()
    act = n_c[n_c >= args.active].sort_values(ascending=False).index[:args.max_nodes]
    if len(act) < 3:
        return [], [], None
    score = c[c.uid.isin(act)].groupby("uid").agg(valence=("valence", "mean"), intensity=("intensity", "mean"))
    n_all = c.groupby("thread").uid.nunique()
    ta = c[c.uid.isin(act)].drop_duplicates(["uid", "thread"])
    u_ix = pd.Index(act)
    tc, tu = pd.factorize(ta.thread)
    w = (1.0 / np.maximum(n_all.reindex(tu).to_numpy() - 1, 1)) * (n_all.reindex(tu).to_numpy() > 1)
    b = sp.csr_matrix((np.ones(len(ta)), (u_ix.get_indexer(ta.uid), tc)), shape=(len(u_ix), len(tu)))
    shared = sp.triu(b @ b.T, k=1).tocsr()
    frac = sp.triu(b @ sp.diags(w) @ b.T, k=1).tocsr()
    keep = shared.multiply(shared >= args.min_shared).astype(bool)
    frac = frac.multiply(keep).tocoo()
    i, j, wt = frac.row, frac.col, frac.data
    if len(wt) < 3:
        return [], [], None
    rows = []
    for var in ("valence", "intensity"):
        x = score[var].reindex(u_ix).to_numpy()
        xi, xj, ww = np.r_[x[i], x[j]], np.r_[x[j], x[i]], np.r_[wt, wt]       # each tie both ways
        r_ = wcorr(xi, xj, ww)
        null = []
        for _ in range(args.perms):
            xp = rng.permutation(x)
            null.append(wcorr(np.r_[xp[i], xp[j]], np.r_[xp[j], xp[i]], ww))
        null = np.array(null)
        rows.append({"score": var, "users": len(u_ix), "ties": len(wt), "assortativity": round(r_, 4),
                     "chance_mean": round(float(null.mean()), 4), "chance_lo": round(float(np.percentile(null, 2.5)), 4),
                     "chance_hi": round(float(np.percentile(null, 97.5)), 4),
                     "p_two_sided": round(float((np.abs(null - null.mean()) >= abs(r_ - null.mean())).mean()), 4)})
    # neighbour spread: weighted SD (and mean) of neighbours' valence, per user, then by group
    A = sp.coo_matrix((np.r_[wt, wt], (np.r_[i, j], np.r_[j, i])), shape=(len(u_ix), len(u_ix))).tocsr()
    deg_w = np.asarray(A.sum(axis=1)).ravel()
    spr = []
    groups = grp_of.reindex(u_ix).fillna("").to_numpy()
    for var in ("valence", "intensity"):
        x = score[var].reindex(u_ix).to_numpy()
        with np.errstate(invalid="ignore", divide="ignore"):
            nm = (A @ x) / deg_w
            nv = (A @ (x ** 2)) / deg_w - nm ** 2
        nsd = np.sqrt(np.clip(nv, 0, None))
        for g in GROUPS:
            sel = (groups == g) & (deg_w > 0)
            if sel.sum() < args.min_cell:
                continue
            spr.append({"score": var, "group": g, "users": int(sel.sum()),
                        "neighbour_spread": round(float(nsd[sel].mean()), 4),
                        "neighbour_spread_ci": boot_ci(nsd[sel], rng),
                        "neighbour_mean": round(float(nm[sel].mean()), 4),
                        "own_mean": round(float(x[sel].mean()), 4)})
    # sociogram sample: every key actor, the 150 with most ties, a random sample of the rest
    deg = np.bincount(np.r_[i, j], minlength=len(u_ix))
    key = np.flatnonzero(np.isin(groups, FLAGS) & (deg > 0))
    top = np.argsort(-deg, kind="stable")[:150]
    pick = np.union1d(key, top[deg[top] > 0])
    rest = np.setdiff1d(np.flatnonzero(deg > 0), pick)
    pick = np.union1d(pick, rng.choice(rest, size=min(len(rest), max(0, args.sociogram_n - len(pick))), replace=False))
    pos = {v: k_ for k_, v in enumerate(pick)}
    e_ok = np.isin(i, pick) & np.isin(j, pick)
    nodes = pd.DataFrame({"group": groups[pick], "valence": score.valence.reindex(u_ix[pick]).to_numpy(),
                          "intensity": score.intensity.reindex(u_ix[pick]).to_numpy(),
                          "comments": n_c.reindex(u_ix[pick]).to_numpy()})
    edges = pd.DataFrame({"a": [pos[v] for v in i[e_ok]], "b": [pos[v] for v in j[e_ok]], "w": wt[e_ok]})
    return rows, spr, {"nodes": nodes, "edges": edges, "net": rows}


def figures(t: dict, fig, socio: dict | None = None) -> None:
    import matplotlib
    matplotlib.use("Agg")
    import matplotlib.pyplot as plt
    from matplotlib.colors import TwoSlopeNorm, Normalize
    from matplotlib.lines import Line2D
    cols = {"Broker": "#E07B39", "Central": "#4477AA", "Cross-community": "#117733", "Other regulars": "#777777",
            "Occasional": "#AAAAAA", "One-off": "#CCCCCC"}
    note = ("Valence: VADER compound (-1 to +1), a placeholder until the LLM measure; intensity = |valence|, not arousal. "
            "Bars: bootstrap 95% intervals. Pseudonymous, aggregates only.")

    def panels_of(d):
        return d[["forum", "quarter"]].drop_duplicates().values.tolist()[:3]          # three panels at most

    def dots(d, col, lab, title, file, lo_c, hi_c):
        if d is None or not len(d) or col not in d:
            return
        keys = panels_of(d)
        f_, axes = plt.subplots(1, len(keys), figsize=(max(4.3 * len(keys) + 1.2, 11), 3.8), squeeze=False, sharex=True)
        allv = pd.concat([d[col], d.get(lo_c, d[col]), d.get(hi_c, d[col]), pd.Series([0.0])]).dropna()
        pad = 0.05 * (allv.max() - allv.min() or 1)
        for j, (fo, q) in enumerate(keys):
            x = d[(d.forum == fo) & (d.quarter == q)].reset_index(drop=True)
            ax = axes[0, j]
            y = np.arange(len(x))
            if lo_c in x and hi_c in x:
                ax.hlines(y, x[lo_c], x[hi_c], color="grey", lw=1.5)
            ax.scatter(x[col], y, c=[cols.get(g, "black") for g in x.group], s=45, zorder=3)
            ax.axvline(0, color="grey", lw=0.6, ls=":")
            ax.set_yticks(y, x.group if j == 0 else [""] * len(x))
            ax.set_ylim(len(x) - 0.5, -0.5)
            ax.set_xlim(min(allv.min(), 0) - pad, allv.max() + pad)
            ax.set_xlabel(lab, fontsize=9)
            ax.set_title(f"r/{fo}, {q}", fontsize=10, fontweight="bold", loc="left")
            for sp_ in ("top", "right"):
                ax.spines[sp_].set_visible(False)
        f_.suptitle(title, x=0.01, ha="left", fontweight="bold")
        f_.text(0.01, 0.005, note, fontsize=7, color="grey")
        f_.tight_layout(rect=(0, 0.04, 1, 0.93))
        f_.savefig(fig / f"{file}.png", dpi=200)
        d.to_csv(fig / f"{file}_data.csv", index=False)
        plt.close(f_)

    own = t.get("own_expression")
    dots(own, "mean_valence", "Mean valence of own comments",
         "How brokers and other key actors express themselves: valence (each user's mean, then the group's)", "E1_own_valence", "valence_lo", "valence_hi")
    # E1b: shares of clearly negative and positive comments, diverging from 0
    if own is not None and len(own):
        keys = panels_of(own)
        f_, axes = plt.subplots(1, len(keys), figsize=(max(4.3 * len(keys) + 1.2, 11), 3.8), squeeze=False, sharex=True)
        m_ = max(own.share_negative.max(), own.share_positive.max()) * 1.08
        for j, (fo, q) in enumerate(keys):
            x = own[(own.forum == fo) & (own.quarter == q)].reset_index(drop=True)
            ax = axes[0, j]
            y = np.arange(len(x))
            ax.barh(y, -x.share_negative, color="#CC3311", height=0.6, label="Negative (below -0.05)")
            ax.barh(y, x.share_positive, color="#4477AA", height=0.6, label="Positive (above 0.05)")
            ax.axvline(0, color="black", lw=0.6)
            ax.set_xlim(-m_, m_)
            ax.xaxis.set_major_formatter(plt.FuncFormatter(lambda v, _: f"{abs(v):.0%}"))
            ax.set_yticks(y, x.group if j == 0 else [""] * len(x))
            ax.set_ylim(len(x) - 0.5, -0.5)
            ax.set_xlabel("Share of their comments: negative | positive (rest neutral)", fontsize=9)
            ax.set_title(f"r/{fo}, {q}", fontsize=10, fontweight="bold", loc="left")
            for sp_ in ("top", "right"):
                ax.spines[sp_].set_visible(False)
        axes[0, -1].legend(fontsize=7, frameon=False, loc="lower right")
        f_.suptitle("How brokers and other key actors express themselves: negative and positive comments", x=0.01,
                    ha="left", fontweight="bold")
        f_.text(0.01, 0.005, note, fontsize=7, color="grey")
        f_.tight_layout(rect=(0, 0.04, 1, 0.93))
        f_.savefig(fig / "E1b_own_shares.png", dpi=200)
        plt.close(f_)
    dots(t.get("replies"), "mean_reply_valence", "Mean valence of the replies they receive",
         "How others reply to key actors: valence", "E3_replies_valence", "reply_valence_lo", "reply_valence_hi")

    # E4 / E4b: sociograms coloured by each user's own mean score
    if not socio:
        return
    import networkx as nx
    keys = list(socio)[:3]
    spr = t.get("neighbour_spread")
    for var, cmap, norm, lab, file in (
            ("valence", "RdBu", TwoSlopeNorm(vmin=-0.6, vcenter=0, vmax=0.6), "Mean valence of own comments", "E4_sociogram_valence"),
            ("intensity", "YlOrRd", Normalize(vmin=0, vmax=0.8), "Mean intensity of own comments", "E4b_sociogram_intensity")):
        f_, axes = plt.subplots(1, len(keys), figsize=(max(5.6 * len(keys), 11), 7.4), squeeze=False)
        f_.subplots_adjust(left=0.02, right=0.98, top=0.85, bottom=0.3, wspace=0.08)
        for j, (fo, q) in enumerate(keys):
            sc, ax = socio[(fo, q)], axes[0, j]
            nd, ed = sc["nodes"], sc["edges"]
            g = nx.Graph()
            g.add_nodes_from(range(len(nd)))
            g.add_weighted_edges_from(ed[["a", "b", "w"]].itertuples(index=False, name=None))
            xy = nx.spring_layout(g, weight="weight", seed=7847, k=1.5 / np.sqrt(max(len(nd), 1)))
            pts = np.array([xy[k_] for k_ in range(len(nd))])
            strong = ed[ed.w >= ed.w.quantile(0.8)]
            for a_, b_ in zip(strong.a, strong.b):
                ax.plot(*pts[[a_, b_]].T, color="grey", alpha=0.12, lw=0.4, zorder=1)
            size = 8 + 18 * np.log10(nd.comments.clip(lower=1))
            other = ~nd.group.isin(FLAGS).to_numpy()
            ax.scatter(*pts[other].T, c=nd[var][other], cmap=cmap, norm=norm, s=size[other], edgecolors="white",
                       linewidths=0.3, zorder=2)
            for g_, mk in (("Cross-community", "^"), ("Central", "s"), ("Broker", "D")):
                m_ = (nd.group == g_).to_numpy()
                if m_.any():
                    ax.scatter(*pts[m_].T, c=nd[var][m_], cmap=cmap, norm=norm, s=size[m_] * 1.6, marker=mk,
                               edgecolors="black", linewidths=0.9, zorder=3)
            ax.set_axis_off()
            r_ = next(r for r in sc["net"] if r["score"] == var)
            txt = (f"Emotional assortativity {r_['assortativity']:+.3f} "
                   f"(chance {r_['chance_lo']:+.3f} to {r_['chance_hi']:+.3f})")
            if spr is not None and len(spr):
                z = spr[(spr.forum == fo) & (spr.quarter == q) & (spr.score == var)].set_index("group")
                parts_ = [f"{g_} {z.loc[g_, 'neighbour_spread']:.3f}" for g_ in ("Broker", "Central", "Cross-community",
                                                                                "Other regulars") if g_ in z.index]
                if parts_:
                    txt += "\nNeighbour spread (SD of neighbours' scores):\n  " + "\n  ".join(
                        "; ".join(parts_[k_:k_ + 2]) for k_ in range(0, len(parts_), 2))
            ax.set_title(f"r/{fo}, {q}", fontsize=10, fontweight="bold", loc="left")
            ax.text(0, -0.02, txt, transform=ax.transAxes, fontsize=7, va="top", wrap=True)
        sm = plt.cm.ScalarMappable(norm=norm, cmap=cmap)
        cb = f_.colorbar(sm, cax=f_.add_axes((0.3, 0.135, 0.4, 0.016)), orientation="horizontal")
        cb.set_label(lab + (" (clipped at -0.6 and 0.6)" if var == "valence" else " (clipped at 0.8)"), fontsize=8)
        handles = [Line2D([], [], marker=mk, ls="", mfc="white", mec="black", ms=7, label=g_)
                   for g_, mk in (("Broker", "D"), ("Central", "s"), ("Cross-community", "^"))]
        handles.append(Line2D([], [], marker="o", ls="", mfc="grey", mec="white", ms=7, label="Everyone else"))
        f_.legend(handles=handles, loc="upper left", bbox_to_anchor=(0.005, 0.945), ncol=4, fontsize=8, frameon=False)
        f_.suptitle(f"Who shares threads with whom, coloured by each user's {var}", x=0.01, y=0.985, ha="left",
                    fontweight="bold")
        f_.text(0.01, 0.005, "Each point is one pseudonymous user (3+ comments that quarter): all key actors, the 150 with most "
                "ties and a random sample, up to 300; size = comments. Ties: 2+ shared threads (fractional weights); strongest "
                "20% drawn. Assortativity: weighted correlation of tied users' scores over the whole network; chance: the same "
                "with scores shuffled. " + note, fontsize=6.5, color="grey", wrap=True)
        f_.savefig(fig / f"{file}.png", dpi=200)
        plt.close(f_)


if __name__ == "__main__":
    main()
