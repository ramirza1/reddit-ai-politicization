"""Stage 18: is a forum's falling political involvement the same people changing, or different people arriving?

    python scripts/18_political_drift.py                         # r/technology (the default)
    python scripts/18_political_drift.py --from 2022Q1 --to 2026Q3

Run 03_networks.py first (on every subreddit: political activity comes from the political subreddits' user_quarter
tables), and 12_mixing.py for the home-community measure (optional). Reads only those pseudonymous tables on the
laptop; writes aggregates only (no IDs) to <outputs_root>/political_drift/<forum>/.

Why: r/technology's political overlap fell over the period (12: the share of its users whose home community is
political, or who post in political subreddits). That can happen in two ways with different meanings:
  within-user   the same people post less in political subreddits (drift away from politics)
  composition   political users leave, or newcomers who were never political arrive (the audience changes)

Measures, for each user and quarter (people who posted or commented in the forum that quarter):
  any_political   posted or commented in any political subreddit that quarter (general, partisan, ideological,
                  cross-partisan Q&A)
  partisan        ... in a partisan subreddit (r/democrats, r/Liberal, r/progressive, r/Conservative, r/Republican)
  home_political  12's home community is political (where the user posted most outside the forum). A user's home
                  can switch away from politics because other activity grew, with political posting unchanged:
                  compare with any_political. Only when 12's <forum>_users.parquet exists.
Populations: all participants, and regulars (03's tier).

Outputs:
  shares.csv          measure, population, quarter: users, share
  decomposition.csv   for each pair of consecutive quarters, the change in the share split exactly into
                      within    stayers' (users active in both quarters) change, weighted by... (see below)
                      entry     joiners differing from stayers
                      exit      leavers having differed from stayers (a minus sign: losing political leavers lowers it)
                      and the cumulative sums from the first quarter (cum_total = share - first share)
  endpoints.csv       the same split between --from and --to directly, with the stayers, leavers and joiners
                      and their shares
  cohorts.csv         share by entry cohort (the year a user is first seen in the forum) and quarter; the first
                      cohort (first seen in the first quarter of the data) holds everyone already active then
  figure_<measure>.png  left: cumulative change and its within / entry / exit parts; right: the cohorts' shares
  run_info.json
Cells with fewer than --min-cell users are blanked.

The split (exact): with p = share political, w = a group's share of its quarter's users,
  share_A = p_stay,A + w_leave,A (p_leave - p_stay,A)        share_B = p_stay,B + w_join,B (p_join - p_stay,B)
  share_B - share_A = (p_stay,B - p_stay,A)                     within
                    + w_join,B (p_join - p_stay,B)              entry
                    - w_leave,A (p_leave - p_stay,A)            exit
"""
from __future__ import annotations

import argparse
import json
import sys
from datetime import datetime

import numpy as np
import pandas as pd

from common import REPO, load_paths, load_subreddits, norm_sub, quarter_index, quarter_label, uid_str

POLITICS = {"Politics: general", "Politics: partisan", "Politics: ideological", "Cross-partisan Q&A"}
PARTISAN_TYPES = {"Partisan (left)", "Partisan (right)"}
MEASURES = ["any_political", "partisan", "home_political"]
LABEL = {"any_political": "share also active in any political subreddit that quarter",
         "partisan": "share also active in a partisan subreddit that quarter",
         "home_political": "share whose home community is political (12)"}


def split(a: pd.DataFrame, b: pd.DataFrame, col: str) -> dict:
    """a, b: uid -> flag (one quarter each). The exact within / entry / exit split of share_b - share_a."""
    a, b = a.dropna(subset=[col]), b.dropna(subset=[col])
    sa, sb = set(a.uid), set(b.uid)
    stay = sa & sb
    fa, fb = a.set_index("uid")[col], b.set_index("uid")[col]
    st = list(stay)
    lv, jn = list(sa - sb), list(sb - sa)
    p_a, p_b = float(fa.mean()), float(fb.mean())
    ps_a = float(fa.loc[st].mean()) if st else np.nan
    ps_b = float(fb.loc[st].mean()) if st else np.nan
    p_lv = float(fa.loc[lv].mean()) if lv else np.nan
    p_jn = float(fb.loc[jn].mean()) if jn else np.nan
    w_lv, w_jn = len(lv) / len(sa), len(jn) / len(sb)
    if st:
        within = ps_b - ps_a
        entry = w_jn * (p_jn - ps_b) if jn else 0.0
        exit_ = -w_lv * (p_lv - ps_a) if lv else 0.0
    else:                                    # no one stayed: the whole change is turnover
        within, entry, exit_ = 0.0, p_b - p_a, 0.0
    return dict(users_a=len(sa), users_b=len(sb), stayers=len(st), leavers=len(lv), joiners=len(jn),
                share_a=p_a, share_b=p_b, share_stayers_a=ps_a, share_stayers_b=ps_b, share_leavers=p_lv,
                share_joiners=p_jn, change=p_b - p_a, within=within, entry=entry, exit=exit_)


def main() -> None:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--forum", default="technology")
    ap.add_argument("--from", dest="q_from", help="first quarter for endpoints.csv (default: the first with --min-users)")
    ap.add_argument("--to", dest="q_to", default="2026Q3", help="last quarter (default 2026Q3, the last full one)")
    ap.add_argument("--min-users", type=int, default=100, help="quarters with fewer participants are left out")
    ap.add_argument("--min-cell", type=int, default=10)
    ap.add_argument("--config")
    args = ap.parse_args()

    paths = load_paths(args.config)
    net = paths["work_root"] / "networks"
    out = paths.get("outputs_root", REPO / "outputs") / "political_drift" / norm_sub(args.forum)
    out.mkdir(parents=True, exist_ok=True)
    s = norm_sub(args.forum)
    fp = net / "user_quarter" / f"{s}.parquet"
    if not fp.exists():
        raise SystemExit(f"Not found: {fp} (run 03_networks.py first)")
    started = datetime.now()

    # participants: everyone who posted or commented in the forum, by quarter
    f = pd.read_parquet(fp, columns=["uid", "quarter", "tier"])
    q_to = quarter_index(args.q_to)
    f = f[f.quarter <= q_to]
    n_q = f.groupby("quarter").uid.size()
    keep_q = n_q[n_q >= args.min_users].index
    f = f[f.quarter.isin(keep_q)].copy()
    if f.empty:
        raise SystemExit(f"No quarter with {args.min_users}+ participants in r/{args.forum}")

    # political activity that quarter, from the political subreddits' 03 tables
    pol_rows = [r for r in load_subreddits() if r.get("category", "") in POLITICS]
    pol, n_pol = [], 0
    for r in pol_rows:
        p = net / "user_quarter" / f"{norm_sub(r['subreddit'])}.parquet"
        if not p.exists():
            continue
        n_pol += 1
        d = pd.read_parquet(p, columns=["uid", "quarter"])
        d = d.merge(f[["uid", "quarter"]], on=["uid", "quarter"])
        if len(d):
            pol.append(d.assign(partisan=r.get("community_type", "") in PARTISAN_TYPES))
    if not n_pol:
        raise SystemExit("No political subreddit has a 03 user_quarter table: run 03_networks.py on all subreddits")
    if pol:
        p = pd.concat(pol).groupby(["uid", "quarter"]).partisan.max().reset_index()
        f = f.merge(p.assign(any_political=True), on=["uid", "quarter"], how="left")
        f["any_political"] = f.any_political.eq(True).astype(float)
        f["partisan"] = f.partisan.eq(True).astype(float)
    else:
        f["any_political"] = 0.0
        f["partisan"] = 0.0

    # home community, from 12 (either run); missing for users 12 did not see (no comment in a thread)
    measures = MEASURES[:2]
    for tag in ("mixing_politics", "mixing"):
        hp = net / tag / f"{s}_users.parquet"
        if hp.exists():
            h = pd.read_parquet(hp, columns=["user", "quarter", "home"])
            h["quarter"] = h.quarter.map(quarter_index)
            h["home_political"] = h.home.str.startswith("Politics").astype(float)
            f["user"] = uid_str(f.uid.to_numpy())
            f = f.merge(h[["user", "quarter", "home_political"]], on=["user", "quarter"], how="left").drop(columns="user")
            measures = MEASURES
            break

    pops = {"all participants": f, "regulars": f[f.tier == "regular"]}
    k = args.min_cell
    first_q = {}
    for pop, d in pops.items():
        first_q[pop] = d.groupby("uid").quarter.min()

    share_rows, dec_rows, end_rows, coh_rows = [], [], [], []
    qs = sorted(f.quarter.unique())
    q_from = quarter_index(args.q_from) if args.q_from else qs[0]
    for m in measures:
        for pop, d in pops.items():
            d = d.dropna(subset=[m])
            by_q = {q: g[["uid", m]] for q, g in d.groupby("quarter")}
            for q in qs:
                g = by_q.get(q)
                n = 0 if g is None else len(g)
                share_rows.append(dict(measure=m, population=pop, quarter=quarter_label(q), users=n,
                                       share=round(float(g[m].mean()), 4) if n >= k else None))
            cum = dict(within=0.0, entry=0.0, exit=0.0)
            first_share = None
            for qa, qb in zip(qs[:-1], qs[1:]):
                if qa not in by_q or qb not in by_q:    # every consecutive pair, so the parts add up to the total
                    continue
                r = split(by_q[qa], by_q[qb], m)
                first_share = r["share_a"] if first_share is None else first_share
                for c in cum:
                    cum[c] += r[c]
                dec_rows.append(dict(measure=m, population=pop, quarter_from=quarter_label(qa), quarter=quarter_label(qb),
                                     **{c: round(v, 5) if isinstance(v, float) else v for c, v in r.items()},
                                     cum_within=round(cum["within"], 5), cum_entry=round(cum["entry"], 5),
                                     cum_exit=round(cum["exit"], 5), cum_total=round(r["share_b"] - first_share, 5)))
            if q_from in by_q and q_to in by_q:
                r = split(by_q[q_from], by_q[q_to], m)
                end_rows.append(dict(measure=m, population=pop, quarter_from=quarter_label(q_from),
                                     quarter_to=quarter_label(q_to),
                                     **{c: round(v, 5) if isinstance(v, float) else v for c, v in r.items()}))
            # cohorts: the year a user is first seen in the forum (within this population)
            fq = first_q[pop]
            first_label = quarter_label(qs[0])
            coh = d.join(fq.rename("first"), on="uid")
            coh["cohort"] = np.where(coh["first"] == qs[0], f"already active in {first_label}",
                                     (1970 + coh["first"] // 4).astype(str))
            g = coh.groupby(["cohort", "quarter"])[m].agg(["size", "mean"]).reset_index()
            for _, x in g.iterrows():
                coh_rows.append(dict(measure=m, population=pop, cohort=x.cohort, quarter=quarter_label(int(x.quarter)),
                                     users=int(x["size"]), share=round(float(x["mean"]), 4) if x["size"] >= k else None))

    shares, dec, ends, cohs = (pd.DataFrame(x) for x in (share_rows, dec_rows, end_rows, coh_rows))
    for t in (shares, cohs):
        t["users"] = t.users.astype(float).where(t.users >= k)
    for t in (dec, ends):                       # group sizes under the cell minimum: blank the group's share
        if len(t):
            for grp, col in (("stayers", "share_stayers_a"), ("stayers", "share_stayers_b"),
                             ("leavers", "share_leavers"), ("joiners", "share_joiners")):
                t[col] = t[col].where(t[grp] >= k)
    shares.to_csv(out / "shares.csv", index=False)
    dec.to_csv(out / "decomposition.csv", index=False)
    ends.to_csv(out / "endpoints.csv", index=False)
    cohs.to_csv(out / "cohorts.csv", index=False)

    # figures: cumulative split (left) and cohorts (right), all participants
    import matplotlib
    matplotlib.use("Agg")
    import matplotlib.pyplot as plt
    for m in measures:
        dd = dec[(dec.measure == m) & (dec.population == "all participants")]
        cc = cohs[(cohs.measure == m) & (cohs.population == "all participants")]
        if dd.empty:
            continue
        fig, ax = plt.subplots(1, 2, figsize=(13, 5))
        dd = pd.concat([pd.DataFrame({"quarter": [dd.quarter_from.iloc[0]], "cum_total": [0.0], "cum_within": [0.0],
                                      "cum_entry": [0.0], "cum_exit": [0.0]}), dd], ignore_index=True)   # the origin
        x = range(len(dd))
        for col, lab, st in (("cum_total", "total change", dict(color="black", lw=2.2)),
                             ("cum_within", "within users (stayers changing)", dict(color="#1F4E79")),
                             ("cum_entry", "entry (joiners differ)", dict(color="#CC6677")),
                             ("cum_exit", "exit (leavers differed)", dict(color="#DDAA33"))):
            ax[0].plot(x, 100 * dd[col], label=lab, marker="o", ms=2.5, **st)
        ax[0].axhline(0, color="grey", lw=0.6)
        ax[0].set_xticks(list(x)[::4], dd.quarter.tolist()[::4], rotation=45)
        ax[0].set_ylabel("percentage points since " + dd.quarter.iloc[0])
        ax[0].set_title("Change in the share, and where it came from")
        ax[0].legend(frameon=False, fontsize=9)
        order = sorted(cc.cohort.unique(), key=lambda c: (not c.startswith("already"), c))
        for c in order:
            y = cc[cc.cohort == c]
            ax[1].plot([quarter_index(q) for q in y.quarter], 100 * y.share, label=c, lw=1.6, marker="o", ms=2.5)
        ticks = sorted({quarter_index(q) for q in cc.quarter})[::4]
        ax[1].set_xticks(ticks, [quarter_label(t) for t in ticks], rotation=45)
        ax[1].set_ylabel("% of the cohort's participants that quarter")
        ax[1].set_title("Share by entry cohort (year first seen)")
        ax[1].legend(frameon=False, fontsize=8, title="cohort")
        for a in ax:
            a.spines[["top", "right"]].set_visible(False)
        fig.suptitle(f"r/{args.forum} participants: {LABEL[m]}", fontweight="bold")
        fig.text(0.01, 0.005, "Flat cohort lines with newer cohorts lower = composition; lines falling within cohorts = "
                 "within-user change. All participants (posted or commented that quarter).", fontsize=8, color="grey")
        fig.tight_layout(rect=(0, 0.03, 1, 1))
        fig.savefig(out / f"figure_{m}.png", dpi=200)
        plt.close(fig)

    info = dict(started=started.isoformat(timespec="seconds"), finished=datetime.now().isoformat(timespec="seconds"),
                command=sys.argv, forum=args.forum, quarters=[quarter_label(q) for q in qs],
                quarter_from=quarter_label(q_from), quarter_to=args.q_to, measures=measures,
                political_subreddits_with_tables=n_pol, min_users=args.min_users, min_cell=k)
    (out / "run_info.json").write_text(json.dumps(info, indent=2))
    show = ends[ends.population == "all participants"] if len(ends) else ends
    for _, r in show.iterrows():
        print(f"{r.measure}: {100 * r.share_a:.1f}% in {r.quarter_from} -> {100 * r.share_b:.1f}% in {r.quarter_to} "
              f"(within {100 * r.within:+.1f}, entry {100 * r.entry:+.1f}, exit {100 * r.exit:+.1f} points; "
              f"{r.stayers:,} stayers)")
    print(f"Done: {out}")


if __name__ == "__main__":
    main()
