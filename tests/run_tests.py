"""Builds a tiny fake Parquet archive, runs the scripts on it and checks the output.

    python tests/run_tests.py
"""
from __future__ import annotations

import importlib
import json
import math
import subprocess
import sys
import tempfile
from pathlib import Path

import numpy as np
import pandas as pd
import pyarrow as pa
import pyarrow.parquet as pq

REPO = Path(__file__).resolve().parents[1]
JAN, FEB = 1672617600, 1675296000   # 2023-01-02, 2023-02-02 (UTC)


def write(derived: Path, sub: str, kind: str, rows: list[dict]) -> None:
    d = derived / sub.lower() / kind / "year=2023"
    d.mkdir(parents=True, exist_ok=True)
    pq.write_table(pa.Table.from_pylist(rows), d / "part-00000.parquet")


def post(i, sub, ts, title, selftext="", author="alice", removed=None):
    return {"id": f"p{i}", "subreddit": sub, "author": author, "created_utc": ts, "score": 1,
            "title": title, "selftext": selftext, "removed_by_category": removed, "num_comments": 0}


def comment(i, sub, ts, link, body, author="bob"):
    return {"id": f"c{i}", "subreddit": sub, "author": author, "created_utc": ts, "score": 1,
            "link_id": f"t3_{link}", "parent_id": f"t3_{link}", "body": body}


def _test_subreddits() -> Path:
    """The subreddit list with r/antiai's and r/accelerate's series starts blank: the fixtures are dated 2022-2023,
    before those communities began. test_series_start checks the real starts."""
    import csv
    rows = list(csv.DictReader(open(REPO / "config" / "subreddits.csv", encoding="utf-8-sig")))
    for r in rows:
        if r["subreddit"] in ("antiai", "accelerate"):
            r["series_start"] = ""
    f = Path(tempfile.mkdtemp()) / "subreddits.csv"
    with open(f, "w", newline="", encoding="utf-8") as fh:
        w = csv.DictWriter(fh, fieldnames=list(rows[0]))
        w.writeheader()
        w.writerows(rows)
    return f


TEST_SUBS = _test_subreddits()


def run(*args, real_config: bool = False) -> str:
    import os
    env = dict(os.environ)
    if real_config:
        env.pop("REDDIT_AI_SUBREDDITS_CSV", None)
    else:
        env["REDDIT_AI_SUBREDDITS_CSV"] = str(TEST_SUBS)
    r = subprocess.run([sys.executable, *map(str, args)], cwd=REPO, capture_output=True, text=True, env=env)
    if r.returncode:
        print(r.stdout, r.stderr)
        raise SystemExit(f"FAILED: {args}")
    return r.stdout


def main() -> None:
    tmp = Path(tempfile.mkdtemp())
    derived = tmp / "derived"
    cfg = tmp / "paths.yaml"
    cfg.write_text(f"derived_root: '{derived.as_posix()}'\nraw_root: '{tmp.as_posix()}'\n"
                   f"work_root: '{(tmp / 'work').as_posix()}'\noutputs_root: '{(tmp / 'outputs').as_posix()}'\n")

    write(derived, "antiai", "submissions", [
        post(1, "antiai", JAN, "What do you think of AI?"),                        # AI
        post(2, "antiai", JAN, "Claude Monet exhibition"),                         # name, no context: not AI
        post(3, "antiai", JAN, "Claude is the best model for coding"),             # context term + context word
        post(4, "antiai", FEB, "My Gemini horoscope", author="AutoModerator"),     # not AI; not a person
        post(5, "antiai", FEB, "New data centers in my town"),                     # data centre only
        post(6, "antiai", FEB, "[removed]", "[removed]", removed="moderator"),     # removed
        post(7, "antiai", FEB, "Al Gore said the plains are flat"),                # 'Al', 'said', 'plains': not AI
    ])
    write(derived, "antiai", "comments", [
        comment(1, "antiai", JAN, "p1", "I agree", author="carol"),                # in AI thread
        comment(2, "antiai", JAN, "p2", "ChatGPT wrote a poem about this"),        # AI outside AI thread
        comment(3, "antiai", FEB, "p5", "llama farms are cute", author="RemindMeBot"),
        comment(4, "antiai", FEB, "p7", "[removed]"),
        comment(5, "antiai", FEB, "p7", ("x " * 400) + "ai bros again"),          # lowercase ai, match past 600 chars
        comment(6, "antiai", FEB, "p7", "clankers everywhere"),                   # a new (watch) term alone
        comment(7, "antiai", FEB, "p7", "Your post about AI was removed", author="AutoModerator"),  # bot: left out
    ])
    write(derived, "Conservative", "submissions", [post(10, "Conservative", JAN, "Tax policy")])
    write(derived, "Conservative", "comments", [
        comment(10, "Conservative", JAN, "p10", "OpenAI lobbying"),
        comment(11, "Conservative", JAN, "p10", "AI data centers are raising my electric bill"),
        comment(12, "Conservative", JAN, "p10", "AI will take our jobs", author="dave"),
    ])

    out = run("scripts/01_ai_filter.py", "--subreddits", "antiai", "Conservative", "--config", cfg)
    base = tmp / "work" / "ai_filter"
    s = pd.read_parquet(base / "flags" / "antiai_submissions.parquet").set_index("id")
    c = pd.read_parquet(base / "flags" / "antiai_comments.parquet").set_index("id")
    assert s.ai.to_dict() == {"p1": True, "p2": False, "p3": True, "p5": False, "p6": False,
                              "p7": False}, s.ai                                # p4 (AutoModerator) left out
    assert s.loc["p5", "data_centre"] and not s.loc["p5", "ai"]
    assert s.loc["p6", "removed"] and s.loc["p1", "terms"] == "AI" and s.loc["p3", "terms"] == "Claude", s.terms
    assert c.loc["c1", "in_ai_thread"] and not c.loc["c1", "ai"]
    assert c.loc["c2", "ai"] and not c.loc["c2", "in_ai_thread"] and c.loc["c2", "terms"] == "ChatGPT*"
    assert "c3" not in c.index and "c7" not in c.index, "bot comments are left out of the flags"
    assert c.loc["c4", "removed"] and c.loc["c5", "ai"]
    assert "alice" not in s.to_string() and "author" not in s.columns, "usernames must not be written"

    latest = base / "latest"
    runs = sorted((base / "runs").iterdir())
    assert len(runs) == 1 and (runs[0] / "run_info.json").exists() and (runs[0] / "keywords.csv").exists()
    m = pd.read_csv(latest / "monthly_counts.csv")
    jan = m[(m.subreddit == "antiai") & (m.month == "2023-01")].iloc[0]
    feb = m[(m.subreddit == "antiai") & (m.month == "2023-02")].iloc[0]
    assert (jan.submissions, jan.ai_submissions, jan.comments, jan.comments_in_ai_threads,
            jan.ai_comments_outside_ai_threads) == (3, 2, 2, 1, 1), jan
    assert (jan.authors, jan.ai_authors) == (3, 3), jan            # alice, bob, carol; all AI-engaged
    assert (feb.authors, feb.data_centre_submissions, feb.removed_submissions, feb.removed_comments) == (2, 1, 1, 1), feb
    assert (feb.comments, feb.ai_comments, feb.bot_comments, feb.bot_submissions) == (3, 2, 2, 1), feb   # RemindMeBot, AutoModerator out
    assert set(m.category) == {"AI communities", "Politics: partisan"}, set(m.category)
    cons = m[m.subreddit == "Conservative"].iloc[0]
    assert cons.ai_comments_outside_ai_threads == 3

    p = pd.read_csv(latest / "precision_sample.csv")
    assert list(p.columns[:5]) == ["subreddit", "category", "kind", "id", "stratum"], list(p.columns)
    main = p[p.stratum == "main"]
    assert {"p1", "p3", "c2", "c5", "c6", "c10"} <= set(main.id) and "relevant" in p.columns, p
    assert set(p[p.stratum == "ai (lower case only)"].id) == {"c5"}, p[["stratum", "id"]]
    assert set(p[p.stratum == "clanker(s)"].id) == {"c6"}, p[["stratum", "id"]]
    assert "ai bros" in main.set_index("id").loc["c5", "text"], "snippet should show the matched term"
    r = pd.read_csv(latest / "recall_sample.csv")
    assert "p6" not in set(r.id) and "p2" in set(r.id), r          # removed text never sampled

    out = run("scripts/01_ai_filter.py", "--subreddits", "antiai", "--config", cfg)
    assert "already done" in out, out
    assert len(list((base / "runs").iterdir())) == 2, "each run gets its own folder"

    # series_start: r/grok counts only from 2023-11 (config/subreddits.csv)
    DEC = 1701993600                                                           # 2023-12-08
    write(derived, "grok", "submissions", [post(20, "grok", JAN, "grok this poem"), post(21, "grok", DEC, "Grok AI is wild")])
    write(derived, "grok", "comments", [comment(20, "grok", JAN, "p20", "nice"), comment(21, "grok", DEC, "p21", "agreed")])
    run("scripts/01_ai_filter.py", "--subreddits", "grok", "--config", cfg)
    g = pd.read_csv(latest / "monthly_counts.csv")
    g = g[g.subreddit == "grok"]
    assert list(g.month) == ["2023-12"] and (g.submissions.iloc[0], g.comments_in_ai_threads.iloc[0]) == (1, 1), g

    # test years only -> the next full run rebuilds it
    run("scripts/01_ai_filter.py", "--subreddits", "antiai", "--years", "2023", "--config", cfg)
    out = run("scripts/01_ai_filter.py", "--subreddits", "antiai", "--config", cfg)
    assert "test years only" in out, out
    # a changed dictionary -> rebuilt; tables note subreddits built with the old one
    kw = tmp / "keywords.csv"
    kw.write_text((REPO / "config" / "keywords.csv").read_text(encoding="utf-8-sig")
                  + "flibbertigibbet,\\bflibbertigibbet\\b,no,counts alone,test,test,yes,\n", encoding="utf-8")
    out = run("scripts/01_ai_filter.py", "--subreddits", "antiai", "--keywords", kw, "--config", cfg)
    assert "rebuilding" in out and "older dictionary" in out and "Conservative" in out, out
    assert not (derived / "_analysis").exists(), "nothing should be written next to the Parquet"
    shared = tmp / "outputs" / "ai_filter" / "latest"
    assert (shared / "monthly_counts.csv").exists() and (shared / "precision_sample.csv").exists()
    assert not list((tmp / "outputs").rglob("*.parquet")), "flags stay on the laptop"
    out = run("scripts/04_term_counts.py", "--config", cfg)
    tc = tmp / "work" / "term_counts" / "latest"
    assert len(list((tmp / "work" / "term_counts" / "runs").iterdir())) == 1
    assert (tc / "run_info.json").exists() and (tc / "keywords.csv").exists()
    terms = pd.read_csv(tc / "term_monthly.csv")
    prim = pd.read_csv(tc / "primary_kind_monthly.csv")
    a = terms[terms.subreddit == "antiai"].groupby(["term", "kind"])[["posts", "comments"]].sum()
    assert a.loc[("AI", "general")].tolist() == [1, 1], a                     # p1; c5 (lower case)
    assert a.loc[("ChatGPT*", "model/product")].tolist() == [0, 1], a          # c2
    assert a.loc[("data centre(s)", "infrastructure")].tolist() == [1, 0], a  # p5, not AI
    pa_ = prim[prim.subreddit == "antiai"].groupby("primary_kind")[["posts", "comments"]].sum()
    assert pa_.loc["general"].tolist() == [1, 1] and pa_.loc["model/product"].tolist() == [1, 1], pa_
    assert pa_.loc["slang"].tolist() == [0, 1] and "infrastructure" not in pa_.index, pa_
    assert (tmp / "outputs" / "term_counts" / "latest" / "term_monthly.csv").exists()
    print("04 term counts: ok (term counts, most specific kind wins, data centres kept out)")
    out = run("scripts/05_ai_texts.py", "--config", cfg)
    tx = pd.read_parquet(tmp / "work" / "ai_texts" / "conservative_comments.parquet").set_index("id")
    assert set(tx.index) == {"c10", "c11", "c12"} and "author" not in tx.columns, tx
    assert tx.loc["c12", "text"] == "AI will take our jobs"
    s_ = pd.read_parquet(tmp / "work" / "ai_texts" / "antiai_submissions.parquet").set_index("id")
    assert "p5" in s_.index and not s_.loc["p5", "ai"] and s_.loc["p5", "data_centre"], s_   # data centre only
    assert "p2" not in s_.index                                                           # not matched
    out = run("scripts/05_ai_texts.py", "--config", cfg)
    assert "up to date" in out, out
    out = run("scripts/06_issue_counts.py", "--config", cfg)
    im = pd.read_csv(tmp / "work" / "issue_counts" / "latest" / "issue_monthly.csv")
    c = im[im.subreddit == "Conservative"].set_index("issue").comments
    assert c["(all texts)"] == 3 and c["labor_automation"] == 1 and c["data_centers"] == 1, c
    assert c["ai_companies_models"] == 1 and c.get("(no category)", 0) == 0, c                    # "OpenAI lobbying"
    a = im[im.subreddit == "antiai"].groupby("issue").comments.sum()
    assert a["using_ai"] == 1, a                                                          # "ChatGPT wrote a poem"
    smp = pd.read_csv(tmp / "work" / "issue_counts" / "latest" / "issue_sample.csv")
    assert "relevant" in smp.columns and set(smp.issue) >= {"labor_automation", "using_ai"}
    assert (tmp / "outputs" / "issue_counts" / "latest" / "issue_monthly.csv").exists()
    assert set(im.scope) == {"keywords"}, im                         # nothing extracted whole yet: matches everywhere
    flags_dir = sorted((tmp / "work" / "issue_counts" / "runs").iterdir())[-1] / "item_flags"
    fl = pd.read_parquet(flags_dir / "conservative_comments.parquet").set_index("id")
    assert set(fl.index) == {"c10", "c11", "c12"} and fl.loc["c12", "labor_automation"], fl     # one row per text
    assert not (tmp / "outputs" / "issue_counts" / "latest" / "item_flags").exists()          # flags stay in the run
    # 01b: bot texts found by wording and by repetition, counts adjusted, 06 skips them
    tx_path = tmp / "work" / "ai_texts" / "conservative_comments.parquet"
    tx = pd.read_parquet(tx_path)
    base = tx.iloc[0]
    extra = [dict(base, id=f"bot{i}", text=f"Hey u/user{i}, thanks for posting about ChatGPT. I am a bot, and this "
                  "action was performed automatically. Please contact the moderators of this subreddit.")
             for i in range(3)]
    extra += [dict(base, id=f"tpl{i}", text=f"Reminder #{i}: AI art posts must be flaired and follow rule four of "
                   "this community or they will be removed by the mod team")
              for i in range(30)]
    pd.concat([tx, pd.DataFrame(extra)], ignore_index=True).to_parquet(tx_path, index=False)
    out = run("scripts/01b_bot_texts.py", "--config", cfg)
    bots = pd.read_parquet(tmp / "work" / "bots" / "latest" / "bot_ids.parquet")
    assert set(bots.loc[bots.rule == "bot text", "id"]) == {"bot0", "bot1", "bot2"}, bots
    assert (bots.rule == "template").sum() == 30, bots
    assert not set(bots.id) & set(tx.id), "a real comment was flagged"
    adj = pd.read_csv(tmp / "work" / "bots" / "latest" / "monthly_counts_adjusted.csv")
    a_ = adj[(adj.subreddit == "Conservative") & (adj.month == base["month"])].iloc[0]
    assert a_.bot_ai_comments == 33, a_
    assert (tmp / "outputs" / "ai_filter" / "latest" / "monthly_counts_adjusted.csv").exists()
    run("scripts/06_issue_counts.py", "--config", cfg)
    im2 = pd.read_csv(tmp / "work" / "issue_counts" / "latest" / "issue_monthly.csv")
    c2 = im2[im2.subreddit == "Conservative"].set_index("issue").comments
    assert c2["(all texts)"] == 3, c2                                              # bots skipped
    print("01b bot texts: ok (wording and template rules, adjusted counts, 06 skips them)")
    print("05 AI texts + 06 issue counts: ok (matched rows only, no usernames, skip up to date, issues co-occur)")
    # 05 --whole-communities: every post and comment of an AI community (r/antiai); keyword matches elsewhere
    kw_ids = set(s_.index)
    before = im[im.subreddit == "antiai"].groupby("issue")[["posts", "comments"]].sum()
    out = run("scripts/05_ai_texts.py", "--whole-communities", "--config", cfg)
    tdir = tmp / "work" / "ai_texts"
    w_ = pd.read_parquet(tdir / "antiai_submissions.parquet").set_index("id")
    assert "p2" in w_.index and not w_.loc["p2", "ai"] and not w_.loc["p2", "data_centre"], w_   # unmatched, kept
    assert set(w_[w_.ai | w_.data_centre].index) == kw_ids, w_                                  # flags unchanged
    assert json.loads((tdir / "antiai.json").read_text())["scope"] == "whole"
    assert json.loads((tdir / "conservative.json").read_text()).get("scope", "keywords") == "keywords"
    assert "author" not in w_.columns
    out = run("scripts/05_ai_texts.py", "--subreddits", "antiai", "--config", cfg)                  # no flag:
    assert "up to date" in out, out                                                                # whole stays whole
    run("scripts/06_issue_counts.py", "--scope", "keywords", "--config", cfg)
    im3 = pd.read_csv(tmp / "work" / "issue_counts" / "latest" / "issue_monthly.csv")
    after = im3[im3.subreddit == "antiai"].groupby("issue")[["posts", "comments"]].sum()
    assert after.equals(before), (before, after)                                   # --scope keywords: matches only
    run("scripts/06_issue_counts.py", "--config", cfg)                             # default: r/antiai whole
    im4 = pd.read_csv(tmp / "work" / "issue_counts" / "latest" / "issue_monthly.csv")
    assert set(im4.loc[im4.subreddit == "antiai", "scope"]) == {"whole"}, im4
    assert set(im4.loc[im4.subreddit == "Conservative", "scope"]) == {"keywords"}, im4
    whole = im4[im4.subreddit == "antiai"].groupby("issue")[["posts", "comments"]].sum()
    n_whole = len(w_) + len(pd.read_parquet(tdir / "antiai_comments.parquet"))
    assert whole.loc["(all texts)"].sum() == n_whole > before.loc["(all texts)"].sum(), (whole, n_whole)
    c4 = im4[im4.subreddit == "Conservative"].groupby("issue")[["posts", "comments"]].sum()
    assert c4.equals(im3[im3.subreddit == "Conservative"].groupby("issue")[["posts", "comments"]].sum())   # unchanged
    info = json.loads((tmp / "work" / "issue_counts" / "latest" / "run_info.json").read_text())
    assert info["scope_by_subreddit"]["antiai"] == "whole" and info["scope"] == "whole", info
    print("05 --whole-communities: ok (AI communities whole, flags kept, others unchanged, stays whole; "
          "06 --scope keywords unchanged, 06 whole counts every r/antiai text)")

    # 02: pseudonymous user tables
    xpost = dict(post(30, "technology", FEB, "AI is coming for us", author="erin"), crosspost_parent="t3_p1",
                 link_flair_text="Artificial Intelligence")
    write(derived, "technology", "submissions", [xpost, post(31, "technology", FEB, "New phone", author="bob")])
    write(derived, "technology", "comments", [
        dict(comment(30, "technology", FEB, "p30", "so true", author="bob"), distinguished=None),   # schema from row 1
        dict(comment(31, "technology", FEB, "p30", "Please keep it civil", author="modfrank"), distinguished="moderator"),
        comment(32, "technology", FEB, "p31", "nice phone", author="[deleted]"),
    ])
    run("scripts/01_ai_filter.py", "--subreddits", "technology", "--config", cfg)
    priv = tmp / "private"
    with open(cfg, "a") as fh:
        fh.write(f"private_root: '{priv.as_posix()}'\n")
    r_ = subprocess.run([sys.executable, "scripts/02_user_activity.py", "--config", str(cfg)], cwd=REPO,
                        capture_output=True, text=True)
    assert r_.returncode and "--create-key" in (r_.stdout + r_.stderr), "no key: must stop, not make one silently"
    out = run("scripts/02_user_activity.py", "--create-key", "--subreddits", "antiai", "Conservative", "technology",
              "--thread-subs", "antiai", "technology", "--config", cfg)
    key = (priv / "pseudonym_key.bin").read_bytes()
    users = tmp / "work" / "users"
    um = pd.concat([pd.read_parquet(f) for f in (users / "user_month").glob("*.parquet")], ignore_index=True)
    import hashlib
    import hmac
    pn = {n: "u" + hmac.new(key, n.encode(), hashlib.sha256).hexdigest()[:16]
          for n in ("alice", "bob", "carol", "dave", "erin", "modfrank")}
    names = {v: k for k, v in pn.items()}
    um["name"] = um.user.map(names)
    assert um.name.notna().all(), "every pseudonym is a known user's (no bots, no [deleted])"
    for name in pn:
        assert name not in um.drop(columns="name").to_string(), "usernames must not be written"
    got = um.set_index(["name", "subreddit", "month"])[["posts", "ai_posts", "comments", "ai_comments",
                                                       "comments_in_ai_threads", "mod_comments"]]
    assert got.loc[("alice", "antiai", "2023-01")].tolist() == [3, 2, 0, 0, 0, 0], got     # p1-p3; p1, p3 AI
    assert got.loc[("alice", "antiai", "2023-02")].tolist() == [3, 0, 0, 0, 0, 0], got     # p5-p7 (bot p4 out)
    assert got.loc[("bob", "antiai", "2023-02")].tolist() == [0, 0, 3, 2, 0, 0], got       # c4-c6; c5, c6 AI
    assert got.loc[("carol", "antiai", "2023-01")].tolist() == [0, 0, 1, 0, 1, 0], got     # in an AI thread
    assert got.loc[("bob", "Conservative", "2023-01")].tolist() == [0, 0, 2, 2, 0, 0], got
    assert got.loc[("modfrank", "technology", "2023-02")].tolist() == [0, 0, 1, 0, 1, 1], got   # moderator
    assert len(um[um.subreddit == "antiai"]) == 5, um                                       # bots never appear
    assert um.loc[um.name == "bob", "user"].nunique() == 1, "one pseudonym per user across subreddits"
    ut = pd.read_parquet(users / "user_thread" / "antiai.parquet")
    ut["name"] = ut.user.map(names)
    assert ut.set_index(["name", "thread"]).comments.to_dict() == {("bob", "p2"): 1, ("bob", "p7"): 3,
                                                                   ("carol", "p1"): 1}, ut
    th = pd.read_parquet(users / "threads" / "technology.parquet").set_index("thread")
    assert th.loc["p30", "flair"] == "Artificial Intelligence" and th.loc["p30", "op_user"] == pn["erin"], th
    assert not (users / "user_thread" / "conservative.parquet").exists(), "thread tables only for --thread-subs"
    xp = pd.read_parquet(users / "crossposts.parquet")
    assert xp.set_index("post").loc["p30", "parent_subreddit"] == "antiai", xp
    sm = pd.read_csv(tmp / "outputs" / "users" / "summary.csv").set_index("subreddit")
    assert sm.loc["technology", "deleted_comments"] == 1 and sm.loc["technology", "users"] == 3, sm
    assert sm.matches_01.all(), "same posts and comments as 01's monthly counts"
    assert not list((tmp / "outputs").rglob("user_month*")), "user tables stay on the laptop"
    out = run("scripts/02_user_activity.py", "--subreddits", "antiai", "--config", cfg)
    assert "rebuilding" not in out and (users / "built" / "antiai.json").exists(), out
    print("02 user tables: ok (keyed pseudonyms, no names, counts match 01, moderators, threads, crossposts, "
          "no key made silently)")
    try:
        import umap  # noqa: F401  (topic modelling dependencies are optional)
        topics_ok = True
    except ImportError:
        topics_ok = False
    if topics_ok:
        rng = np.random.default_rng(3)
        themes = ["layoffs hiring job market entry level workers resume interview salary career",
                  "data center electricity bill grid water county zoning tax abatement noise",
                  "artists art theft copyright illustration style training stolen commission drawing",
                  "chatgpt helped me write code email summarize asked answer prompt homework"]
        months = ["2022-03", "2023-06", "2025-04", "2026-05"]
        for sub, kind in (("antiai", "comments"), ("conservative", "comments")):
            rows = []
            for i in range(700):
                words = themes[i % 4].split()
                txt = " ".join(rng.choice(words, size=25)) + " AI is everywhere honestly, using it felt better"
                if i % 9 == 0:
                    txt = "> a quoted parent line\n" + txt + " https://example.com"
                unmatched = i % 7 == 3                                      # no keyword: kept only in r/antiai
                rows.append(dict(id=f"{sub}{i}", subreddit=sub, kind=kind, month=months[i % 4], created_utc=0, score=1,
                                 link_id=None, parent_id=None, num_comments=None, ai=not unmatched, data_centre=False,
                                 in_ai_thread=True, terms=None if unmatched else "AI",
                                 text=(txt + f" note {i}") if i % 50 else "AI ok"))
            pd.DataFrame(rows).to_parquet(tmp / "work" / "ai_texts" / f"{sub}_{kind}.parquet", index=False)
        out = run("scripts/09_topics.py", "--config", cfg, "--subreddits", "antiai", "Conservative",
                  "--model", "tfidf", "--quick")
        latest = tmp / "work" / "topics" / "latest" / "antiai_conservative"           # one folder per kind of run
        t = pd.read_csv(latest / "pooled" / "topics.csv")
        terms = " ".join(t.top_terms)
        assert " ai," not in f" {terms}," and "chatgpt" in terms, terms               # "ai" dropped, names kept
        assert not {"using", "use", "felt", "feel", "better", "good"} & set(terms.replace(",", " ").split()), terms
        assert len(list((latest / "pooled" / "wordclouds").glob("topic_*.png"))) == len(t)   # a cloud per topic
        ex = pd.read_csv(latest / "pooled" / "examples.csv")
        assert not ex.text.str.contains("quoted parent|https").any()                  # quotes and links removed
        dt = pd.read_parquet(latest / "doc_topics.parquet")
        assert dt.words.min() >= 20                                                   # short texts dropped
        assert (tmp / "outputs" / "topics" / "latest" / "antiai_conservative" / "codebook_draft.csv").exists()
        assert not list((tmp / "outputs" / "topics").rglob("*.parquet"))              # doc-level file stays local
        info = json.loads((latest / "run_info.json").read_text())
        assert info["counts"]["discovery_half"] < info["counts"]["after_subset"]      # measurement half held out
        assert set(dt.period) == {"before ChatGPT", "Dec 2022-2024", "2025", "2026 (Jan-Oct)"}, set(dt.period)
        run("scripts/09_topics.py", "--config", cfg, "--subreddits", "antiai", "Conservative",
            "--model", "tfidf", "--quick", "--periods", "years")
        ly = tmp / "work" / "topics" / "latest" / "antiai_conservative_years"          # its own folder
        dy = pd.read_parquet(ly / "doc_topics.parquet")
        assert set(dy.period) == {"before ChatGPT", "Dec 2022-2023", "2025", "2026 (Jan-Oct)"}, set(dy.period)
        assert set(pd.read_csv(ly / "pooled" / "shares.csv").period) <= set(dy.period)
        assert not dt.ai.all() and set(dt.loc[~dt.ai, "subreddit"]) == {"antiai"}, dt     # whole AI community only
        assert info["counts"]["scope_by_subreddit"] == {"antiai": "whole", "Conservative": "keywords"}, info["counts"]
        for extra, folder in ((["--scope", "keywords"], "antiai_conservative_pooled_keywords"),
                              (["--keyword-only", "antiai"], "antiai_conservative_pooled_kw_antiai")):
            run("scripts/09_topics.py", "--config", cfg, "--subreddits", "antiai", "Conservative",
                "--model", "tfidf", "--quick", "--mode", "pooled", *extra)
            dk = pd.read_parquet(tmp / "work" / "topics" / "latest" / folder / "doc_topics.parquet")
            assert dk.ai.all(), (folder, dk)                                              # keyword matches only
        # sample first, clean second: exactly per_cell per cell, topped up when cleaned texts fall short, no
        # duplicates, the same draw for the same seed, the measurement half never read, subsets before the draw
        sys.path.insert(0, str(REPO / "scripts"))
        m09 = importlib.import_module("09_topics")
        m09.PERIODS = m09.PERIOD_SETS["years"]
        sd = Path(tempfile.mkdtemp()) / "work" / "ai_texts"
        sd.mkdir(parents=True)
        rows = []
        for i in range(3000):
            body = " ".join(rng.choice(themes[i % 4].split(), size=25)) + f" chatgpt {i}"
            if i % 3 == 0:                                   # long only because of a quoted line: short once cleaned
                body = "> " + body + "\nok AI"
            if i % 10 == 1:                                  # exact copies of one text
                body = "the same AI text " * 6
            rows.append(dict(id=f"s{i}", month="2025-05", ai=True, terms="AI" if i % 2 else "ChatGPT*", text=body))
        pd.DataFrame(rows).to_parquet(sd / "jobs_comments.parquet", index=False)
        sub_row = [{"subreddit": "jobs", "category": "Work and creative"}]
        d1, st1 = m09.load_texts(sd, sub_row, 20, per_cell=200, seed=7)
        d2, _ = m09.load_texts(sd, sub_row, 20, per_cell=200, seed=7)
        assert len(d1) == 200 and d1.id.tolist() == d2.id.tolist(), (len(d1), st1)       # exact, reproducible
        assert (m09.half(d1.id.tolist()) == 0).all() and d1.words.min() >= 20
        assert d1.clean.is_unique and st1["duplicates"] > 0 and st1["too_short_after_cleaning"] > 0, st1
        assert st1["cleaned"] < st1["discovery_half"], st1                                 # not everything cleaned
        d4, st4 = m09.load_texts(sd, sub_row, 20, per_cell=200, seed=7, oversample=1)      # rounds of 200: tops up
        assert st4["cleaned"] > 200 and sorted(d4.id) == sorted(d1.id), st4                 # the same draw
        d3, _ = m09.load_texts(sd, sub_row, 20, per_cell=200, seed=8)
        assert d3.id.tolist() != d1.id.tolist()                                             # the seed matters
        dg, sg = m09.load_texts(sd, sub_row, 20, per_cell=5000, subset="general_only")
        assert dg.general_only.all() and not dg.empty and sg["after_subset"] < st1["after_subset"], sg
        dall, sa = m09.load_texts(sd, sub_row, 20, per_cell=5000)                           # the whole cell
        assert len(dall) == sa["discovery_half"] - sa["too_short_after_cleaning"] - sa["duplicates"], sa
        print("09 topics: ok (discovery half only, cleaning, min length, stopwords after lemmas, word clouds, "
              "sample first then clean (exact per cell, top-up, no duplicates, seeded, subsets), "
              "latest/<label>, no doc file shared, --periods years, whole AI communities, --scope keywords, "
              "--keyword-only)")
    else:
        print("09 topics: skipped (pip install -r requirements-topics.txt to test)")
    # the real config: r/antiai from 2025-03, so 01 sees the new start and rebuilds, leaving the 2023 fixtures out
    run("scripts/01_ai_filter.py", "--subreddits", "antiai", "--config", cfg)          # up to date, no start
    out = run("scripts/01_ai_filter.py", "--subreddits", "antiai", "--config", cfg, real_config=True)
    assert "series start" in out and "rebuilding" in out, out
    fl = tmp / "work" / "ai_filter" / "flags" / "antiai_comments.parquet"
    assert not fl.exists() or len(pd.read_parquet(fl)) == 0, "months before the series start left out"
    out = run("scripts/01_ai_filter.py", "--subreddits", "antiai", "--config", cfg, real_config=True)
    assert "series start" not in out, out
    print("01 AI filter: ok (context rule, thread vs comment level, counts, bots left out, series start, sample strata, run folders, rebuilds, rebuild on a new series start)")


def test_networks() -> None:
    """03, 08 and 10 on hand-made 02 tables with a known network."""
    tmp = Path(tempfile.mkdtemp())
    cfg = tmp / "paths.yaml"
    cfg.write_text(f"work_root: '{(tmp / 'work').as_posix()}'\noutputs_root: '{(tmp / 'outputs').as_posix()}'\n")
    users = tmp / "work" / "users"
    pn = {n: "u" + f"{i + 1:016x}" for i, n in enumerate("ABCDEF")}
    cols = ["posts", "comments", "ai_posts", "ai_comments", "comments_in_ai_threads", "mod_posts", "mod_comments"]

    def um(sub, rows):
        d = pd.DataFrame([{"user": pn[u], "subreddit": sub, "month": m, **dict(zip(cols, [p, c, 0, ai, 0, 0, mod]))}
                          for u, m, p, c, ai, mod in rows])
        (users / "user_month").mkdir(parents=True, exist_ok=True)
        d.to_parquet(users / "user_month" / f"{sub.lower()}.parquet", index=False)

    #            user month      posts comments ai_comments mod_comments
    um("antiai", [("A", "2025-04", 0, 3, 1, 0), ("A", "2025-05", 0, 3, 0, 0),
                  ("B", "2025-04", 0, 3, 0, 0), ("B", "2025-05", 0, 3, 0, 0),
                  ("C", "2025-04", 0, 2, 0, 0), ("C", "2025-05", 0, 3, 0, 0),
                  ("D", "2025-04", 0, 3, 0, 0), ("D", "2025-06", 0, 2, 0, 1),
                  ("E", "2025-05", 0, 1, 0, 0),
                  ("F", "2025-05", 0, 2, 0, 0), ("F", "2025-07", 0, 3, 0, 0), ("F", "2025-08", 0, 2, 0, 0)])
    um("technology", [("F", "2025-02", 1, 0, 0, 0), ("A", "2025-04", 0, 5, 2, 0), ("A", "2025-05", 0, 1, 0, 0)])
    um("jobs", [("E", "2025-04", 0, 3, 0, 0), ("E", "2025-05", 0, 3, 0, 0)])
    um("AskReddit", [("B", "2025-04", 0, 2, 0, 0), ("C", "2025-04", 0, 4, 0, 0)])     # B: AskReddit only -> home
    um("recruitinghell", [("C", "2025-05", 0, 1, 0, 0)])                              # C: AskReddit is skipped
    (users / "user_thread").mkdir(parents=True)
    (users / "threads").mkdir(parents=True)
    ut = [("A", "t1"), ("B", "t1"), ("C", "t1"), ("E", "t1"), ("A", "t2"), ("B", "t2"), ("C", "t3"), ("D", "t3")]
    pd.DataFrame([{"user": pn[u], "thread": t, "subreddit": "antiai", "comments": 1, "first_month": "2025-04"}
                  for u, t in ut]).to_parquet(users / "user_thread" / "antiai.parquet", index=False)
    pd.DataFrame([{"thread": t, "subreddit": "antiai", "month": "2025-04", "op_user": pn["A"], "flair": f,
                   "ai_thread": True} for t, f in (("t1", "Jobs"), ("t2", "Art"), ("t3", "Art"))]
                 ).to_parquet(users / "threads" / "antiai.parquet", index=False)
    pd.DataFrame([{"post": "x1", "subreddit": "antiai", "month": "2025-05", "user": pn["A"], "parent": "y1",
                   "parent_subreddit": "technology"}]).to_parquet(users / "crossposts.parquet", index=False)

    run("scripts/03_networks.py", "--config", cfg, "--subreddits", "antiai", "technology", "jobs", "AskReddit",
        "recruitinghell",
        "--thread-subs", "antiai", "--min-shared", "1")
    net, out = tmp / "work" / "networks", tmp / "outputs"
    names = {v: k for k, v in pn.items()}
    uq = pd.read_parquet(net / "user_quarter" / "antiai.parquet")
    uq["name"] = uq.uid.map(lambda x: names[f"u{int(x):016x}"])
    tiers = uq.set_index(["name", "quarter"]).tier
    q2, q3 = (2025 - 1970) * 4 + 1, (2025 - 1970) * 4 + 2
    assert [tiers[(u, q2)] for u in "ABCDEF"] == ["regular"] * 4 + ["one-off", "occasional"], tiers
    assert tiers[("F", q3)] == "regular" and uq.set_index("name").loc["D", "mod_items"] == 1
    ts = pd.read_csv(out / "networks" / "tiers_summary.csv").set_index(["subreddit", "quarter", "tier"])
    assert ts.loc[("antiai", "2025Q2", "regular"), "users"] == 4, ts
    ov = pd.read_csv(out / "networks" / "subreddit_overlap.csv")
    o = ov[(ov.quarter == "2025Q2") & (ov.version == "all")]
    o = dict(zip(map(frozenset, zip(o.subreddit_a, o.subreddit_b)), o.shared_users))
    assert o[frozenset(("antiai", "technology"))] == 1 and o[frozenset(("antiai", "jobs"))] == 1, o
    assert o[frozenset(("jobs", "technology"))] == 0, o
    e = pd.read_csv(net / "coparticipation" / "antiai_2025Q2_edges.csv.gz")
    e["pair"] = [frozenset((names[a], names[b])) for a, b in zip(e.user_a, e.user_b)]
    w = dict(zip(e.pair, e.weight_frac))
    assert abs(w[frozenset("AB")] - (1 / 3 + 1)) < 1e-6 and abs(w[frozenset("CD")] - 1) < 1e-6, w  # 1/(n-1), n = all
    assert abs(w[frozenset("AC")] - 1 / 3) < 1e-6 and frozenset("AD") not in w and len(w) == 4, w
    assert dict(zip(e.pair, e.shared_threads))[frozenset("AB")] == 2
    nd = pd.read_csv(net / "coparticipation" / "antiai_2025Q2_nodes.csv.gz").set_index("user")
    assert len(nd) == 4 and nd.loc[pn["A"], "n_types"] == 2 and nd.loc[pn["A"], "threads"] == 2, nd
    for f in (out / "networks").glob("*.csv"):
        assert "u0000" not in f.read_text(), f"pseudonyms must not reach outputs: {f}"

    run("scripts/08_migration.py", "--config", cfg, "--forums", "antiai", "--compare", "technology",
        "--min-cell", "1")
    mg = out / "migration"
    co = pd.read_csv(mg / "cohort_origins.csv").set_index(["cohort_month", "community_type"])
    assert co.loc[("2025-05", "Tech"), "users"] == 1 and co.loc[("2025-05", "Work and creative"), "users"] == 1, co
    assert co.loc[("2025-04", "none in the sample"), "users"] == 4, co             # A's tech is the same month
    ch = pd.read_csv(mg / "cohorts.csv").set_index("cohort_month")
    assert ch.loc["2025-05", "newcomers"] == 2 and ch.loc["2025-05", "active_again_within_3m"] == 0.5, ch
    assert ch.loc["2025-05", "regular_in_a_later_quarter"] == 0.5, ch
    fs = pd.read_csv(mg / "feed_signatures.csv").set_index("month")
    assert fs.loc["2025-05", "commenters"] == 5 and fs.loc["2025-05", "newcomer_share"] == 0.4, fs
    assert fs.loc["2025-05", "driveby_share"] == 0.2, fs
    cc = pd.read_csv(mg / "concurrent.csv").set_index(["quarter", "forum_tier", "subreddit"])
    assert cc.loc[("2025Q2", "regular", "technology"), "users"] == 1, cc
    assert cc.loc[("2025Q2", "one-off", "jobs"), "users"] == 1, cc
    ci = pd.read_csv(mg / "carried_in.csv")
    assert ci.set_index("home_subreddit").loc["jobs", "comments_in_forum"] == 1, ci
    th = pd.read_csv(mg / "carried_in_threads.csv")
    assert th[(th.group == "carried in: Work and creative")].flair.tolist() == ["Jobs"], th
    pdist = pd.read_csv(mg / "participation_distribution.csv")
    pdist = pdist[pdist.quarter == "2025Q2"].set_index("bin").users
    assert pdist["5-9"] == 4 and pdist["1"] == 1 and pdist["2"] == 1, pdist
    ro = pd.read_csv(mg / "regulars_origins.csv")
    assert ro[(ro.quarter == "2025Q2")].regulars.sum() == 4, ro
    ft = pd.read_csv(mg / "flairs_by_tier.csv").set_index(["quarter", "flair", "tier"])
    assert ft.loc[("2025Q2", "Jobs", "regular"), "comments"] == 3 and ft.loc[("2025Q2", "Jobs", "one-off"), "comments"] == 1, ft
    assert ft.loc[("2025Q2", "Art", "regular"), "posts"] == 2, ft                       # A posted t2 and t3
    og = pd.read_csv(mg / "cohort_origins_groups.csv").set_index(["cohort_month", "community_type"])
    assert og.loc[("2025-05", "Work and creative"), "users"] == 1, og
    cg = pd.read_csv(mg / "concurrent_groups.csv")
    assert "AskReddit" in set(cg.community_group), cg
    xp = pd.read_csv(mg / "crossposts.csv")
    assert xp.iloc[0].direction == "into" and xp.iloc[0].other_subreddit == "technology", xp
    for f in mg.glob("*.csv"):
        assert "u0000" not in f.read_text(), f"pseudonyms must not reach outputs: {f}"
    run("scripts/12_mixing.py", "--config", cfg, "--forums", "antiai", "--min-commenters", "2", "--min-cell", "1")
    mx = out / "mixing"
    a = pd.read_csv(mx / "assortativity.csv").set_index(["quarter", "version"])
    assert abs(a.loc[("2025Q2", "all commenters"), "assortativity"] - (-0.27536)) < 1e-3, a       # by hand
    assert abs(a.loc[("2025Q2", "all commenters"), "within_community_share"] - 1 / 12) < 1e-3, a
    mm = pd.read_csv(mx / "mixing_matrix.csv")
    mm = mm[(mm.quarter == "2025Q2") & (mm.version == "all commenters")]
    tie = {frozenset((x, y)): v for x, y, v in zip(mm.home_a, mm.home_b, mm.tie_share)}
    assert abs(tie[frozenset(("Tech", "AskReddit"))] - (4 / 3) / 4) < 1e-4, tie
    assert abs(tie[frozenset(("Work and creative", "No other activity in the sample"))] - 1 / 4) < 1e-4, tie
    mu = pd.read_parquet(tmp / "work" / "networks" / "mixing" / "antiai_users.parquet")
    mu = mu[mu.quarter == "2025Q2"].set_index(mu[mu.quarter == "2025Q2"].user.map(names))
    assert mu.loc["B", "home"] == "AskReddit" and mu.loc["C", "home"] == "Work and creative", mu   # AskReddit rule
    assert mu.loc["A", "home"] == "Tech" and mu.loc["D", "home"] == "No other activity in the sample", mu
    assert abs(mu.loc["C", "ei"] - 2 / 3) < 1e-3 and mu.loc["A", "ei"] == 1 and mu.loc["C", "communities_met"] == 3, mu
    assert (tmp / "work" / "networks" / "mixing" / "antiai_2025Q2_sample_edges.csv.gz").exists()
    assert mu.loc["A", "forum_share"] == 0.5 and mu.loc["D", "forum_share"] == 1.0, mu        # A: 6 here, 6 in tech
    pf = pd.read_csv(mx / "primary_forum.csv").set_index(["quarter", "tier"])
    assert pf.loc[("2025Q2", "regular"), "only_here"] == 1, pf                                 # D only
    for f in mx.glob("*.csv"):
        assert "u0000" not in f.read_text(), f"pseudonyms must not reach outputs: {f}"
    print("12 mixing: ok (home communities incl. AskReddit rule, mixing matrix, assortativity, E-I, sample ties)")
    print("03 networks + 08 migration: ok (tiers, overlap, breadth, fractional co-participation weights, cohorts, "
          "origins, retention, feed signatures, concurrent, carried in, crossposts, no IDs in outputs)")

    r = subprocess.run(["Rscript", "-e", "cat(requireNamespace('igraph', quietly = TRUE))"], capture_output=True, text=True)
    if r.stdout.strip() != "TRUE":
        print("10 key actors: skipped (R package igraph not installed)")
        return
    rr = subprocess.run(["Rscript", "scripts/10_key_actors.R", "--config", str(cfg), "--forums", "antiai",
                         "--min-nodes", "2", "--top", "2"], cwd=REPO, capture_output=True, text=True)
    if rr.returncode:
        print(rr.stdout, rr.stderr)
        raise SystemExit("FAILED: 10_key_actors.R")
    ka = pd.read_csv(tmp / "work" / "networks" / "key_actors" / "antiai_2025Q2.csv").set_index("user")
    assert ka.bet.idxmax() == pn["C"] and ka.loc[pn["D"], "moderator"], ka                # C bridges D
    sm = pd.read_csv(out / "networks" / "key_actors_summary.csv")
    assert sm.lc_nodes.iloc[0] == 4 and sm.moderators.iloc[0] == 1, sm
    pr = pd.read_csv(out / "networks" / "key_actor_profiles.csv")
    assert "user" not in pr.columns and "u0000" not in pr.to_string()
    assert (out / "networks" / "figures" / "key_actors_antiai_2025Q2.png").exists()
    print("10 key actors: ok (largest component, betweenness broker, moderators, profiles without IDs, figure)")

    # 12 --split-politics: only partisan subreddits count as left or right
    sys.path.insert(0, str(REPO / "scripts"))
    m12 = importlib.import_module("12_mixing")
    assert m12.home_type("Politics: partisan", "Partisan (left)", True) == "Politics: left"
    assert m12.home_type("Politics: partisan", "Partisan (right)", True) == "Politics: right"
    for ct in ("Ideological / labor", "Ideological (left)", "Ideological (right)", "General political"):
        assert m12.home_type("Politics: ideological", ct, True) == "Politics: non-partisan", ct
    # D is also active in r/Conservative -> home "Politics: right"
    um("Conservative", [("D", "2025-04", 0, 4, 0, 0)])
    run("scripts/03_networks.py", "--config", cfg, "--subreddits", "antiai", "technology", "jobs", "AskReddit",
        "recruitinghell", "Conservative", "--thread-subs", "antiai", "--min-shared", "1")
    run("scripts/12_mixing.py", "--config", cfg, "--forums", "antiai", "--min-commenters", "2", "--min-cell", "1",
        "--split-politics")
    mp = out / "mixing_politics"
    mu = pd.read_parquet(tmp / "work" / "networks" / "mixing_politics" / "antiai_users.parquet")
    mu = mu[mu.quarter == "2025Q2"].set_index(mu[mu.quarter == "2025Q2"].user.map(names))
    assert mu.loc["D", "home"] == "Politics: right" and mu.loc["A", "home"] == "Tech", mu
    pa_ = pd.read_csv(mp / "politics_activity.csv")
    r_ = pa_[(pa_.quarter == "2025Q2") & (pa_.home == "Politics: right")].iloc[0]
    assert r_.users == 1 and abs(r_.forum_vs_politics_items - 5 / 9) < 1e-3, pa_          # 5 in r/antiai, 4 in r/Conservative
    assert (out / "mixing" / "assortativity.csv").exists()                                  # main run kept
    pp = pd.read_csv(mp / "political_profile.csv")
    r_ = pp[(pp.quarter == "2025Q2") & (pp.tier == "all") & (pp.home == "Politics: right")].iloc[0]
    assert r_["Partisan right only (share)"] == 1.0 and r_.users == 1, pp
    r_ = pp[(pp.quarter == "2025Q2") & (pp.tier == "all") & (pp.home == "Tech")].iloc[0]
    assert r_["No political subreddits (share)"] == 1.0, pp
    psub = pd.read_csv(mp / "political_subreddits.csv")
    r_ = psub[(psub.quarter == "2025Q2") & (psub.home == "Politics: right")].iloc[0]
    assert r_.subreddit == "Conservative" and r_.share == 1.0 and r_.partisan == "right", psub
    rr = subprocess.run(["Rscript", "scripts/13_mixing_figures.R", "--config", str(cfg), "--split-politics",
                         "--p4-forum", "antiai"], cwd=REPO, capture_output=True, text=True)
    if rr.returncode:
        print(rr.stdout, rr.stderr)
        raise SystemExit("FAILED: 13_mixing_figures.R --split-politics")
    for nm in ("P2_forum_vs_political_subs.png", "P4_political_profile_antiai.png", "P4b_political_subreddits_antiai.png"):
        assert list((out / "figures" / "mixing_politics").glob(f"*/{nm}")), (nm, rr.stdout, rr.stderr)
    rr = subprocess.run(["Rscript", "scripts/10_key_actors.R", "--config", str(cfg), "--forums", "antiai", "--min-nodes", "2",
                         "--top", "2"], cwd=REPO, capture_output=True, text=True)
    rr = subprocess.run(["Rscript", "scripts/10_key_actors.R", "--config", str(cfg), "--forums", "antiai", "--figures-only",
                         "--home-set", "politics", "--end", "2025-12"], cwd=REPO, capture_output=True, text=True)
    if rr.returncode:
        print(rr.stdout, rr.stderr)
        raise SystemExit("FAILED: 10_key_actors.R --home-set politics")
    print("12 --split-politics + 13: ok (partisan left/right and non-partisan homes, forum vs political subreddits, figures)")


def test_feed_and_emotion() -> None:
    """14 (newcomers and monthly networks around an event) and 16 (key actors and emotion) on a small archive."""
    import hashlib
    import hmac
    from datetime import datetime, timezone
    tmp = Path(tempfile.mkdtemp())
    derived, private = tmp / "derived", tmp / "private"
    private.mkdir()
    key = bytes(range(32))
    (private / "pseudonym_key.bin").write_bytes(key)
    cfg = tmp / "paths.yaml"
    cfg.write_text(f"derived_root: '{derived.as_posix()}'\nwork_root: '{(tmp / 'work').as_posix()}'\n"
                   f"outputs_root: '{(tmp / 'outputs').as_posix()}'\nprivate_root: '{private.as_posix()}'\n")
    ps = lambda n: "u" + hmac.new(key, n.encode(), hashlib.sha256).hexdigest()[:16]
    ts = lambda y, m, d, h=12: int(datetime(y, m, d, h, tzinfo=timezone.utc).timestamp())
    subs, coms = {2025: [], 2026: []}, {2025: [], 2026: []}
    n = [0]

    def thread(y, m, d, op, commenters, texts=None):
        n[0] += 1
        pid = f"p{n[0]}"
        subs[y].append({"id": pid, "author": op, "created_utc": ts(y, m, d), "link_flair_text": None,
                        "title": "post", "selftext": "", "num_comments": 0, "score": 1})
        prev = None
        for k, u in enumerate(commenters):
            cid = f"c{n[0]}_{k}"
            body = texts[k] if texts else "ok"
            parent = f"t1_{prev}" if (texts and k > 0 and texts[k].startswith("@")) else f"t3_{pid}"
            coms[y].append({"id": cid, "author": u, "created_utc": ts(y, m, d) + 60 * (k + 1), "link_id": f"t3_{pid}",
                            "parent_id": parent, "body": body, "score": 1})
            prev = cid
        return pid

    old = [f"old{i}" for i in range(6)]
    for y in (2025, 2026):
        for m in (8, 9, 10):
            for d in (3, 10, 17):
                thread(y, m, d, old[0], old[:4] if d != 17 else old[2:])
    for d in (5, 12, 19):                                   # November 2026: four newcomers arrive
        thread(2026, 11, d, old[0], old[:3] + [f"new{i}" for i in range(4)])
    thread(2025, 11, 5, old[0], old[:3])
    thread(2026, 12, 1, old[0], old[:2])                    # a partial last day: November is complete
    # 2026Q3 emotion threads: angry before the broker, calm after
    angry, calm = "This is terrible, I hate it, awful and disgusting!", "I see."
    for d in range(1, 13):
        thread(2026, 7, d, old[5], [old[2], old[3], old[4], "brk", old[1], "x1", "x2"],
               [angry, angry, angry, "Thanks, that is a fair point, I appreciate it.", calm, calm, "@ I see."])
    for y in (2025, 2026):
        for kind, rows in (("submissions", subs[y]), ("comments", coms[y])):
            dd = derived / "antiai" / kind / f"year={y}"
            dd.mkdir(parents=True, exist_ok=True)
            pq.write_table(pa.Table.from_pylist(rows), dd / "part-00000.parquet")
    # 02's user_month tables: everyone in r/antiai; old0 also very active in r/technology (home Tech); newcomers nowhere
    um_dir = tmp / "work" / "users" / "user_month"
    um_dir.mkdir(parents=True)
    sys.path.insert(0, str(REPO / "scripts"))
    months = [f"{y}-{m:02d}" for y in (2025, 2026) for m in range(5, 13)]
    def umt(users, n):
        return pd.DataFrame([{"user": ps(u), "subreddit": "x", "month": mo, "posts": 0, "comments": n, "ai_posts": 0,
                              "ai_comments": 0, "comments_in_ai_threads": 0, "mod_posts": 0, "mod_comments": 0}
                             for u in users for mo in months])
    umt(old, 3).to_parquet(um_dir / "antiai.parquet", index=False)
    umt(["old0"], 50).to_parquet(um_dir / "technology.parquet", index=False)

    run("scripts/14_feed_change.py", "--config", cfg, "--forums", "antiai", "--series-start", "2026-08-01",
        "--active", "1", "--min-shared", "1", "--min-cell", "1")
    out = tmp / "outputs" / "feed"
    mo = pd.read_csv(out / "monthly.csv").set_index("month")
    assert list(mo.index) == ["2025-08", "2025-09", "2025-10", "2025-11", "2026-07", "2026-08", "2026-09", "2026-10",
                              "2026-11"], mo                        # every month with data from June 2025
    ri = json.loads((out / "run_info.json").read_text())["forums"]["antiai"]
    assert ri["last_day_counted"] is False and ri["data_end"] == "2026-11-30", ri   # 1 Dec is cut off
    qu = pd.read_csv(out / "quarterly.csv").set_index("quarter")
    assert list(qu.index) == ["2025Q3", "2025Q4", "2026Q3"] and qu.loc["2025Q3", "new_users_share"] > 0, qu
    assert (tmp / "work" / "networks" / "feed" / "antiai_2026Q3_sample_nodes.csv.gz").exists()
    assert mo.loc["2026-11", "users"] == 7 and abs(mo.loc["2026-11", "new_users_share"] - 4 / 7) < 1e-3, mo
    assert mo.loc["2026-09", "new_users_share"] == 0, mo
    assert mo.loc["2026-08", "period"] == "before" and mo.loc["2026-09", "period"] == "First reports of For You tabs"
    assert mo.loc["2026-11", "period"] == "For You announced" and mo.loc["2025-10", "period"] == "a year earlier", mo
    assert abs(mo.loc["2026-11", "only_here_share"] - 6 / 7) < 1e-3, mo           # old0 is mostly in r/technology
    assert abs(mo.loc["2026-11", "mainly_here_share"] - 6 / 7) < 1e-3, mo
    dy = pd.read_csv(out / "daily.csv")
    t_ = dy[dy.series == "this year"].set_index("date")
    assert t_.loc["2026-11-05", "new_users"] == 4 and t_.loc["2026-11-12", "new_users"] == 0, t_
    assert t_.loc["2026-11-12", "items_by_joined_30d"] == 4 and "2026-12-01" not in t_.index, t_
    assert (dy.series == "a year earlier").any()
    cp = pd.read_csv(out / "composition.csv")
    nov = cp[cp.month == "2026-11"].set_index(["status", "home"]).users
    assert nov[("New this month", "No other activity in the sample")] == 4 and nov[("Earlier", "Tech")] == 1, nov
    ms = pd.read_csv(out / "mixing_status.csv")
    assert ((ms.month == "2026-11") & (ms.status_a == "New this month")).any(), ms
    nd = pd.read_csv(tmp / "work" / "networks" / "feed" / "antiai_2026-11_sample_nodes.csv.gz")
    assert len(nd) == 7 and set(nd.status) == {"New this month", "Earlier"}, nd
    for f in out.glob("*.csv"):
        assert "u" + "0" * 3 not in f.read_text() and "old0" not in f.read_text() and ps("old0") not in f.read_text()
    rr = subprocess.run(["Rscript", "scripts/15_feed_figures.R", "--config", str(cfg)], cwd=REPO, capture_output=True, text=True)
    if rr.returncode:
        print(rr.stdout, rr.stderr)
        raise SystemExit("FAILED: 15_feed_figures.R")
    fg = tmp / "outputs" / "figures" / "feed"
    for nm in ("Y1a_daily_newcomers.png", "Y1b_daily_users.png", "Y1c_daily_joined_30d.png", "Y2_monthly_table.csv",
               "Y4_quarterly_antiai.png", "Y4_monthly_antiai.png", "Y4c_sociogram_share_antiai.png",
               "Y5_home_composition.png"):
        assert list(fg.glob(f"*/{nm}")), (nm, rr.stdout, rr.stderr)
    print("14 feed change + 15: ok (complete months, daily newcomers, last year, status, homes, mixing, sample, "
          "no IDs, figures)")

    # 16: key actors for 2026Q3 (brk = lowest residual = broker; old1 = highest = central)
    ka = tmp / "work" / "networks" / "key_actors"
    ka.mkdir(parents=True)
    regs = ["brk", "old1", "old2", "old3", "old4", "old5", "x1", "x2", "old0", "y9"]
    pd.DataFrame({"user": [ps(u) for u in regs], "res": [-0.5, 0.5, 0.1, 0.0, 0.05, -0.1, 0.02, 0.01, 0.03, 0.0]}
                 ).to_csv(ka / "antiai_2026Q3.csv", index=False)
    r_ = subprocess.run([sys.executable, "-c", "import vaderSentiment"], capture_output=True)
    if r_.returncode:
        print("16 broker emotion: skipped (pip install vaderSentiment to test)")
        return
    run("scripts/16_broker_emotion.py", "--config", cfg, "--forums", "antiai", "--window", "2", "--min-cell", "1",
        "--min-thread", "3")
    be = tmp / "outputs" / "broker_emotion"
    ent = pd.read_csv(be / "entry_change.csv").set_index("group")
    assert ent.loc["Broker", "entries"] == 12 and ent.loc["Broker", "intensity_change"] < -0.5, ent
    own = pd.read_csv(be / "own_expression.csv").set_index("group")
    assert own.loc["Broker", "mean_valence"] > 0.5 and own.loc["Broker", "users"] == 1, own
    rp = pd.read_csv(be / "replies.csv").set_index("group")
    assert rp.loc["Other regulars", "replies"] >= 12, rp
    fb = tmp / "outputs" / "figures" / "broker_emotion"
    for nm in ("E1_own_valence.png", "E1b_own_shares.png", "E3_replies_valence.png", "E4_sociogram_valence.png",
               "E4b_sociogram_intensity.png", "E2_entry_change_table.csv"):
        assert list(fb.glob(f"*/{nm}")), nm
    et = pd.read_csv(next(fb.glob("*/E2_entry_change_table.csv"))).set_index("group")
    assert et.loc["Broker", "intensity_change_vs_others"] < -0.3, et        # calmer after brk than after others
    en = pd.read_csv(be / "emotion_network.csv").set_index("score")
    assert en.loc["valence", "users"] >= 5 and en.loc["valence", "chance_lo"] <= en.loc["valence", "chance_hi"], en
    sp_ = pd.read_csv(be / "neighbour_spread.csv")
    assert {"neighbour_spread", "neighbour_spread_lo", "neighbour_mean"} <= set(sp_.columns), sp_
    for f in be.glob("*.csv"):
        assert ps("brk") not in f.read_text() and "hate" not in f.read_text()
    print("16 broker emotion: ok (groups from residuals, entry change, own expression, replies, no IDs or text)")


def test_sample_allocation() -> None:
    """17: cell sizes known in advance; the allocation rule for two caps; quarters for the forums; no ids out."""
    tmp = Path(tempfile.mkdtemp())
    cfg = tmp / "paths.yaml"
    cfg.write_text(f"work_root: '{(tmp / 'work').as_posix()}'\noutputs_root: '{(tmp / 'outputs').as_posix()}'\n")
    (tmp / "work" / "ai_texts").mkdir(parents=True)
    words = "data center jobs artists chatgpt layoffs copyright grid workers prompt code email theft".split()
    rng = np.random.default_rng(5)

    def make(sub, kind, per_month):
        rows, k = [], 0
        for month, n in per_month.items():
            for _ in range(n):
                txt = " ".join(rng.choice(words, size=24)) + f" AI note {sub} {kind} {k}"    # unique, 25+ words
                rows.append(dict(id=f"{sub}{kind[0]}{k}", subreddit=sub, kind=kind, month=month, created_utc=0,
                                 score=1, link_id=None, parent_id=None, num_comments=None, ai=True,
                                 data_centre=False, in_ai_thread=True, terms="AI", text=txt))
                k += 1
        rows.append(dict(rows[-1], id=f"{sub}{kind[0]}bot", text="I am a bot, this action was performed automatically"))
        rows.append(dict(rows[-1], id=f"{sub}{kind[0]}short", text="AI ok"))
        pd.DataFrame(rows).to_parquet(tmp / "work" / "ai_texts" / f"{sub}_{kind}.parquet", index=False)

    make("jobs", "comments", {"2025-03": 3000, "2026-02": 150})        # big 2025 cell, small 2026 cell
    make("jobs", "submissions", {"2025-05": 600})                      # mid-sized cell
    make("antiai", "comments", {"2026-01": 1200, "2026-08": 90})       # a quarter forum: 2026Q1 and 2026Q3
    out = run("scripts/17_sample_allocation.py", "--config", cfg, "--design", "subreddit", "--subreddits", "jobs",
              "antiai", "--quarter-forums", "antiai")
    a = pd.read_csv(tmp / "outputs" / "sampling" / "allocation.csv")
    c = a.set_index(["subreddit", "kind", "cell"])
    assert c.loc[("jobs", "comments", "2025"), "N"] == 3000 and c.loc[("jobs", "comments", "2026 (Jan-Oct)"), "N"] == 150
    sys.path.insert(0, str(REPO / "scripts"))
    m17 = importlib.import_module("17_sample_allocation")
    assert m17.items_for(150, 400, 200) == 150 and m17.items_for(3000, 400, 200) == 354    # 400*3000/3399
    assert m17.items_for(300, 400, 200) == 200 and m17.items_for(600, 400, 200) == 241     # floor, then FPC
    assert m17.items_for(3000, 1000, 200) == 751 and m17.items_for(5000, 400, 1000) == 400  # T = min(take-all, cap)
    assert c.loc[("jobs", "comments", "2025"), "n_cap400"] == 354 and c.loc[("jobs", "comments", "2025"), "n_cap1000"] == 751
    assert c.loc[("jobs", "comments", "2026 (Jan-Oct)"), "whole_cap400"]                 # small cell taken whole
    assert c.loc[("jobs", "comments", "2026 (Jan-Oct)"), "moe_cap400"] == 0
    assert c.loc[("jobs", "posts", "2025"), "n_cap400"] == 241
    assert c.loc[("antiai", "comments", "2026Q1"), "cell_unit"] == "quarter"
    assert c.loc[("antiai", "comments", "2026Q3"), "small_cell"]
    w = c.loc[("jobs", "comments", "2025")]
    assert abs(w.weight_cap400 - 3000 / 354) < 1e-3 and 0.04 < w.moe_cap400 < 0.05, w
    sm = pd.read_csv(tmp / "outputs" / "sampling" / "allocation_summary.csv")
    tot = sm[(sm.cap == 400) & (sm.tier == "(all)")].iloc[0]
    assert sm[(sm.cap == 400) & (sm.group == "(tier total)")].N.iloc[0] == 3000 + 150 + 600 + 1200 + 90
    assert tot.n == 354 + 150 + 241 + math.ceil(400 * 1200 / 1599) + 90, tot
    info = json.loads((tmp / "outputs" / "sampling" / "run_info.json").read_text())
    assert info["population"]["bot_texts_dropped"] == 3 and info["population"]["short_dropped"] == 3, info["population"]         # one per file
    for f in (tmp / "outputs" / "sampling").iterdir():
        assert "jobsc1" not in f.read_text() and "AI note" not in f.read_text()           # no ids or text
    make("mentalhealth", "comments", {"2025-03": 50})
    run("scripts/17_sample_allocation.py", "--config", cfg, "--design", "subreddit", "--set", "all")
    a2 = pd.read_csv(tmp / "outputs" / "sampling" / "allocation.csv")
    assert set(a2.subreddit) == {"jobs", "antiai"}, set(a2.subreddit)                    # mental health left out
    assert json.loads((tmp / "outputs" / "sampling" / "run_info.json").read_text())["set"] == "all"
    # two tiers (the default): focal = study set + forums; category = every included subreddit by category x period
    make("artisthate", "comments", {"2025-06": 2000})                                  # AI communities, not focal
    make("cscareerquestions", "comments", {"2025-06": 500})                            # work and creative, not focal
    run("scripts/17_sample_allocation.py", "--config", cfg)
    a3 = pd.read_csv(tmp / "outputs" / "sampling" / "allocation.csv")
    foc, cat = a3[a3.tier == "focal"], a3[a3.tier == "category"].set_index(["group", "cell"])
    assert set(foc.subreddit) == {"jobs", "antiai"}, set(foc.subreddit)                  # only focal subreddits
    assert cat.loc[("AI communities", "2025"), "N"] == 2000                             # ArtistHate (antiai is focal)
    assert cat.loc[("Work and creative", "2025"), "N"] == 500                           # rest: cscareerquestions only
    assert cat.loc[("Work and creative", "2025"), "subreddits"] == 1                    # jobs is focal
    assert (cat.subreddit == "(rest of the category)").all()
    assert (cat.kind == "posts and comments").all()                                     # kinds together
    assert cat.loc[("Work and creative", "2025"), "n_cap400"] == m17.items_for(500, 1000, 200)  # category cap
    assert "Mental health" not in set(cat.index.get_level_values(0))
    run("scripts/17_sample_allocation.py", "--config", cfg, "--category-with-focal")      # the earlier draw
    cw = pd.read_csv(tmp / "outputs" / "sampling" / "allocation.csv").query("tier == 'category'").set_index(["group", "cell"])
    assert cw.loc[("Work and creative", "2025"), "N"] == 3000 + 600 + 500, cw
    run("scripts/17_sample_allocation.py", "--config", cfg)
    s3 = pd.read_csv(tmp / "outputs" / "sampling" / "allocation_summary.csv")
    g = s3[(s3.cap == 400) & (s3.tier == "(all)")].iloc[0]
    assert g.n == foc.n_cap400.sum() + cat.n_cap400.sum(), g
    # whole AI communities: r/antiai extracted whole by 05 counts its unmatched texts; r/jobs (not AI) does not
    (tmp / "work" / "ai_texts" / "antiai.json").write_text(json.dumps({"subreddit": "antiai", "scope": "whole"}))
    for sub, month, n in (("antiai", "2026-01", 100), ("jobs", "2025-03", 50)):
        f = tmp / "work" / "ai_texts" / f"{sub}_comments.parquet"
        d = pd.read_parquet(f)
        extra = [dict(d.iloc[0], id=f"{sub}x{i}", month=month, ai=False, terms=None,
                      text=" ".join(rng.choice(words, size=24)) + f" unmatched {i}") for i in range(n)]
        pd.concat([d, pd.DataFrame(extra)], ignore_index=True).to_parquet(f, index=False)
    for scope, n_antiai in (("whole", 1300), ("keywords", 1200)):
        run("scripts/17_sample_allocation.py", "--config", cfg, "--scope", scope)
        a4 = pd.read_csv(tmp / "outputs" / "sampling" / "allocation.csv")
        f4 = a4[a4.tier == "focal"].set_index(["subreddit", "kind", "cell"])
        assert f4.loc[("antiai", "comments", "2026Q1"), "N"] == n_antiai, (scope, f4)
        assert f4.loc[("jobs", "comments", "2025"), "N"] == 3000, (scope, f4)
        c4 = a4[a4.tier == "category"]
        assert "antiai" not in set(c4.subreddit) and c4.N.sum() == 2000 + 500, (scope, c4)   # rest, keywords only
    run("scripts/17_sample_allocation.py", "--config", cfg, "--keyword-only", "antiai")
    a5 = pd.read_csv(tmp / "outputs" / "sampling" / "allocation.csv").query("tier == 'focal'")
    assert a5.set_index(["subreddit", "kind", "cell"]).loc[("antiai", "comments", "2026Q1"), "N"] == 1200
    f = tmp / "work" / "ai_texts" / "antiai_comments.parquet"
    d = pd.read_parquet(f)
    early = [dict(d.iloc[0], id=f"antiaiearly{i}", month=m, ai=True, terms="AI",
                  text=" ".join(rng.choice(words, size=24)) + f" AI early {i}") for i, m in enumerate(["2022-08", "2024-08", "2025-02"])]
    pd.concat([d, pd.DataFrame(early)], ignore_index=True).to_parquet(f, index=False)
    run("scripts/17_sample_allocation.py", "--config", cfg)                              # test list: no start
    assert {"2022Q3", "2024Q3", "2025Q1"} <= set(pd.read_csv(tmp / "outputs" / "sampling" / "allocation.csv").query(
        "subreddit == 'antiai'").cell)
    run("scripts/17_sample_allocation.py", "--config", cfg, real_config=True)            # config: from 2025-03
    a6 = pd.read_csv(tmp / "outputs" / "sampling" / "allocation.csv").query("subreddit == 'antiai'")
    assert not {"2022Q3", "2024Q3", "2025Q1"} & set(a6.cell), set(a6.cell)
    i6 = json.loads((tmp / "outputs" / "sampling" / "run_info.json").read_text())
    assert i6["population"]["before_series_start"] == 3 and i6["series_starts"]["antiai"] == "2025-03", i6
    print("17 sample allocation: ok (cells, whole small cells, finite-population sizes, caps, quarters, weights, "
          "margins, no ids or text, --set all, two tiers, rest of category, whole AI communities, --scope, "
          "--keyword-only, series start)")


def test_figures_07() -> None:
    """07 on synthetic count tables with every subreddit and every issue in config/issues.csv: all figures made,
    every issue has a label and a theme in 07's ISSUES table (none falls to 'Other')."""
    import csv
    import shutil
    if not shutil.which("Rscript"):
        print("07 figures: skipped (no Rscript)")
        return
    tmp = Path(tempfile.mkdtemp())
    out = tmp / "outputs"
    (out / "ai_filter" / "latest").mkdir(parents=True)
    (out / "issue_counts" / "latest").mkdir(parents=True)
    rng = np.random.default_rng(9)
    subs = [r for r in csv.DictReader(open(REPO / "config" / "subreddits.csv", encoding="utf-8-sig")) if r["include"] == "yes"]
    issues = sorted({r["issue"] for r in csv.DictReader(open(REPO / "config" / "issues.csv", encoding="utf-8-sig"))
                     if r["include"].lower() == "yes"})
    months = pd.period_range("2021-11", "2026-10", freq="M").astype(str)
    mc, im = [], []
    for r in subs:
        for m in months:
            c = int(rng.integers(500, 5000)); p_ = c // 10; ai_c, ai_p = c // 10, p_ // 10
            mc.append(dict(subreddit=r["subreddit"], category=r["category"], community_type=r["community_type"], month=m,
                           submissions=p_, comments=c, ai_submissions=ai_p, ai_comments=ai_c,
                           ai_comments_outside_ai_threads=ai_c // 3, data_centre_submissions=1, data_centre_comments=3,
                           authors=c // 3, ai_authors=ai_c // 2, bot_comments=c // 50, bot_ai_comments=1, bot_ai_posts=0))
            im += [dict(subreddit=r["subreddit"], category=r["category"], month=m, issue="(all texts)", posts=ai_p, comments=ai_c),
                   dict(subreddit=r["subreddit"], category=r["category"], month=m, issue="(no category)", posts=ai_p // 2, comments=ai_c // 2)]
            im += [dict(subreddit=r["subreddit"], category=r["category"], month=m, issue=i, posts=0, comments=int(rng.integers(0, ai_c // 10 + 1)))
                   for i in issues]
    pd.DataFrame(mc).to_csv(out / "ai_filter" / "latest" / "monthly_counts.csv", index=False)
    pd.DataFrame(im).to_csv(out / "issue_counts" / "latest" / "issue_monthly.csv", index=False)
    cfg = tmp / "paths.yaml"
    cfg.write_text(f"outputs_root: '{out.as_posix()}'\n")
    r_ = subprocess.run(["Rscript", "scripts/07_figures.R", "--config", str(cfg)], cwd=REPO, capture_output=True, text=True)
    if r_.returncode and "there is no package" in r_.stderr:
        print("07 figures: skipped (R packages missing)")
        return
    assert r_.returncode == 0, r_.stderr[-2000:]
    assert "issues not in ISSUES" not in r_.stdout, "an issue in issues.csv has no label in 07's ISSUES table"
    latest = out / "figures" / "latest"
    for f in ("F7_issues_by_type", "F7c_issues_four_groups", "F7_issues_politics"):
        assert (latest / f"{f}.png").exists() and (latest / f"{f}_excl_ai_companies.png").exists(), f
    assert (latest / "F8a_issue_content_by_type.png").exists()
    hd = pd.read_csv(latest / "F7d_issues_heatmap_by_type_data.csv")
    assert set(hd.issue) == set(issues), set(hd.issue) ^ set(issues)
    d7 = pd.read_csv(latest / "F7c_issues_four_groups_data.csv")
    assert d7.issue.nunique() == 11 and "Other issues" in set(d7.issue), set(d7.issue)              # top 10 + other
    x7 = pd.read_csv(latest / "F7c_issues_four_groups_excl_ai_companies_data.csv")
    assert "AI companies and models" not in set(x7.issue), set(x7.issue)
    k = ["category", "period"]
    assert (x7.drop_duplicates(k).set_index(k).no_issue == d7.drop_duplicates(k).set_index(k).no_issue).all()   # same 'no issue'
    print("07 figures: ok (every figure made, F7 with and without AI companies; every issue labelled; top 10 + other)")


def test_political_drift() -> None:
    """18 on hand-made 03 tables: the within / entry / exit split worked by hand."""
    tmp = Path(tempfile.mkdtemp())
    cfg = tmp / "paths.yaml"
    cfg.write_text(f"work_root: '{(tmp / 'work').as_posix()}'\noutputs_root: '{(tmp / 'outputs').as_posix()}'\n")
    uq = tmp / "work" / "networks" / "user_quarter"
    uq.mkdir(parents=True)
    uid = {n: i + 1 for i, n in enumerate("ABCDEFG")}
    q1, q2 = (2022 - 1970) * 4, (2022 - 1970) * 4 + 1

    def table(sub, rows):
        pd.DataFrame([{"uid": np.uint64(uid[u]), "quarter": np.int32(q), "tier": t, "items": 3, "posts": 0,
                       "comments": 3, "mod_items": 0} for u, q, t in rows]).to_parquet(uq / f"{sub}.parquet", index=False)

    # r/technology: A B C D in Q1; A B stay, C D leave, E F join in Q2
    table("technology", [("A", q1, "regular"), ("B", q1, "occasional"), ("C", q1, "one-off"), ("D", q1, "one-off"),
                         ("A", q2, "regular"), ("B", q2, "occasional"), ("E", q2, "one-off"), ("F", q2, "one-off")])
    table("politics", [("A", q1, "regular"), ("B", q1, "one-off"), ("A", q2, "one-off"), ("C", q2, "one-off")])
    table("conservative", [("A", q1, "one-off")])
    table("askreddit", [("B", q1, "one-off"), ("G", q1, "one-off"), ("G", q2, "one-off")])   # the baseline
    mx = tmp / "work" / "networks" / "mixing"
    mx.mkdir(parents=True)
    pd.DataFrame({"user": [f"u{uid[u]:016x}" for u in "ABCDAB"], "quarter": ["2022Q1"] * 4 + ["2022Q2"] * 2,
                  "home": ["Politics", "Tech", "Tech", "Other", "Tech", "Tech"]}).to_parquet(mx / "technology_users.parquet")
    run("scripts/18_political_drift.py", "--config", cfg, "--forums", "technology", "AskReddit", "--from", "2022Q1",
        "--to", "2022Q2", "--min-users", "1", "--min-cell", "1")
    out = tmp / "outputs" / "political_drift" / "technology"
    e = pd.read_csv(out / "endpoints.csv").set_index(["measure", "population"])
    r = e.loc[("any_political", "all participants")]
    # share 2/4 -> 1/4; stayers A B: 1 -> 1/2 (within -1/2); leavers C D never political (exit +1/2 x 1/2 x 1... = +1/2);
    # joiners E F never political (entry 1/2 x (0 - 1/2) = -1/4)
    assert (r.stayers, r.leavers, r.joiners) == (2, 2, 2), r
    assert abs(r.within + 0.5) < 1e-6 and abs(r.exit - 0.5) < 1e-6 and abs(r.entry + 0.25) < 1e-6, r
    assert abs(r.within + r.entry + r.exit - r.change) < 1e-9 and abs(r.change + 0.25) < 1e-6, r
    r = e.loc[("partisan", "all participants")]
    assert abs(r.share_a - 0.25) < 1e-6 and r.share_b == 0 and abs(r.within + 0.5) < 1e-6, r     # A, in r/Conservative
    r = e.loc[("home_political", "all participants")]
    assert abs(r.share_a - 0.25) < 1e-6 and r.users_b == 2 and r.share_b == 0, r                 # 12 saw only A, B in Q2
    d = pd.read_csv(out / "decomposition.csv")
    d = d[(d.measure == "any_political") & (d.population == "all participants")].iloc[0]
    assert abs(d.cum_total + 0.25) < 1e-6 and abs(d.cum_within + d.cum_entry + d.cum_exit - d.cum_total) < 1e-6, d
    c = pd.read_csv(out / "cohorts.csv")
    c = c[(c.measure == "any_political") & (c.population == "all participants") & (c.quarter == "2022Q2")].set_index("cohort")
    assert c.loc["already active in 2022Q1", "share"] == 0.5 and c.loc["2022", "share"] == 0, c
    assert (out / "figure_any_political.png").exists() and (out / "figure_home_political.png").exists()
    cm = pd.read_csv(out.parent / "comparison.csv").set_index(["measure", "population", "quarter"])
    assert cm.loc[("any_political", "all participants", "2022Q1"), "r/AskReddit"] == 0.5, cm       # B political, G not
    assert cm.loc[("any_political", "all participants", "2022Q2"), "r/technology"] == 0.25, cm
    ea = pd.read_csv(out.parent / "askreddit" / "endpoints.csv")
    assert set(ea.measure) == {"any_political", "partisan"}, ea                                    # no 12 table
    assert (out.parent / "comparison.png").exists()
    for f in out.glob("*.csv"):
        assert "u0000" not in f.read_text(), f"pseudonyms must not reach outputs: {f}"
    print("18: ok (within / entry / exit split by hand, partisan and home measures, cohorts, AskReddit baseline)")


if __name__ == "__main__":
    main()
    test_networks()
    test_feed_and_emotion()
    test_sample_allocation()
    test_figures_07()
    test_political_drift()
    print("\nAll tests passed.")
