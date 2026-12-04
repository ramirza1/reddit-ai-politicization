"""Stage 14: did the forums change after Reddit's For You feed (announced 28 Oct 2026)? Newcomers and network shape.

    python scripts/14_feed_change.py                                  # r/antiai, r/accelerate, r/technology
    python scripts/14_feed_change.py --forums antiai accelerate --months 2026-08 2026-09 2026-10 2026-11

Needs the forums' Parquet to run past the event (download November with reddit-data-pipeline first: see
docs/methods_networks_paper.md, section 7c). Reads each forum's posts and comments directly (id, time, author,
thread), pseudonymizes authors in memory with the same key as 02 (so users join 03 and 12's tables), and drops
bots, [deleted] authors and 01b's template texts. Nothing else in the pipeline has to be rerun, and no username
or text is written. Home communities come from 03's user_quarter tables for --home-quarter, so run 03 first.

1. Daily series, from --series-start to the last full day in the data (and the same days a year earlier, for
   seasonality): people posting or commenting, items, first-timers (first post or comment ever in the forum),
   items by first-timers, and the share of items by people who joined in the last 30 days.
2. Monthly co-participation networks for --months (default: the last four complete months). A thread belongs to
   its post's month (or first comment's), as in 03. Each user-month gets a status:
     New this month                 first post or comment in the forum that month
     Joined in the previous 3 months
     Earlier
   Network measures on the users with --active (default 3) or more items in the month, linked when they commented
   in --min-shared (default 2, as 03) or more threads together: nodes, ties, mean degree, density, share in the
   largest component, clustering (transitivity; on the --max-nodes most active when larger), concentration (Gini,
   top 1% share). Mixing by status and by home community, over all commenters (12's method: fractional weights
   from each thread's composition): assortativity, and observed / expected tie weight between statuses.
3. Sociogram samples per forum and month (pseudonymous, laptop only): the 150 active users with most ties plus a
   random sample of the rest, up to --sociogram-n (300), with status, home community and activity, for
   15_feed_figures.R.

Outputs (aggregates, no IDs; <outputs_root>/feed/): daily.csv, monthly.csv, mixing_status.csv, composition.csv
(status x home community; cells under --min-cell users blanked), run_info.json.
Pseudonymous (<work_root>/networks/feed/): <forum>_<YYYY-MM>_sample_edges.csv.gz, _sample_nodes.csv.gz.
"""
from __future__ import annotations

import argparse
import importlib
import json
import sys
from datetime import datetime, timezone

import numpy as np
import pandas as pd
import scipy.sparse as sp
from scipy.sparse.csgraph import connected_components
from tqdm import tqdm

from common import (REPO, is_bot, load_bot_ids, load_paths, load_subreddits, norm_sub, parquet_files, quarter_index,
                    read_columns, uid64, uid_str)

ua = importlib.import_module("02_user_activity")     # pseudonym key and HMAC, shared with 02
mx = importlib.import_module("12_mixing")            # home communities and mixing measures, shared with 12

FORUMS = ["antiai", "accelerate", "technology"]
EVENT = "2026-10-28"
STATUS = ["New this month", "Joined in the previous 3 months", "Earlier"]
DAY = 86_400
DELETED = {"[deleted]", "[removed]", ""}


def month_of(ts: np.ndarray) -> np.ndarray:
    """Unix seconds -> months since Jan 1970."""
    return ts.astype("datetime64[s]").astype("datetime64[M]").astype("int64").astype(np.int32)


def month_idx(label: str) -> int:
    y, m = label.split("-")
    return (int(y) - 1970) * 12 + int(m) - 1


def month_lab(i: int) -> str:
    return f"{1970 + i // 12}-{i % 12 + 1:02d}"


def month_start(i: int) -> int:
    return int(datetime(1970 + i // 12, i % 12 + 1, 1, tzinfo=timezone.utc).timestamp())


def gini(x: np.ndarray) -> float:
    x = np.sort(np.asarray(x, dtype=float))
    n = len(x)
    if n == 0 or x.sum() == 0:
        return float("nan")
    return float((2 * np.arange(1, n + 1) - n - 1).dot(x) / (n * x.sum()))


def load_forum(derived, s: str, pseud, templates: set[str], keep_from: int):
    """All of a forum's posts and comments by people. Returns first post/comment time per uid (whole history) and
    the rows from keep_from on: uid, ts, kind (0 post, 1 comment), thread."""
    first, rows = [], []
    for kind in ("submissions", "comments"):
        cols = ["id", "created_utc", "author"] + (["link_id"] if kind == "comments" else [])
        for _, f in parquet_files(derived, s, kind):
            t = read_columns(f, cols)
            a = t["author"].to_pandas()
            ok = ~a.fillna("").isin(DELETED).to_numpy() & ~is_bot(a)
            if templates:
                ok &= ~t["id"].to_pandas().isin(templates).to_numpy()
            if not ok.any():
                continue
            ts = t["created_utc"].to_numpy(zero_copy_only=False).astype("int64")[ok]
            uid = uid64(pseud.of(a.to_numpy()[ok]))
            first.append(pd.DataFrame({"uid": uid, "ts": ts}).groupby("uid").ts.min())
            late = ts >= keep_from
            if late.any():
                thr = (t["id"].to_pandas() if kind == "submissions"
                       else t["link_id"].to_pandas().str.removeprefix("t3_")).to_numpy()[ok][late]
                rows.append(pd.DataFrame({"uid": uid[late], "ts": ts[late], "kind": np.int8(kind == "comments"),
                                          "thread": thr}))
    if not first:
        return pd.Series(dtype="int64"), pd.DataFrame(columns=["uid", "ts", "kind", "thread"])
    fs = pd.concat(first).groupby(level=0).min()
    d = pd.concat(rows, ignore_index=True) if rows else pd.DataFrame(columns=["uid", "ts", "kind", "thread"])
    return fs, d


def daily(d: pd.DataFrame, first_ts: pd.Series, lo: int, hi: int, offset_days: int) -> pd.DataFrame:
    x = d[(d.ts >= lo) & (d.ts < hi)].copy()
    if not len(x):
        return pd.DataFrame()
    x["day"] = x.ts // DAY
    f = first_ts.reindex(x.uid.to_numpy()).to_numpy()
    x["new"] = (f // DAY) == x.day.to_numpy()
    x["recent30"] = f > (x.ts.to_numpy() - 30 * DAY)
    g = x.groupby("day")
    out = pd.DataFrame({
        "users": g.uid.nunique(), "items": g.size(), "posts": g.kind.apply(lambda k: int((k == 0).sum())),
        "comments": g.kind.sum(), "new_users": x[x.new].groupby("day").uid.nunique(),
        "items_by_new": x[x.new].groupby("day").size(), "items_by_joined_30d": x[x.recent30].groupby("day").size(),
    }).fillna(0).astype(int).reset_index()
    out["share_items_joined_30d"] = (out.items_by_joined_30d / out["items"]).round(4)
    out["date"] = pd.to_datetime((out.day + offset_days) * DAY, unit="s").dt.date.astype(str)   # aligned to this year
    out["actual_date"] = pd.to_datetime(out.day * DAY, unit="s").dt.date.astype(str)
    out["series"] = "this year" if offset_days == 0 else "a year earlier"
    return out.drop(columns="day")


def network(t: pd.DataFrame, items: pd.Series, active: int, min_shared: int, max_nodes: int):
    """t: comment rows (uid, thread) for one month's threads. Returns stats, and the shared / fractional matrices
    over the active users (index = their uids)."""
    n_all = t.groupby("thread").uid.nunique()
    act = items[items >= active].index
    ta = t[t.uid.isin(act)].drop_duplicates(["uid", "thread"])
    u_ix = pd.Index(np.unique(ta.uid.to_numpy()))
    tc, tu = pd.factorize(ta.thread)
    w = (1.0 / np.maximum(n_all.reindex(tu).to_numpy() - 1, 1)) * (n_all.reindex(tu).to_numpy() > 1)
    b = sp.csr_matrix((np.ones(len(ta)), (u_ix.get_indexer(ta.uid), tc)), shape=(len(u_ix), len(tu)))
    shared = sp.triu(b @ b.T, k=1).tocsr(); shared.sort_indices()
    frac = sp.triu(b @ sp.diags(w) @ b.T, k=1).tocsr(); frac.sort_indices()
    adj = (shared >= min_shared).astype(np.int8)
    adj = (adj + adj.T).tocsr()
    n = adj.shape[0]
    deg = np.asarray(adj.sum(axis=1)).ravel()
    st = {"active_users": n, "ties": int(adj.nnz // 2), "mean_degree": round(float(deg.mean()), 3) if n else None,
          "density": round(float(adj.nnz / (n * (n - 1))), 6) if n > 1 else None,
          "isolates_share": round(float((deg == 0).mean()), 4) if n else None}
    if n:
        _, lab = connected_components(adj, directed=False)
        st["largest_component_share"] = round(float(np.bincount(lab).max() / n), 4)
        core = np.argsort(-items.reindex(u_ix).to_numpy())[:max_nodes]
        a = adj[core][:, core].astype(np.float64)
        dd = np.asarray(a.sum(axis=1)).ravel()
        triples = float((dd * (dd - 1)).sum())
        st["transitivity"] = round(float((a @ a).multiply(a).sum() / triples), 4) if triples > 0 else None
        st["transitivity_core_only"] = n > max_nodes
    return st, u_ix, shared, frac, deg


def main() -> None:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--forums", nargs="+", default=FORUMS)
    ap.add_argument("--event", default=EVENT, help="date of the change (default: For You feed, 2026-10-28)")
    ap.add_argument("--series-start", default="2026-08-01")
    ap.add_argument("--no-last-year", action="store_true", help="skip the same days a year earlier")
    ap.add_argument("--months", nargs="+", help="YYYY-MM; default: the last four complete months in the data")
    ap.add_argument("--home-quarter", default="2026Q3", help="quarter whose activity defines home communities")
    ap.add_argument("--active", type=int, default=3, help="items in the month to count in the network measures")
    ap.add_argument("--min-shared", type=int, default=2)
    ap.add_argument("--max-nodes", type=int, default=3000)
    ap.add_argument("--sociogram-n", type=int, default=300)
    ap.add_argument("--min-cell", type=int, default=10)
    ap.add_argument("--seed", type=int, default=7847)
    ap.add_argument("--config")
    args = ap.parse_args()

    paths = load_paths(args.config)
    derived, work = paths["derived_root"], paths["work_root"]
    net = work / "networks"
    feed_dir = net / "feed"
    out = paths.get("outputs_root", REPO / "outputs") / "feed"
    for d_ in (feed_dir, out):
        d_.mkdir(parents=True, exist_ok=True)
    rows = load_subreddits()
    cat = {norm_sub(r["subreddit"]): mx.home_type(r.get("category", "")) for r in rows}
    name = {norm_sub(r["subreddit"]): r["subreddit"] for r in rows}
    forums = [norm_sub(f) for f in args.forums]
    pseud = ua.Pseudonyms(ua.load_key(paths.get("private_root"), create=False))
    templates = load_bot_ids(work)
    rng = np.random.default_rng(args.seed)
    hq = quarter_index(args.home_quarter)
    not_in = f"Not active in the sample in {args.home_quarter}"
    started = datetime.now()

    series_lo = int(datetime.fromisoformat(args.series_start).replace(tzinfo=timezone.utc).timestamp())
    want_months = [month_idx(m) for m in args.months] if args.months else None
    keep_from = series_lo - 366 * DAY
    if want_months:
        keep_from = min(keep_from, month_start(min(want_months)))
    event_month = args.event[:7]

    day_rows, mon_rows, mix_rows, comp_rows, info_forums = [], [], [], [], {}
    # A. read each forum; find its complete months
    data = {}
    for s in forums:
        tqdm.write(f"r/{s}: reading")
        first_ts, d = load_forum(derived, s, pseud, templates, keep_from)
        if not len(d):
            tqdm.write(f"  r/{s}: no data from {month_lab(month_of(np.array([keep_from]))[0])}; skipped")
            continue
        hi = int(d.ts.max() // DAY) * DAY                  # the last day is usually partial: stop before it
        last_full = int(month_of(np.array([hi], dtype="int64"))[0]) - 1     # month containing hi is not complete...
        if month_of(np.array([hi], dtype="int64"))[0] != month_of(np.array([hi + DAY - 1], dtype="int64"))[0]:
            last_full += 1                                                     # ...unless hi is its last day
        months = ([m for m in want_months if m <= last_full] if want_months
                  else list(range(last_full - 3, last_full + 1)))
        skipped = [month_lab(m) for m in (want_months or []) if m > last_full]
        end_txt = str(datetime.fromtimestamp(hi - 1, timezone.utc).date())
        if skipped:
            tqdm.write(f"  r/{s}: data end {end_txt}; months not complete in the data, skipped: {', '.join(skipped)}")
        d["month"] = month_of(d.ts.to_numpy())
        data[s] = (first_ts, d, hi, months)
        info_forums[s] = {"data_end": end_txt, "months": [month_lab(m) for m in months], "skipped": skipped}

    # B. home communities (03's user_quarter tables, --home-quarter), once for every user in the months analysed
    users = pd.Index(np.unique(np.concatenate([d.loc[d.month.isin(m_), "uid"].unique() for _, d, _, m_ in data.values()]
                                              or [np.array([], dtype=np.uint64)])))
    parts, in_forum = [], {}
    for r in tqdm(rows, desc="Home communities", unit="sub", dynamic_ncols=True):
        o = norm_sub(r["subreddit"])
        p = net / "user_quarter" / f"{o}.parquet"
        if not p.exists():
            continue
        q = pd.read_parquet(p, columns=["uid", "quarter", "items", "tier"])
        q = q[(q.quarter == hq) & q.uid.isin(users)]
        if o in data:
            in_forum[o] = set(q.uid)
        if len(q):
            parts.append(pd.DataFrame({"uid": q.uid.to_numpy(), "quarter": q.quarter.to_numpy(np.int32), "sub": o,
                                       "home": cat[o], "items": q["items"].to_numpy(np.int32),
                                       "regular": (q.tier == "regular").to_numpy()}))
    other_all = pd.concat(parts, ignore_index=True) if parts else pd.DataFrame(
        columns=["uid", "quarter", "sub", "home", "items", "regular"])
    if not parts:
        tqdm.write(f"  No 03 tables for {args.home_quarter}: every home is '{not_in}' (run 03 first)")
    homes = mx.HOMES + [not_in]

    # C. each forum
    for s, (first_ts, d, hi, months) in data.items():
        F = name.get(s, s)
        # 1. daily series
        dd = daily(d, first_ts, series_lo, hi, 0)
        if not args.no_last_year:
            dd = pd.concat([dd, daily(d, first_ts, series_lo - 364 * DAY, hi - 364 * DAY, 364)], ignore_index=True)
        if len(dd):
            dd.insert(0, "forum", F)
            day_rows.append(dd)
        if not months:
            continue
        # home community outside this forum
        fu = pd.Index(d.loc[d.month.isin(months), "uid"].unique())
        o_ = other_all[(other_all["sub"] != s) & other_all.uid.isin(fu)]
        h = mx.assign_homes(o_, mx.HOMES).set_index("uid") if len(o_) else pd.DataFrame(columns=["home", "ai_sub"])
        home = h.home.reindex(fu)
        home = home.where(home.notna(), pd.Series(np.where(fu.isin(list(in_forum.get(s, set()))), mx.ONLY, not_in),
                                                  index=fu))
        ai_sub = h.ai_sub.reindex(fu).map(lambda x: name.get(x, x) if isinstance(x, str) else "")
        # thread month: the post's month, else the first comment's
        tm = d[d.kind == 1].groupby("thread").month.min()
        tm.update(d[d.kind == 0].drop_duplicates("thread").set_index("thread").month)
        first_m = pd.Series(month_of(first_ts.to_numpy()), index=first_ts.index)

        def status_of(uids, m):
            fm = first_m.reindex(uids).to_numpy()
            return np.where(fm == m, STATUS[0], np.where(fm >= m - 3, STATUS[1], STATUS[2]))

        for m in tqdm(months, desc=f"r/{s}", unit="month", dynamic_ncols=True, leave=False):
            ml = month_lab(m)
            items = d[d.month == m].groupby("uid").size()
            status = pd.Series(status_of(items.index, m), index=items.index)
            top_n = max(1, len(items) // 100)
            row = {"forum": F, "month": ml,
                   "period": "before" if ml < event_month else ("launch month" if ml == event_month else "after"),
                   "users": len(items), "items": int(items.sum()),
                   "new_users_share": round(float((status == STATUS[0]).mean()), 4),
                   "items_by_new_share": round(float(items[status == STATUS[0]].sum() / items.sum()), 4),
                   "joined_3m_users_share": round(float((status == STATUS[1]).mean()), 4),
                   "gini_items": round(gini(items.to_numpy()), 4),
                   "top1pct_items_share": round(float(np.sort(items.to_numpy())[::-1][:top_n].sum() / items.sum()), 4)}
            # this month's threads (with their comments up to the data end)
            th = tm[tm == m].index
            t = d[(d.kind == 1) & d.thread.isin(th)][["uid", "thread"]]
            st, u_ix, shared, frac, deg = network(t, items, args.active, args.min_shared, args.max_nodes)
            row.update(st)
            # mixing by status and by home community, over everyone commenting in these threads
            tt = t.drop_duplicates(["uid", "thread"]).copy()
            tt["n_all"] = tt.thread.map(tt.groupby("thread").size())
            groups = {"status": (status_of(tt.uid.to_numpy(), m), STATUS),
                      "home": (home.reindex(tt.uid.to_numpy()).fillna(not_in).to_numpy(), homes)}
            for var, (lab, cats) in groups.items():
                if tt.uid.nunique() < 2:
                    continue
                mm, _ = mx.mixing_from_threads(tt.assign(home=lab)[["uid", "thread", "home", "n_all"]], cats)
                r_, e, a = mx.assortativity(mm)
                row[f"assortativity_{var}"] = round(r_, 4) if r_ == r_ else None
                if var != "status":
                    continue
                for i, gi in enumerate(cats):
                    for j, gj in enumerate(cats):
                        if j < i or a[i] == 0 or a[j] == 0:
                            continue
                        obs = e[i, j] if i == j else 2 * e[i, j]
                        exp = a[i] * a[j] if i == j else 2 * a[i] * a[j]
                        mix_rows.append({"forum": F, "month": ml, "status_a": gi, "status_b": gj,
                                         "tie_share": round(float(obs), 5), "expected_share": round(float(exp), 5),
                                         "ratio": round(float(obs / exp), 3)})
            mon_rows.append(row)
            # composition: status x home community
            c = pd.DataFrame({"status": status, "home": home.reindex(items.index).fillna(not_in), "items": items})
            c = c.groupby(["status", "home"]).agg(users=("items", "size"), items=("items", "sum")).reset_index()
            c["share_of_users"] = (c.users / c.users.sum()).round(4)
            c.insert(0, "month", ml)
            c.insert(0, "forum", F)
            comp_rows.append(c)
            # sociogram sample: the 150 active users with most ties, then a random sample of the rest
            if len(u_ix) > 1:
                order = np.argsort(-deg, kind="stable")
                top = order[:min(150, len(order))]
                rest = np.setdiff1d(np.arange(len(u_ix)), top)
                extra = rng.choice(rest, size=min(len(rest), max(0, args.sociogram_n - len(top))), replace=False)
                keep = np.sort(np.concatenate([top, extra]))
                sh = shared[keep][:, keep].tocsr(); sh.sort_indices()
                fr = frac[keep][:, keep].tocsr(); fr.sort_indices()
                co = sh.tocoo()
                ids = u_ix.to_numpy()[keep]
                pd.DataFrame({"user_a": uid_str(ids[co.row]), "user_b": uid_str(ids[co.col]),
                              "shared_threads": co.data.astype(int), "weight_frac": fr.data.round(6)}
                             ).to_csv(feed_dir / f"{s}_{ml}_sample_edges.csv.gz", index=False)
                pd.DataFrame({"user": uid_str(ids), "items": items.reindex(ids).to_numpy(),
                              "status": status.reindex(ids).to_numpy(),
                              "home": home.reindex(ids).fillna(not_in).to_numpy(),
                              "ai_sub": ai_sub.reindex(ids).fillna("").to_numpy(), "degree": deg[keep].astype(int),
                              "first_month": [month_lab(int(v)) for v in first_m.reindex(ids).to_numpy()]}
                             ).to_csv(feed_dir / f"{s}_{ml}_sample_nodes.csv.gz", index=False)
        tqdm.write(f"  r/{s}: data to {info_forums[s]['data_end']}; months {', '.join(month_lab(m) for m in months)}")

    if day_rows:
        pd.concat(day_rows, ignore_index=True).to_csv(out / "daily.csv", index=False)
    pd.DataFrame(mon_rows).to_csv(out / "monthly.csv", index=False)
    pd.DataFrame(mix_rows).to_csv(out / "mixing_status.csv", index=False)
    if comp_rows:
        c = pd.concat(comp_rows, ignore_index=True)
        c["users"] = c.users.astype(float).where(c.users >= args.min_cell)
        c["items"] = c["items"].astype(float).where(c.users.notna())
        c.to_csv(out / "composition.csv", index=False)
    info = {"started": started.isoformat(timespec="seconds"), "finished": datetime.now().isoformat(timespec="seconds"),
            "command": sys.argv, "event": args.event, "series_start": args.series_start,
            "home_quarter": args.home_quarter, "active": args.active, "min_shared": args.min_shared,
            "forums": info_forums, "seed": args.seed}
    (out / "run_info.json").write_text(json.dumps(info, indent=2))
    print(f"Done: {out}")


if __name__ == "__main__":
    main()
