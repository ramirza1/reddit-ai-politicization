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
4. replies.csv          direct replies to group members' comments: valence and intensity of the replies, and how
                        closely reply valence follows the parent's (correlation)
Figures (outputs/figures/broker_emotion/<run id>/): E1 own expression, E2 entry change, E3 replies.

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
    own_rows, ctx_rows, ent_rows, rep_rows, info = [], [], [], [], {}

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
            for g in [*FLAGS, "Other regulars"]:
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
                                 "mean_parent_valence": round(x.parent_valence.mean(), 4),
                                 "reply_parent_correlation": round(float(np.corrcoef(x.valence, x.parent_valence)[0, 1]), 4)
                                 if x.valence.std() > 0 and x.parent_valence.std() > 0 else None})
            info[f"{s}_{q}"] = {"comments": len(c), "regulars_in_core": len(k),
                                "flags": {fl: int(flags[fl].sum()) for fl in FLAGS},
                                "measure": "external scores" if ext is not None else "VADER compound"}
            tqdm.write(f"  {len(c):,} comments scored; brokers {int(flags['Broker'].sum())}, central "
                       f"{int(flags['Central'].sum())}, cross-community {int(flags['Cross-community'].sum())}")

    tabs = {"own_expression": own_rows, "thread_context": ctx_rows, "entry_change": ent_rows, "replies": rep_rows}
    for nm, r in tabs.items():
        d_ = pd.DataFrame(r)
        for col in [x for x in d_.columns if x.endswith("_ci")]:
            d_[col.replace("_ci", "_lo")] = d_[col].map(lambda t: t[0])
            d_[col.replace("_ci", "_hi")] = d_[col].map(lambda t: t[1])
            d_ = d_.drop(columns=col)
        d_.to_csv(out / f"{nm}.csv", index=False)
        tabs[nm] = d_
    figures(tabs, fig, args.window)
    (out / "run_info.json").write_text(json.dumps({
        "started": started.isoformat(timespec="seconds"), "finished": datetime.now().isoformat(timespec="seconds"),
        "command": sys.argv, "quantile": args.quantile, "window": args.window, "min_thread": args.min_thread,
        "runs": info}, indent=2))
    print(f"Done: {out}\nFigures: {fig}")


def figures(t: dict, fig, window: int = 5) -> None:
    import matplotlib
    matplotlib.use("Agg")
    import matplotlib.pyplot as plt
    cols = {"Broker": "#E07B39", "Central": "#4477AA", "Cross-community": "#117733", "Other regulars": "#777777",
            "Occasional": "#AAAAAA", "One-off": "#CCCCCC"}
    note = ("Valence: VADER compound (-1 to +1), a placeholder until the LLM measure; intensity = |valence|. "
            "Bars: bootstrap 95% intervals. Pseudonymous, aggregates only.")

    def dots(d, panels, title, file, ylab_fn):
        if d is None or not len(d):
            return
        keys = d[["forum", "quarter"]].drop_duplicates().values.tolist()
        f_, axes = plt.subplots(len(panels), len(keys), figsize=(4.2 * len(keys) + 1, 2.9 * len(panels)), squeeze=False)
        for j, (fo, q) in enumerate(keys):
            x = d[(d.forum == fo) & (d.quarter == q)]
            for i, (col, lab) in enumerate(panels):
                ax = axes[i, j]
                y = np.arange(len(x))
                lo_c, hi_c = ylab_fn(col)
                if lo_c in x and hi_c in x:
                    ax.hlines(y, x[lo_c], x[hi_c], color="grey", lw=1.5)
                ax.scatter(x[col], y, c=[cols.get(g, "black") for g in x.group], s=45, zorder=3)
                ax.axvline(0, color="grey", lw=0.6, ls=":")
                ax.set_yticks(y, x.group if j == 0 else [""] * len(x))
                ax.invert_yaxis()
                ax.set_xlabel(lab, fontsize=9)
                if i == 0:
                    ax.set_title(f"r/{fo}, {q}", fontsize=10, fontweight="bold", loc="left")
                for sp_ in ("top", "right"):
                    ax.spines[sp_].set_visible(False)
        f_.suptitle(title, x=0.01, ha="left", fontweight="bold")
        f_.text(0.01, 0.005, note, fontsize=7, color="grey")
        f_.tight_layout(rect=(0, 0.03, 1, 0.92))
        f_.savefig(fig / f"{file}.png", dpi=200)
        d.to_csv(fig / f"{file}_data.csv", index=False)
        plt.close(f_)

    dots(t.get("own_expression"), [("mean_valence", "Mean valence of own comments"),
                                   ("mean_intensity", "Mean intensity of own comments")],
         "How brokers and other key actors express themselves", "E1_own_expression",
         lambda c: (c.replace("mean_", "") + "_lo", c.replace("mean_", "") + "_hi"))
    dots(t.get("entry_change"), [("valence_change", "Change in others' valence after entry"),
                                 ("intensity_change", "Change in others' intensity after entry"),
                                 ("unity_change", "Change in unity (1 - SD of valence) after entry")],
         f"Do threads calm down or heat up after a key actor joins?\n(the {window} comments by others after their first "
         f"comment in a thread, minus the {window} before)",
         "E2_entry_change", lambda c: (c + "_lo", c + "_hi"))
    dots(t.get("replies"), [("mean_reply_valence", "Valence of replies they receive"),
                            ("mean_reply_intensity", "Intensity of replies they receive")],
         "How others reply to key actors", "E3_replies",
         lambda c: (c.replace("mean_", "") + "_lo", c.replace("mean_", "") + "_hi"))


if __name__ == "__main__":
    main()
