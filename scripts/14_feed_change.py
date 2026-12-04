"""Stage 14: the forums around Reddit's For You feed, and 2026 against the same months of 2025. Tentative.

    python scripts/14_feed_change.py                                  # r/antiai, r/accelerate, r/technology
    python scripts/14_feed_change.py --forums antiai accelerate --months 2026-07 2026-08 2026-09 2026-10
    python scripts/14_feed_change.py --from-month 2025-06 --quarter-forums antiai accelerate     # the defaults

Reddit announced the For You and Following feeds on 28 Oct 2026, rolled out over the following weeks; users reported
the tabs from 6 Sep 2026, so September and October may overlap with a test. This is an incidental, descriptive look,
and the main contrast is year on year: July-October 2026 against July-October 2025 (has the forum consolidated, and
do people now arrive from elsewhere?). Runs on the data as it is (to October 2026); add months to the forums'
Parquet and it uses them too.

Reads each forum's posts and comments directly (id, time, author, thread), pseudonymizes authors in memory with
02's key, and drops bots, [deleted] authors and 01b's template texts. No username or text is written. Home
communities come from 02's user_month tables over the three months up to each month (the same rule in both years).

1. Daily series from --series-start to the last full day (and the same days a year earlier, shifted 364 days so
   weekdays match): people posting or commenting, first-timers (first post or comment ever in the forum), items
   by first-timers, and the share of items by people who joined in the last 30 days. Both dates in --events marked.
2. Monthly measures for every complete month from --from-month (default 2025-06), or for --months. The same months
   of both years are compared in the figures. A month counts as complete when the data reaches its last day and that
   day has at least --last-day-share (0.8) of the median items of the 14 days before it (archives end on a month's
   last day, so a full last day is the norm; a cut-off day is not). A thread belongs to its post's month (or first
   comment's), as in 03. Each user-month is
     New this month / Joined in the previous 3 months / Earlier
   - who: users, share new, share of activity by new users, concentration (Gini, top 1% share);
   - consolidation: share of users for whom the forum is over half (mainly here) or all (only here) of their posts
     and comments in the sample over the three months, and the home-community composition;
   - network (users with --active, default 3, items in the month; ties = --min-shared, default 2, shared threads, as
     03): mean degree, density, largest component share, clustering (on the --max-nodes most active if larger);
   - mixing over all commenters (12's method): assortativity by status and by home, and observed / expected ties
     between statuses.
3. Sociogram samples per forum and month: the 150 active users with most ties plus a random sample, up to
   --sociogram-n (300), for 15_feed_figures.R.
4. For --quarter-forums (default r/antiai and r/accelerate): the same measures and samples for each complete quarter
   from --from-month's quarter on (New this quarter / Joined in the previous 3 months / Earlier; homes over the
   quarter), written to quarterly.csv and <forum>_<YYYYQn>_sample_*.csv.gz.

Outputs (aggregates, no IDs; <outputs_root>/feed/): daily.csv, monthly.csv, quarterly.csv, mixing_status.csv, composition.csv
(status x home community; counts under --min-cell users blanked), run_info.json.
Pseudonymous (<work_root>/networks/feed/): <forum>_<YYYY-MM or YYYYQn>_sample_edges.csv.gz, _sample_nodes.csv.gz.
"""
from __future__ import annotations

import argparse
import importlib
import json
import sys
from datetime import datetime, timezone

import numpy as np
import pandas as pd
import pyarrow as pa
import pyarrow.compute as pc
import pyarrow.parquet as pq
import scipy.sparse as sp
from scipy.sparse.csgraph import connected_components
from tqdm import tqdm

from common import (REPO, is_bot, load_bot_ids, load_paths, load_subreddits, month_int, norm_sub, parquet_files,
                    read_columns, uid64, uid_str)

ua = importlib.import_module("02_user_activity")     # pseudonym key and HMAC, shared with 02
mx = importlib.import_module("12_mixing")            # home communities and mixing measures, shared with 12

FORUMS = ["antiai", "accelerate", "technology"]
EVENTS = ["2026-09-06:First reports of For You tabs", "2026-10-28:For You announced"]
STATUS = ["New this month", "Joined in the previous 3 months", "Earlier"]
STATUS_Q = ["New this quarter", "Joined in the previous 3 months", "Earlier"]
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


def q_label(i: int) -> str:
    return f"{1970 + i // 12}Q{i % 12 // 3 + 1}"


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


def read_window(path, months: set[str], uids: np.ndarray) -> pd.DataFrame:
    """One of 02's user_month tables, only the given months and users, batch by batch."""
    f = pq.ParquetFile(path)
    mset = pa.array(sorted(months))
    out = []
    for b in f.iter_batches(batch_size=2_000_000, columns=["user", "month", "posts", "comments"]):
        b = b.filter(pc.is_in(b.column("month"), value_set=mset))
        if not b.num_rows:
            continue
        uid = uid64(b.column("user").to_numpy(zero_copy_only=False))
        keep = np.isin(uid, uids)
        if keep.any():
            out.append(pd.DataFrame({"uid": uid[keep],
                                     "month": month_int(pd.Series(b.column("month").to_numpy(zero_copy_only=False)[keep])),
                                     "items": (b.column("posts").to_numpy() + b.column("comments").to_numpy())[keep]}))
    return pd.concat(out, ignore_index=True) if out else pd.DataFrame(columns=["uid", "month", "items"])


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
    ap.add_argument("--events", nargs="+", default=EVENTS, help="DATE:label, marked on the figures")
    ap.add_argument("--series-start", default="2026-07-01")
    ap.add_argument("--no-last-year", action="store_true", help="skip the same days a year earlier")
    ap.add_argument("--from-month", default="2025-06", help="first month analysed (default 2025-06)")
    ap.add_argument("--months", nargs="+", help="YYYY-MM: only these months (default: every complete month from --from-month)")
    ap.add_argument("--quarter-forums", nargs="*", default=["antiai", "accelerate"],
                    help="forums also analysed by quarter, for the full-year sociograms (none: skip)")
    ap.add_argument("--last-day-share", type=float, default=0.8,
                    help="the data's last day counts as complete with at least this share of the median day before it")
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
    no_tables = "Unknown (02's user tables end earlier)"
    events = sorted((e.split(":", 1)[0], e.split(":", 1)[1] if ":" in e else e) for e in args.events)
    started = datetime.now()

    series_lo = int(datetime.fromisoformat(args.series_start).replace(tzinfo=timezone.utc).timestamp())
    want_months = [month_idx(m) for m in args.months] if args.months else None
    from_m = month_idx(args.from_month)
    keep_from = series_lo - 366 * DAY - 120 * DAY             # the year-earlier days, and the 3 months before each period
    keep_from = min(keep_from, month_start(min(want_months or [from_m]) - 3), month_start(from_m - from_m % 3 - 3))
    q_forums = {norm_sub(f) for f in (args.quarter_forums or [])}

    day_rows, mon_rows, q_rows, mix_rows, comp_rows, info_forums = [], [], [], [], [], {}
    # A. read each forum; find its complete months
    data = {}
    for s in forums:
        tqdm.write(f"r/{s}: reading")
        first_ts, d = load_forum(derived, s, pseud, templates, keep_from)
        if not len(d):
            tqdm.write(f"  r/{s}: no data from {month_lab(month_of(np.array([keep_from]))[0])}; skipped")
            continue
        last_day = int(d.ts.max() // DAY) * DAY
        per_day = d.ts // DAY
        prev = per_day[(per_day >= last_day // DAY - 14) & (per_day < last_day // DAY)].value_counts()
        last_n = int((per_day == last_day // DAY).sum())
        last_complete = len(prev) > 0 and last_n >= args.last_day_share * float(prev.median())
        hi = last_day + DAY if last_complete else last_day      # a cut-off last day is left out
        last_full = int(month_of(np.array([hi - 1], dtype="int64"))[0])
        if month_of(np.array([hi], dtype="int64"))[0] == last_full:
            last_full -= 1                                       # the data stops inside its last month
        months = ([m for m in want_months if m <= last_full] if want_months
                  else list(range(from_m, last_full + 1)))
        skipped = [month_lab(m) for m in (want_months or []) if m > last_full]
        end_txt = str(datetime.fromtimestamp(hi - 1, timezone.utc).date())
        if skipped:
            tqdm.write(f"  r/{s}: data end {end_txt}; months not complete in the data, skipped: {', '.join(skipped)}")
        quarters = []
        if s in q_forums:
            q0 = from_m - from_m % 3
            quarters = [(q, q + 2) for q in range(q0, last_full - 1, 3) if q + 2 <= last_full]
        d["month"] = month_of(d.ts.to_numpy())
        data[s] = (first_ts, d, hi, months, quarters)
        info_forums[s] = {"data_end": end_txt, "last_day_items": last_n, "last_day_counted": bool(last_complete),
                          "months": [month_lab(m) for m in months], "skipped": skipped,
                          "quarters": [q_label(a) for a, _ in quarters]}

    # B. activity in the sample over the 3 months up to each month analysed (02's user_month tables)
    win = sorted({w for *_, ms, _ in data.values() for m in ms for w in range(m - 2, m + 1)})
    uids = np.unique(np.concatenate([d.loc[d.month.isin(ms), "uid"].unique() for _, d, _, ms, _ in data.values()]
                                    or [np.array([], dtype=np.uint64)]))
    um_dir = work / "users" / "user_month"
    parts = []
    for r in tqdm(rows, desc="Activity elsewhere", unit="sub", dynamic_ncols=True):
        o = norm_sub(r["subreddit"])
        p = um_dir / f"{o}.parquet"
        if p.exists() and len(uids) and win:
            u = read_window(p, {month_lab(w) for w in win}, uids)
            if len(u):
                parts.append(u.assign(sub=o))
    um_all = pd.concat(parts, ignore_index=True) if parts else pd.DataFrame(columns=["uid", "month", "items", "sub"])
    last_02 = int(um_all.month.max()) if len(um_all) else -1
    if not parts:
        tqdm.write(f"  No 02 user_month tables in {um_dir}: every home is '{no_tables}' (run 02 first)")
    homes = mx.HOMES + [no_tables]

    # C. each forum
    for s, (first_ts, d, hi, months, quarters) in data.items():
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
        um_other = um_all[um_all["sub"] != s]
        f_months = d.groupby(["uid", "month"]).size().rename("n").reset_index()

        def homes_for(m, uids_m):
            """Home community and forum share over months m-2..m, for these users."""
            o = um_other[um_other.month.between(m - 2, m) & um_other.uid.isin(uids_m)]
            g = o.groupby(["uid", "sub"]).agg(items=("items", "sum"), months=("month", "nunique")).reset_index()
            g = g.assign(quarter=np.int32(m), home=g["sub"].map(cat).fillna("Other"),
                         regular=(g["items"] >= 5) & (g.months >= 2))
            h = (mx.assign_homes(g[["uid", "quarter", "sub", "home", "items", "regular"]], mx.HOMES).set_index("uid")
                 if len(g) else pd.DataFrame(columns=["home", "ai_sub", "items_elsewhere"]))
            idx = pd.Index(uids_m)
            hm = h.home.reindex(idx)
            hm = hm.fillna(mx.ONLY if m <= last_02 else no_tables)
            fi = f_months[f_months.month.between(m - 2, m) & f_months.uid.isin(uids_m)].groupby("uid").n.sum().reindex(idx)
            el = h.items_elsewhere.reindex(idx).fillna(0).astype(float)
            share = fi / (fi + el) if m <= last_02 else pd.Series(np.nan, index=idx)
            ai = h.ai_sub.reindex(idx).map(lambda x: name.get(x, x) if isinstance(x, str) else "")
            return hm, share, ai

        # thread month: the post's month, else the first comment's
        tm = d[d.kind == 1].groupby("thread").month.min()
        tm.update(d[d.kind == 0].drop_duplicates("thread").set_index("thread").month)
        first_m = pd.Series(month_of(first_ts.to_numpy()), index=first_ts.index)

        def status_of(uids, m0, m1):
            fm = first_m.reindex(uids).to_numpy()
            new = (fm >= m0) & (fm <= m1)
            return np.where(new, 0, np.where((fm >= m0 - 3) & (fm < m0), 1, 2))

        def analyse(m0: int, m1: int, label: str, sts: list[str]):
            """One period (a month, m0 == m1, or a quarter): measures, mixing, composition, sociogram sample."""
            items = d[d.month.between(m0, m1)].groupby("uid").size()
            if not len(items):
                return
            status =pd.Series(np.array(sts, dtype=object)[status_of(items.index, m0, m1)], index=items.index)
            top_n = max(1, len(items) // 100)
            month_end = str(datetime.fromtimestamp(month_start(m1 + 1) - 1, timezone.utc).date())
            yr = 1970 + m1 // 12
            period = "before"
            for e_date, e_lab in events:
                if e_date <= month_end:
                    period = e_lab
            if yr < int(events[-1][0][:4]):
                period = "a year earlier" if month_end < events[0][0] else period
            th = tm[tm.between(m0, m1)].index
            thr_users = d.loc[(d.kind == 1) & d.thread.isin(th), "uid"].unique()
            home, fshare, ai_sub = homes_for(m1, np.union1d(items.index.to_numpy(), thr_users))
            fs_ = fshare.reindex(items.index)
            row = {"forum": F, ("month" if m0 == m1 else "quarter"): label, "year": yr, "month_of_year": m1 % 12 + 1,
                   "period": period, "users": len(items), "items": int(items.sum()),
                   "mainly_here_share": round(float((fs_ > 0.5).mean()), 4) if fs_.notna().any() else None,
                   "only_here_share": round(float((fs_ >= 1).mean()), 4) if fs_.notna().any() else None,
                   "median_forum_share": round(float(fs_.median()), 4) if fs_.notna().any() else None,
                   "new_users_share": round(float((status == sts[0]).mean()), 4),
                   "items_by_new_share": round(float(items[status == sts[0]].sum() / items.sum()), 4),
                   "joined_3m_users_share": round(float((status == sts[1]).mean()), 4),
                   "gini_items": round(gini(items.to_numpy()), 4),
                   "top1pct_items_share": round(float(np.sort(items.to_numpy())[::-1][:top_n].sum() / items.sum()), 4)}
            # this period's threads (with their comments up to the data end)
            t = d[(d.kind == 1) & d.thread.isin(th)][["uid", "thread"]]
            st, u_ix, shared, frac, deg = network(t, items, args.active, args.min_shared, args.max_nodes)
            row.update(st)
            # mixing by status and by home community, over everyone commenting in these threads
            tt = t.drop_duplicates(["uid", "thread"]).copy()
            tt["n_all"] = tt.thread.map(tt.groupby("thread").size())
            groups = {"status": (np.array(sts, dtype=object)[status_of(tt.uid.to_numpy(), m0, m1)], sts),
                      "home": (home.reindex(tt.uid.to_numpy()).fillna(no_tables).to_numpy(), homes)}
            for var, (lab, cats) in groups.items():
                if tt.uid.nunique() < 2:
                    continue
                mm, _ = mx.mixing_from_threads(tt.assign(home=lab)[["uid", "thread", "home", "n_all"]], cats)
                r_, e, a = mx.assortativity(mm)
                row[f"assortativity_{var}"] = round(r_, 4) if r_ == r_ else None
                if var != "status" or m0 != m1:
                    continue
                for i, gi in enumerate(cats):
                    for j, gj in enumerate(cats):
                        if j < i or a[i] == 0 or a[j] == 0:
                            continue
                        obs = e[i, j] if i == j else 2 * e[i, j]
                        exp = a[i] * a[j] if i == j else 2 * a[i] * a[j]
                        mix_rows.append({"forum": F, "month": label, "status_a": gi, "status_b": gj,
                                         "tie_share": round(float(obs), 5), "expected_share": round(float(exp), 5),
                                         "ratio": round(float(obs / exp), 3)})
            (mon_rows if m0 == m1 else q_rows).append(row)
            if m0 == m1:                                    # composition: status x home community, by month
                c = pd.DataFrame({"status": status, "home": home.reindex(items.index).fillna(no_tables), "items": items})
                c = c.groupby(["status", "home"]).agg(users=("items", "size"), items=("items", "sum")).reset_index()
                c["share_of_users"] = (c.users / c.users.sum()).round(4)
                c.insert(0, "month", label)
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
                             ).to_csv(feed_dir / f"{s}_{label}_sample_edges.csv.gz", index=False)
                pd.DataFrame({"user": uid_str(ids), "items": items.reindex(ids).to_numpy(),
                              "status": status.reindex(ids).to_numpy(),
                              "home": home.reindex(ids).fillna(no_tables).to_numpy(),
                              "forum_share": fshare.reindex(ids).round(3).to_numpy(),
                              "ai_sub": ai_sub.reindex(ids).fillna("").to_numpy(), "degree": deg[keep].astype(int),
                              "first_month": [month_lab(int(v)) for v in first_m.reindex(ids).to_numpy()]}
                             ).to_csv(feed_dir / f"{s}_{label}_sample_nodes.csv.gz", index=False)

        for old in feed_dir.glob(f"{s}_*_sample_*.csv.gz"):
            old.unlink()                                    # samples from an earlier run
        for m in tqdm(months, desc=f"r/{s} months", unit="month", dynamic_ncols=True, leave=False):
            analyse(m, m, month_lab(m), STATUS)
        for q0, q1 in tqdm(quarters, desc=f"r/{s} quarters", unit="quarter", dynamic_ncols=True, leave=False):
            analyse(q0, q1, q_label(q0), STATUS_Q)
        tqdm.write(f"  r/{s}: data to {info_forums[s]['data_end']}; months {', '.join(month_lab(m) for m in months)}")

    if day_rows:
        pd.concat(day_rows, ignore_index=True).to_csv(out / "daily.csv", index=False)
    pd.DataFrame(mon_rows).to_csv(out / "monthly.csv", index=False)
    pd.DataFrame(q_rows).to_csv(out / "quarterly.csv", index=False)
    pd.DataFrame(mix_rows).to_csv(out / "mixing_status.csv", index=False)
    if comp_rows:
        c = pd.concat(comp_rows, ignore_index=True)
        c["users"] = c.users.astype(float).where(c.users >= args.min_cell)
        c["items"] = c["items"].astype(float).where(c.users.notna())
        c.to_csv(out / "composition.csv", index=False)
    info = {"started": started.isoformat(timespec="seconds"), "finished": datetime.now().isoformat(timespec="seconds"),
            "command": sys.argv, "events": dict(events), "series_start": args.series_start, "from_month": args.from_month,
            "homes": "02 user_month, the 3 months up to each month", "active": args.active,
            "min_shared": args.min_shared,
            "forums": info_forums, "seed": args.seed}
    (out / "run_info.json").write_text(json.dumps(info, indent=2))
    print(f"Done: {out}")


if __name__ == "__main__":
    main()
