"""Stage 18: is a forum's falling political involvement the same people changing, or different people arriving?

    python scripts/18_political_drift.py                         # r/technology, with r/AskReddit as the baseline
    python scripts/18_political_drift.py --forums technology AskReddit --from 2022Q1 --to 2026Q3

Run 03_networks.py first (on every subreddit: political activity comes from the political subreddits' user_quarter
tables), and 12_mixing.py for the home-community measure (optional). Reads only those pseudonymous tables on the
laptop; writes aggregates only (no IDs) to <outputs_root>/political_drift/<forum>/, and the forums side by side to
<outputs_root>/political_drift/comparison.csv and comparison.png.

Why: r/technology's political overlap fell over the period (12: the share of its users whose home community is
political, or who post in political subreddits). That can happen in two ways with different meanings:
  within-user   the same people post less in political subreddits (drift away from politics)
  composition   political users leave, or newcomers who were never political arrive (the audience changes)
and either can be particular to the forum or Reddit-wide: r/AskReddit (the general comparator) is the baseline.

Measures, for each user and quarter (people who posted or commented in the forum that quarter):
  any_political   posted or commented in any political subreddit that quarter (general, partisan, ideological,
                  cross-partisan Q&A)
  partisan        ... in a partisan subreddit (r/democrats, r/Liberal, r/progressive, r/Conservative, r/Republican)
  home_political  12's home community is political (where the user posted most outside the forum). A user's home
                  can switch away from politics because other activity grew, with political posting unchanged:
                  compare with any_political. Only for forums with 12's <forum>_users.parquet (not r/AskReddit).
Populations: all participants, and regulars (03's tier).
Quarters before --from are left out (the data begins in November 2021, so 2021Q4 has two months, not three).

Outputs, per forum:
  shares.csv          measure, population, quarter: users, share
  decomposition.csv   for each pair of consecutive quarters, the change in the share split exactly into
                      within    stayers' (users active in both quarters) own change
                      entry     joiners differing from stayers
                      exit      leavers having differed from stayers
                      turnover  entry + exit
                      and the cumulative sums from --from (cum_total = share - share at --from)
  endpoints.csv       the same split between --from and --to directly, with the stayers, leavers and joiners
                      and their shares
  cohorts.csv         share by entry cohort (the year a user is first seen in the forum, from --from) and quarter
  figure_<measure>.png  left: cumulative change, within users vs turnover; right: the cohorts' shares
Across forums: comparison.csv (measure, population, quarter, one share column per forum) and comparison.png.
Cells with fewer than --min-cell users are blanked.

Reading the split: in a forum where most users come and go within a quarter, entry and exit are each large and
of opposite sign (a one-off user counts as a joiner, then as a leaver), so the figure shows their sum, turnover.
A cohort's share is among the cohort's members still active that quarter: those who stay are the heavier users,
active in more subreddits, so a cohort's line rises as its lighter members drop out (survivorship), not
necessarily because anyone became more political. Lines that fall together across cohorts are a period effect.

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
SHORT = {"any_political": "Any political subreddit", "partisan": "Partisan subreddit",
         "home_political": "Home community political"}


def split(a: pd.DataFrame, b: pd.DataFrame, col: str) -> dict:
    """a, b: uid -> flag (one quarter each). The exact within / entry / exit split of share_b - share_a."""
    sa, sb = set(a.uid), set(b.uid)
    fa, fb = a.set_index("uid")[col], b.set_index("uid")[col]
    st, lv, jn = list(sa & sb), list(sa - sb), list(sb - sa)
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
                share_joiners=p_jn, change=p_b - p_a, within=within, entry=entry, exit=exit_,
                turnover=entry + exit_)


def rnd(r: dict) -> dict:
    return {c: round(v, 5) if isinstance(v, float) else v for c, v in r.items()}


def analyse(f: pd.DataFrame, measures: list[str], k: int, q_from: int, q_to: int, out, title: str) -> pd.DataFrame:
    """f: uid, quarter, tier and one 0/1 column per measure, for one forum. Writes the forum's files; returns shares."""
    pops = {"all participants": f, "regulars": f[f.tier == "regular"]}
    qs = sorted(f.quarter.unique())
    share_rows, dec_rows, end_rows, coh_rows = [], [], [], []
    for m in measures:
        for pop, d in pops.items():
            d = d.dropna(subset=[m])
            by_q = {q: g[["uid", m]] for q, g in d.groupby("quarter")}
            for q in qs:
                g = by_q.get(q)
                n = 0 if g is None else len(g)
                share_rows.append(dict(measure=m, population=pop, quarter=quarter_label(q), users=n,
                                       share=round(float(g[m].mean()), 4) if n >= k else None))
            cum = dict(within=0.0, entry=0.0, exit=0.0, turnover=0.0)
            first_share = None
            for qa, qb in zip(qs[:-1], qs[1:]):
                if qa not in by_q or qb not in by_q:    # every consecutive pair, so the parts add up to the total
                    continue
                r = split(by_q[qa], by_q[qb], m)
                first_share = r["share_a"] if first_share is None else first_share
                for c in cum:
                    cum[c] += r[c]
                dec_rows.append(dict(measure=m, population=pop, quarter_from=quarter_label(qa), quarter=quarter_label(qb),
                                     **rnd(r), **{f"cum_{c}": round(v, 5) for c, v in cum.items()},
                                     cum_total=round(r["share_b"] - first_share, 5)))
            if q_from in by_q and q_to in by_q:
                end_rows.append(dict(measure=m, population=pop, quarter_from=quarter_label(q_from),
                                     quarter_to=quarter_label(q_to), **rnd(split(by_q[q_from], by_q[q_to], m))))
            # cohorts: the year a user is first seen in the forum (within this population, from --from)
            first = d.groupby("uid").quarter.min().rename("first")
            coh = d.join(first, on="uid")
            coh["cohort"] = np.where(coh["first"] == qs[0], f"already active in {quarter_label(qs[0])}",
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

    import matplotlib
    matplotlib.use("Agg")
    import matplotlib.pyplot as plt
    for m in measures:
        dd = dec[(dec.measure == m) & (dec.population == "all participants")]
        cc = cohs[(cohs.measure == m) & (cohs.population == "all participants")]
        if dd.empty:
            continue
        fig, ax = plt.subplots(1, 2, figsize=(13, 6))
        dd = pd.concat([pd.DataFrame({"quarter": [dd.quarter_from.iloc[0]], "cum_total": [0.0], "cum_within": [0.0],
                                      "cum_turnover": [0.0]}), dd], ignore_index=True)   # the origin
        x = range(len(dd))
        for col, lab, st in (("cum_total", "total change", dict(color="black", lw=2.4)),
                             ("cum_within", "within users (the same people changing)", dict(color="#1F4E79", lw=1.6)),
                             ("cum_turnover", "turnover (who joins and who leaves)", dict(color="#CC6677", lw=1.6))):
            ax[0].plot(x, 100 * dd[col], label=lab, marker="o", ms=2.5, **st)
        ax[0].axhline(0, color="grey", lw=0.6)
        ax[0].set_xticks(list(x)[::4], dd.quarter.tolist()[::4], rotation=45)
        ax[0].set_ylabel("percentage points since " + dd.quarter.iloc[0])
        ax[0].set_title("Change in the share, and where it came from")
        ax[0].legend(frameon=False, fontsize=9, loc="upper center", bbox_to_anchor=(0.5, -0.24), ncol=3)
        order = sorted(cc.cohort.unique(), key=lambda c: (not c.startswith("already"), c))
        for c in order:
            y = cc[cc.cohort == c]
            ax[1].plot([quarter_index(q) for q in y.quarter], 100 * y.share, label=c, lw=1.6, marker="o", ms=2.5)
        ticks = sorted({quarter_index(q) for q in cc.quarter})[::4]
        ax[1].set_xticks(ticks, [quarter_label(t) for t in ticks], rotation=45)
        ax[1].set_ylabel("% of the cohort's participants that quarter")
        ax[1].set_title("Share by entry cohort (year first seen)")
        ax[1].legend(frameon=False, fontsize=9, loc="upper center", bbox_to_anchor=(0.5, -0.24), ncol=4,
                     title="cohort (year first seen)", title_fontsize=9)
        for a in ax:
            a.spines[["top", "right"]].set_visible(False)
        fig.suptitle(f"{title} participants: {LABEL[m]}", fontweight="bold")
        fig.text(0.01, 0.005, "Turnover = entry + exit, which mostly cancel. Cohort lines that fall together = a period "
                 "effect; a cohort's line rising = mostly its lighter users dropping out. All participants.",
                 fontsize=8, color="grey")
        fig.tight_layout(rect=(0, 0.03, 1, 1))
        fig.savefig(out / f"figure_{m}.png", dpi=200)
        plt.close(fig)
    return shares


def main() -> None:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--forums", nargs="+", default=["technology", "AskReddit"],
                    help="forums to analyse; the last is drawn as the baseline in comparison.png")
    ap.add_argument("--from", dest="q_from", default="2022Q1", help="first quarter (default 2022Q1, the first full one)")
    ap.add_argument("--to", dest="q_to", default="2026Q3", help="last quarter (default 2026Q3, the last full one)")
    ap.add_argument("--min-users", type=int, default=100, help="quarters with fewer participants are left out")
    ap.add_argument("--min-cell", type=int, default=10)
    ap.add_argument("--config")
    args = ap.parse_args()

    paths = load_paths(args.config)
    net = paths["work_root"] / "networks"
    root = paths.get("outputs_root", REPO / "outputs") / "political_drift"
    started = datetime.now()
    q_from, q_to, k = quarter_index(args.q_from), quarter_index(args.q_to), args.min_cell
    name = {norm_sub(r["subreddit"]): r["subreddit"] for r in load_subreddits()}

    # participants: everyone who posted or commented in each forum, by quarter
    fs = {}
    for forum in args.forums:
        s = norm_sub(forum)
        fp = net / "user_quarter" / f"{s}.parquet"
        if not fp.exists():
            raise SystemExit(f"Not found: {fp} (run 03_networks.py first)")
        f = pd.read_parquet(fp, columns=["uid", "quarter", "tier"])
        f = f[(f.quarter >= q_from) & (f.quarter <= q_to)]
        n_q = f.groupby("quarter").uid.size()
        f = f[f.quarter.isin(n_q[n_q >= args.min_users].index)].reset_index(drop=True)
        if f.empty:
            raise SystemExit(f"No quarter with {args.min_users}+ participants in r/{forum}")
        fs[s] = f
    keys = pd.concat([f[["uid", "quarter"]] for f in fs.values()]).drop_duplicates()

    # political activity that quarter, from the political subreddits' 03 tables (one pass for all forums)
    pol, n_pol = [], 0
    for r in load_subreddits():
        if r.get("category", "") not in POLITICS:
            continue
        p = net / "user_quarter" / f"{norm_sub(r['subreddit'])}.parquet"
        if not p.exists():
            continue
        n_pol += 1
        d = pd.read_parquet(p, columns=["uid", "quarter"]).merge(keys, on=["uid", "quarter"])
        if len(d):
            pol.append(d.assign(partisan=r.get("community_type", "") in PARTISAN_TYPES))
    if not n_pol:
        raise SystemExit("No political subreddit has a 03 user_quarter table: run 03_networks.py on all subreddits")
    pol = (pd.concat(pol).groupby(["uid", "quarter"]).partisan.max().reset_index().assign(any_political=True)
           if pol else None)
    del keys

    all_shares, used = [], {}
    for s, f in fs.items():
        if pol is not None:
            f = f.merge(pol, on=["uid", "quarter"], how="left")
            f["any_political"] = f.any_political.eq(True).astype(float)
            f["partisan"] = f.partisan.eq(True).astype(float)
        else:
            f["any_political"] = 0.0
            f["partisan"] = 0.0
        measures = MEASURES[:2]
        for tag in ("mixing_politics", "mixing"):      # 12's home community, from either run
            hp = net / tag / f"{s}_users.parquet"
            if hp.exists():
                h = pd.read_parquet(hp, columns=["user", "quarter", "home"])
                h["quarter"] = h.quarter.map(quarter_index)
                h["home_political"] = h.home.str.startswith("Politics").astype(float)
                f["user"] = uid_str(f.uid.to_numpy())
                f = f.merge(h[["user", "quarter", "home_political"]], on=["user", "quarter"], how="left").drop(columns="user")
                measures = MEASURES
                break
        out = root / s
        out.mkdir(parents=True, exist_ok=True)
        sh = analyse(f, measures, k, q_from, q_to, out, f"r/{name.get(s, s)}")
        all_shares.append(sh.assign(forum=f"r/{name.get(s, s)}"))
        used[s] = measures
        ends = pd.read_csv(out / "endpoints.csv")
        for _, r in ends[ends.population == "all participants"].iterrows():
            print(f"r/{name.get(s, s)} {r.measure}: {100 * r.share_a:.1f}% in {r.quarter_from} -> "
                  f"{100 * r.share_b:.1f}% in {r.quarter_to} (within {100 * r.within:+.1f}, "
                  f"turnover {100 * r.turnover:+.1f} points; {r.stayers:,} stayers)")
        del f

    # the forums side by side
    sh = pd.concat(all_shares, ignore_index=True)
    cmp_ = sh.pivot_table(index=["measure", "population", "quarter"], columns="forum", values="share").reset_index()
    cmp_.columns.name = None
    cmp_.to_csv(root / "comparison.csv", index=False)
    if len(fs) > 1:
        import matplotlib
        matplotlib.use("Agg")
        import matplotlib.pyplot as plt
        ms = [m for m in MEASURES[:2]]
        fig, ax = plt.subplots(1, len(ms), figsize=(6.5 * len(ms), 5.6))
        forums = list(dict.fromkeys(sh.forum))
        cols = ["#1F4E79", "#CC6677", "#DDAA33", "#117733"]
        for a, m in zip(np.atleast_1d(ax), ms):
            for i, fo in enumerate(forums):
                for pop, ls in (("all participants", "-"), ("regulars", ":")):
                    y = sh[(sh.forum == fo) & (sh.measure == m) & (sh.population == pop)].dropna(subset=["share"])
                    a.plot([quarter_index(q) for q in y.quarter], 100 * y.share, ls=ls, color=cols[i % len(cols)],
                           marker="o" if ls == "-" else None, ms=2.5, lw=1.8 if ls == "-" else 1.3,
                           label=f"{fo}, {pop}")
            ticks = sorted({quarter_index(q) for q in sh.quarter})[::4]
            a.set_xticks(ticks, [quarter_label(t) for t in ticks], rotation=45)
            a.set_ylim(bottom=0)
            a.set_ylabel("% of participants that quarter")
            a.set_title(SHORT[m])
            a.spines[["top", "right"]].set_visible(False)
        h, lab = np.atleast_1d(ax)[0].get_legend_handles_labels()
        fig.legend(h, lab, frameon=False, fontsize=9, loc="lower center", bbox_to_anchor=(0.5, 0.04),
                   ncol=min(4, 2 * len(forums)))
        fig.suptitle("Share of each forum's participants also active in political subreddits that quarter",
                     fontweight="bold")
        fig.text(0.01, 0.005, f"{forums[-1]} is the baseline: a fall there too is Reddit-wide, not particular to the "
                 "forum. Solid: all participants; dotted: regulars.", fontsize=8, color="grey")
        fig.tight_layout(rect=(0, 0.13, 1, 1))
        fig.savefig(root / "comparison.png", dpi=200)
        plt.close(fig)

    info = dict(started=started.isoformat(timespec="seconds"), finished=datetime.now().isoformat(timespec="seconds"),
                command=sys.argv, forums=args.forums, measures=used, quarter_from=args.q_from, quarter_to=args.q_to,
                political_subreddits_with_tables=n_pol, min_users=args.min_users, min_cell=k)
    (root / "run_info.json").write_text(json.dumps(info, indent=2))
    print(f"Done: {root}")


if __name__ == "__main__":
    main()
