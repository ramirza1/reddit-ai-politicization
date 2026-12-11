"""Tests for scripts/09_topics.py on small fake data (no drive, no download: the 'tfidf' test backend).

    python tests/test_topics.py        from the repo folder

Adapted from reddit-ai-politicization tests/run_tests.py (the 09_topics.py block), with checks of the saved sample
that the LDA script reads.
"""
from __future__ import annotations

import json
import os
import subprocess
import sys
import tempfile
from pathlib import Path

import numpy as np
import pandas as pd

REPO = Path(__file__).resolve().parents[1]


def run(*args: str) -> str:
    r = subprocess.run([sys.executable, str(REPO / "scripts" / "09_topics.py"), *args], capture_output=True, text=True)
    if r.returncode:
        raise SystemExit(f"09_topics.py failed:\n{r.stdout[-3000:]}\n{r.stderr[-3000:]}")
    return r.stdout


def main() -> None:
    tmp = Path(os.environ.get("TOPICS_TEST_DIR") or tempfile.mkdtemp())   # set it to keep the outputs
    texts = tmp / "work" / "ai_texts"
    texts.mkdir(parents=True)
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
            unmatched = i % 7 == 3                                      # no keyword: kept only in r/antiai (whole)
            rows.append(dict(id=f"{sub}{i}", subreddit=sub, kind=kind, month=months[i % 4], created_utc=0, score=1,
                             link_id=None, parent_id=None, num_comments=None, ai=not unmatched, data_centre=False,
                             in_ai_thread=True, terms=None if unmatched else "AI",
                             text=(txt + f" note {i}") if i % 50 else "AI ok"))
        pd.DataFrame(rows).to_parquet(texts / f"{sub}_{kind}.parquet", index=False)
    (texts / "antiai.json").write_text(json.dumps({"scope": "whole"}))           # 05 extracted r/antiai whole
    cfg = tmp / "paths.yaml"
    cfg.write_text(f'work_root: "{(tmp / "work").as_posix()}"\n'
                   f'outputs_root: "{(tmp / "outputs").as_posix()}"\n')
    common = ["--config", str(cfg), "--subreddits", "antiai", "Conservative", "--quick"]

    # 1. The full run (as 09_topics.py) plus the saved sample
    run(*common, "--model", "tfidf")
    latest = tmp / "work" / "topics" / "latest" / "antiai_conservative"
    t = pd.read_csv(latest / "pooled" / "topics.csv")
    terms = " ".join(t.top_terms)
    assert " ai," not in f" {terms}," and "chatgpt" in terms, terms                   # "ai" dropped, names kept
    assert not {"using", "use", "felt", "feel", "better", "good"} & set(terms.replace(",", " ").split()), terms
    ex = pd.read_csv(latest / "pooled" / "examples.csv")
    assert not ex.text.str.contains("quoted parent|https").any()                      # quotes and links removed
    dt = pd.read_parquet(latest / "doc_topics.parquet")
    assert dt.words.min() >= 20                                                       # short texts dropped
    info = json.loads((latest / "run_info.json").read_text())
    assert info["counts"]["discovery_half"] < info["counts"]["after_subset"]          # measurement half held out
    assert info["counts"]["scope_by_subreddit"] == {"antiai": "whole", "Conservative": "keywords"}, info["counts"]
    assert not dt.ai.all() and set(dt.loc[~dt.ai, "subreddit"]) == {"antiai"}, dt     # whole AI community only
    print("09 topics: ok (labels, cleaning, min length, discovery half, whole AI communities)")

    # 2. The saved sample: the same documents the models used, three versions of each text, nothing shared
    s = pd.read_parquet(latest / "sample" / "sample_texts.parquet")
    assert set(s.id) == set(dt.id), "the sample is exactly the documents the models were fitted on"
    assert set(s.loc[s.in_pooled, "id"]) == set(dt.loc[dt.model == "pooled", "id"])
    assert (s.half == 0).all() and s.words.min() >= 20
    assert not s.text_clean.str.contains("quoted parent|https").any()
    assert (s.text_label == s.text_label.str.lower()).all()
    toks = set(" ".join(s.tokens).split())
    stop = set((latest / "sample" / "stopwords.txt").read_text().split())
    assert not toks & stop and {"ai", "using", "use", "felt", "feel"} <= stop, toks & stop
    assert min(map(len, toks)) >= 3 and "chatgpt" in toks and "layoff" in toks, sorted(toks)[:20]   # lemmatized
    sys.path.insert(0, str(REPO / "scripts"))
    m09 = __import__("09_topics")
    cv = m09.vectorizer(1).fit(s.text_clean)                                          # the BERTopic label vectorizer
    unigrams = {w for w in cv.get_feature_names_out() if " " not in w}
    assert unigrams == toks, (unigrams ^ toks)                                        # same words as the labels count
    assert not list((tmp / "outputs" / "topics").rglob("*.parquet"))                  # texts stay on the laptop
    assert (tmp / "outputs" / "topics" / "latest" / "antiai_conservative" / "sample" / "stopwords.txt").exists()
    print("09 sample: ok (same documents as the models, lemmatized tokens = the labels' unigrams, stopwords out, "
          "texts not shared)")

    # 3. --sample-only: the same draw, without embeddings or models
    run(*common, "--sample-only")
    ls = tmp / "work" / "topics" / "latest" / "antiai_conservative_sample"
    s2 = pd.read_parquet(ls / "sample" / "sample_texts.parquet")
    assert s2.sort_values("id").reset_index(drop=True).equals(s.sort_values("id").reset_index(drop=True)), \
        "same seed, same sample"
    assert not (ls / "pooled").exists() and not (ls / "doc_topics.parquet").exists()
    info2 = json.loads((ls / "run_info.json").read_text())
    assert info2["embedding_model"] is None
    print("09 --sample-only: ok (identical sample, no models)")
    print("All tests passed.")


if __name__ == "__main__":
    main()
