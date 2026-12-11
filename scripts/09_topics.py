"""Topics in the AI talk: embedding-based topic discovery on posts and comments about AI.

The version used for the COMM 5500 paper, brought back from COMM_5500_Project-Analysis scripts/02_topics.py
(commit cfa247e, 11 Dec 2026), where it had been adapted from this script. Compared with the earlier 09_topics.py:
  - the issue list is config/issues.csv (v3), through common.load_issues();
  - the drawn sample is saved for the LDA robustness check (sample/ in the run folder, below; read by 19_lda.R),
    and --sample-only stops there (no embeddings, so no sentence-transformers needed).

    python scripts/09_topics.py --sample-only                  # draw and save the sample only (for LDA)
    python scripts/09_topics.py --quick --model all-MiniLM-L6-v2   # small test (300 texts per cell, few k)
    python scripts/09_topics.py --model all-MiniLM-L6-v2 --mode pooled   # iterate fast: the 17 study subreddits, pooled
    python scripts/09_topics.py --set memo12 --mode pooled  # the 12 subreddits of the November runs (label pooled_memo12)
    python scripts/09_topics.py                             # final run with all-mpnet-base-v2 (about 5x slower on a CPU)
    python scripts/09_topics.py --subreddits antiai --mode per-subreddit   # one community
    python scripts/09_topics.py --subset no_issue           # only AI talk that mentions no dictionary issue
    python scripts/09_topics.py --k-pooled 12 --k-sub 8     # rerun with chosen k (embeddings are cached)
    python scripts/09_topics.py --periods years             # topics by year: cells and shares per calendar year
    python scripts/09_topics.py --scope keywords            # keyword matches only, in AI communities too (sensitivity)
    python scripts/09_topics.py --keyword-only accelerate   # r/accelerate back to its keyword matches

Discovery step of a discover-then-measure design (Egami et al. 2022): the topics found here become
a draft codebook (codebook_draft.csv) for the classifier that measures them later, on the other half
of the texts. Every text is put in one half or the other by a hash of its id; this script only ever
reads the discovery half, so the measurement half stays untouched.

Pipeline (the same architecture as BERTopic, Grootendorst 2022, and the COMM 5000 map_the_field.py):
  1. Texts: posts (title + body) and comments from the AI working set (05_ai_texts.py), Nov 2021 to
     Oct 2026. --scope whole (default): every post and comment of the AI communities (category
     "AI communities", where 05 was run with --whole-communities) and the keyword matches of every
     other subreddit; --scope keywords: keyword matches everywhere. Quoted lines, links and markup
     removed; at least --min-words words; exact duplicates (copypasta, bots) dropped. Each text is
     flagged ai (keyword match), has_issue (any issue in config/issues.csv) and general_only (matched
     only general AI terms such as "AI"). Sampled first, cleaned second: flags are read in batches,
     each cell is put in a random order (--seed), and texts are cleaned in that order until the cell
     has enough (about 4-5 s per million texts; the same draw as cleaning everything).
  2. Samples, drawn at random within each subreddit x period cell (--periods phases: before ChatGPT,
     Dec 2022-2024, 2025, Jan-Oct 2026; --periods years: before ChatGPT, Dec 2022-2023, 2024, 2025, 2026):
       per subreddit: up to --per-cell texts per period, one model per subreddit;
       pooled: up to --balanced texts per subreddit and period, one model across all of them, so
       r/ChatGPT's volume does not swamp r/Conservative's.
     Shares are reported within cells, where the random sample is representative.
  3. Embeddings: a local sentence-transformers model (default all-mpnet-base-v2; Reimers and
     Gurevych 2019). Nothing leaves the laptop. Cached, so reruns only redo steps 4-6.
  4. UMAP (McInnes et al. 2018) to 5 dimensions for clustering and 2 for plots.
  5. k-means for a sweep of k, scored on silhouette, topic coherence (NPMI of each topic's top
     words), topic diversity and stability across seeds; HDBSCAN as a check (it may leave texts
     unassigned, k-means never does).
  6. Labels: class-based TF-IDF (c-TF-IDF; see ctfidf() below). The word "AI" is a stopword, since
     every text is about AI; product and company names (ChatGPT, OpenAI, ...) are kept.

Output, one folder per run (never overwritten): <work_root>/topics/runs/<id>/ and latest/<label>/, copied to
<repo>/outputs/topics/ (OneDrive, outside Git) except the .parquet files, which stay on the laptop:
  sample/                         the texts drawn, for the LDA script (written before any modelling):
    sample_texts.parquet          id, subreddit, category, kind, month, period, flags, words, in_pooled,
                                  in_per_subreddit, text_clean (what the embeddings read), text_label (lower
                                  case, lemmatized: what the topic labels read) and tokens (text_label split
                                  into the words the labels count: stopwords and 1-2 letter words removed,
                                  space-separated). The LDA uses `tokens`, so both models see the same words
    stopwords.txt                 the stopword list used (after lemmatizing), one per line
    sample_info.json              settings, seed, periods, sample sizes
  pooled/ and sub_<name>/, each with
    k_sweep.csv, k_sweep.png      scores for each k; with several --k-pooled / --k-sub, one k<k>/ folder each
    topics.csv                    topic, size, top c-TF-IDF terms, closest other topic, blank label/description
    topic_terms_top25.csv         the 25 top words per topic, with weights
    wordclouds.png, wordclouds/   the 25 top words per topic as word clouds (all topics; one image per topic)
    shared_terms.csv/.png         words in the top 25 of three or more topics (stopword candidates, overlaps)
    topic_similarity.png          how close the topics are (cosine of topic centres): high = candidates to merge
    examples.csv                  the texts nearest each topic's centre (snippets) to read by hand
    shares.csv                    topic share by subreddit x period (and by has_issue, general_only)
    umap.png, shares.png          map of the texts; topic shares by subreddit (pooled) or period
  codebook_draft.csv              pooled topics with blank columns for the classifier codebook
  hdbscan_check.csv               clusters found, share unassigned, agreement with k-means
  doc_topics.parquet              id, subreddit, kind, month, period, flags, topic (laptop only)
  run_info.json                   settings, sample sizes, model, code version
"""
from __future__ import annotations

import argparse
import hashlib
import importlib.util
import html
import json
import re
import shutil
import subprocess
import sys
import time
import warnings
from datetime import datetime
from functools import lru_cache
from pathlib import Path

import numpy as np
import pandas as pd
import pyarrow as pa
import pyarrow.compute as pc
import pyarrow.parquet as pq
from tqdm import tqdm

from common import (BOT_TEXT_RE, CONFIG, REPO, load_bot_ids, load_dictionary, load_issues, load_paths,
                    load_subreddits, match, norm_sub, series_start, text_scope)

warnings.filterwarnings("ignore", category=UserWarning)
warnings.filterwarnings("ignore", category=FutureWarning)

# The 12 study subreddits of the November 2026 runs: AI communities, technology, work, the political left and right,
# two local
MEMO_SUBS = ["ChatGPT", "ClaudeAI", "antiai", "aiwars", "technology", "jobs", "LateStageCapitalism", "politics",
             "democrats", "Conservative", "Virginia", "wisconsin"]
# Added Dec 2026: a general-purpose forum (r/AskReddit), environment as a topic not yet covered (r/environment,
# r/climate), and a negatively valenced careers community (r/recruitinghell) to set against r/jobs, as r/antiai is set
# against r/technology: negative vs neutral issue communities. Whether each is negative is measured (each
# community's baseline tone), not assumed.
ADDED_SUBS = ["AskReddit", "environment", "climate", "recruitinghell",
              # added 4 Dec 2026: the pro-AI counterpart to r/antiai and the third forum of the networks paper
              # (from 2025-01, its series start in config/subreddits.csv; r/antiai from 2025-03)
              "accelerate"]
STUDY_SUBS = MEMO_SUBS + ADDED_SUBS
SUB_SETS = {"study": STUDY_SUBS, "memo12": MEMO_SUBS}
# Contrasts the added communities are for (used in docs and figures; shares are compared within each pair)
VALENCE_CONTRASTS = {"careers": ("jobs", "recruitinghell"), "tech": ("technology", "antiai"),
                     "environment": ("environment", "climate"), "ai_stance": ("antiai", "accelerate")}
K_MAX = 15            # above this the topics get too fine to read and name (the k sweep still reports any k given)
PERIOD_SETS = {
    # the first pass (advisor deck, 20 Nov): four phases
    "phases": [("before ChatGPT", "2021-11", "2022-11"), ("Dec 2022-2024", "2022-12", "2024-12"),
               ("2025", "2025-01", "2025-12"), ("2026 (Jan-Oct)", "2026-01", "2026-10")],
    # topics by year (advisor feedback, 23 Nov): the year before ChatGPT, then calendar years
    "years": [("before ChatGPT", "2021-11", "2022-11"), ("Dec 2022-2023", "2022-12", "2023-12"),
              ("2024", "2024-01", "2024-12"), ("2025", "2025-01", "2025-12"), ("2026 (Jan-Oct)", "2026-01", "2026-10")],
}
PERIODS = PERIOD_SETS["phases"]          # set from --periods in main()

# Stopwords for topic labels only: embeddings see the full cleaned text, where function words carry
# meaning. Labels use scikit-learn's English list, plus the Snowball list (quanteda's stopwords("english")),
# plus the groups below. Apostrophes are removed before matching, so "don't" is matched as "dont".
AI_WORDS = "ai ais a.i artificial intelligence llm llms".split()          # every text matched an AI term; names
                                                                  # (chatgpt, openai, ...) stay as topics
SNOWBALL = """
i me my myself we our ours ourselves you your yours yourself yourselves he him his himself she her hers herself
it its itself they them their theirs themselves what which who whom this that these those am is are was were be
been being have has had having do does did doing would should could ought im youre hes shes its were theyre ive
youve weve theyve id youd hed shed wed theyd ill youll hell shell well theyll isnt arent wasnt werent hasnt havent
hadnt doesnt dont didnt wont wouldnt shant shouldnt cant cannot couldnt mustnt lets thats whos whats heres theres
whens wheres whys hows a an the and but if or because as until while of at by for with about against between into
through during before after above below to from up down in out on off over under again further then once here
there when where why how all any both each few more most other some such no nor not only own same so than too very
will
""".split()
REDDIT_FILLER = """
lol lmao lmfao rofl haha tbh imo imho idk iirc afaik smh btw fyi tldr yeah yep yup nope nah yes okay ok oh um uh
gonna wanna gotta kinda sorta pretty really actually literally basically probably maybe honestly anyway guess
just like thing things stuff lot lots kind sort mean means think thought know knew say says said got get gets
getting going want wants way good sure make makes made let edit deleted removed people someone something
anything everything can now see put also even still much many one
use person need time year point look new try come give take tell day week month million billion thousand
using used better best good bad great worse help ask feel felt feeling seem start keep talk saying able different
https http www com org amp gt lt nbsp xb
""".split()
# Reddit's own furniture: words about the site rather than the topic
REDDIT_META = ("subreddit sub thread upvote downvote karma mod mods moderator op repost crosspost reddit post "
               "comment reply").split()
# Place names of the local subreddits: they mark the community, not the topic (they dominated pooled labels)
PLACE_WORDS = """
virginia nova northern wisconsin ohio columbus texas arizona phoenix georgia atlanta pennsylvania philadelphia
philly
""".split()
EXTRA_STOPWORDS = AI_WORDS + SNOWBALL + REDDIT_FILLER + REDDIT_META + PLACE_WORDS

SNIPPET = 400


# --------------------------------------------------------------------------- text

URL_RE = re.compile(r"https?://\S+|www\.\S+")
MDLINK_RE = re.compile(r"\[([^\]]*)\]\([^)]*\)")
QUOTE_RE = re.compile(r"(?m)^\s*(?:>|&gt;).*$")
USER_RE = re.compile(r"(?<![\w/])/?u/[A-Za-z0-9_-]+")          # u/name mentions: noise, and usernames stay out
ZW_RE = re.compile(r"&#x200[bB];|\u200b|&nbsp;")                # Reddit's invisible spacer characters
MARK_RE = re.compile(r"[*_~`#|^]+|\\")
SPACE_RE = re.compile(r"\s+")
# Boilerplate from bots and moderators: dropped as texts (they are not discussion)
BOT_RE = BOT_TEXT_RE                                              # shared with 01b_bot_texts.py
CLEAN_VERSION = "c2"                                              # change when clean() changes: new embeddings


def clean(text: str) -> str:
    """Reddit markdown to plain text: drop quoted lines (they repeat the parent), links, u/ mentions, markup."""
    t = QUOTE_RE.sub(" ", text or "")
    t = MDLINK_RE.sub(r"\1", t)
    t = URL_RE.sub(" ", t)
    t = ZW_RE.sub(" ", t)
    t = html.unescape(t)
    t = USER_RE.sub(" ", t)
    t = MARK_RE.sub(" ", t)
    return SPACE_RE.sub(" ", t).strip()


WORD_RE = re.compile(r"[a-z][a-z0-9\-]*")


@lru_cache(maxsize=200_000)
def lemma(word: str) -> str:
    """jobs -> job, using -> use, workers -> worker (simplemma, a dictionary lemmatizer; no download)."""
    try:
        import simplemma
    except ImportError:
        return word
    return simplemma.lemmatize(word, lang="en").lower()


@lru_cache(maxsize=1)
def stopwords() -> list[str]:
    """Stopwords are matched after lemmatizing, so each word's lemma is added too (felt -> feel, uses -> use)."""
    from sklearn.feature_extraction import text as sk_text
    words = set(sk_text.ENGLISH_STOP_WORDS) | set(EXTRA_STOPWORDS)
    return sorted(words | {lemma(w) for w in words if "." not in w})


def label_text(text: str) -> str:
    """For topic labels only: lower case, possessives and apostrophes removed ("don't" -> "dont"),
    then each word lemmatized, so job and jobs, use and using count as one word."""
    t = re.sub(r"['\u2019]s\b", "", text.lower())
    t = re.sub(r"['\u2019]", "", t)
    return WORD_RE.sub(lambda m: lemma(m.group()), t)


def period_of(month: pd.Series) -> pd.Series:
    out = pd.Series(pd.NA, index=month.index, dtype="object")
    for name, a, b in PERIODS:
        out[(month >= a) & (month <= b)] = name
    return out


def half(ids: pd.Series) -> np.ndarray:
    """0 = discovery half, 1 = measurement half: fixed by the id, so it never changes between runs."""
    return np.array([int(hashlib.md5(i.encode()).hexdigest()[:8], 16) % 2 for i in ids], dtype=np.int8)


def _texts(f: Path, cols: list[str], size: int = 200_000):
    pf = pq.ParquetFile(f)
    for b in pf.iter_batches(columns=[c for c in cols if c in pf.schema_arrow.names], batch_size=size):
        yield pa.Table.from_batches([b])


def _general_only_re(kind_of: dict) -> str:
    """Matches a '|'-joined terms string made only of general (or infrastructure) terms."""
    gen = [re.escape(t) for t, k in kind_of.items() if k in ("general", "infrastructure")]
    if not gen:
        return r"^$x"                                  # matches nothing
    alt = "(?:" + "|".join(sorted(gen, key=len, reverse=True)) + ")"
    return f"^{alt}(?:\\|{alt})*$"


def _period_array(month: np.ndarray) -> np.ndarray:
    out = np.full(len(month), None, dtype=object)
    for name, a, b in PERIODS:
        out[(month >= a) & (month <= b)] = name
    return out


def load_texts(texts_dir: Path, subs: list[dict], min_words: int, scope: str = "whole",
               keyword_only: set[str] | frozenset = frozenset(), per_cell: int = 2000, subset: str = "all",
               seed: int = 42, oversample: float = 3.0) -> tuple[pd.DataFrame, dict]:
    """The discovery-half texts to model: up to per_cell per subreddit x period, drawn at random, cleaned.

    Sample first, clean second, so only a few thousand texts per cell are ever cleaned (whole AI communities have
    millions). Step 1 reads id, month and flags in batches, with the filters that need no cleaning: the subreddit's
    scope (whole AI community or keyword matches), the window and series start, bot texts, at least min_words words
    before cleaning (cleaning only shortens), the --subset, and the discovery half. Step 2 puts each cell in a random
    order (fixed by the seed) and reads, cleans and checks the texts in that order, in rounds of oversample x
    per_cell, until per_cell are long enough after cleaning and unique (exact duplicates dropped), or the cell runs
    out. The result is the same as cleaning every text and drawing per_cell at random, without the cost."""
    import zlib
    d = load_dictionary()
    kind_of = {t.term: t.kind for t in d.alone + d.context_terms + d.separate}
    gen_re = _general_only_re(kind_of)
    issues_re = "|".join(f"(?:{p})" for p in load_issues(CONFIG / "issues.csv").values())
    bot_ids = load_bot_ids(texts_dir.parent)
    bot_arr = pa.array(sorted(bot_ids), type=pa.string()) if bot_ids else None
    lo, hi = PERIODS[0][1], PERIODS[-1][2]
    stats = dict(texts_read=0, ai_matches=0, outside_window=0, bot_boilerplate_dropped=0, too_short=0,
                 after_subset=0, discovery_half=0, cleaned=0, too_short_after_cleaning=0, duplicates=0)
    scopes, seen, out = {}, set(), []
    for row in tqdm(subs, desc="Loading texts", unit="subreddit"):
        sub, s = row["subreddit"], norm_sub(row["subreddit"])
        sc = text_scope(texts_dir, row, scope, set(keyword_only))
        scopes[sub] = sc
        first = max(lo, series_start(row) or lo)
        parts = []                                   # step 1: candidates, no text held
        for kind in ("submissions", "comments"):
            f = texts_dir / f"{s}_{kind}.parquet"
            if not f.exists():
                tqdm.write(f"  r/{sub} {kind}: no AI working set (run 05_ai_texts.py); skipping")
                continue
            for t in _texts(f, ["id", "month", "ai", "terms", "text"]):
                if sc == "keywords":
                    t = t.filter(pc.fill_null(t["ai"], False))
                stats["texts_read"] += len(t)
                stats["ai_matches"] += pc.sum(pc.fill_null(t["ai"], False)).as_py() or 0
                n0 = len(t)
                t = t.filter(pc.and_(pc.greater_equal(t["month"], first), pc.less_equal(t["month"], hi)))
                stats["outside_window"] += n0 - len(t)
                bot = pc.fill_null(pc.match_substring_regex(t["text"], BOT_RE.pattern), False)
                if bot_arr is not None:
                    bot = pc.or_(bot, pc.is_in(t["id"], value_set=bot_arr))
                n0 = len(t); t = t.filter(pc.invert(bot)); stats["bot_boilerplate_dropped"] += n0 - len(t)
                raw_words = pc.fill_null(pc.list_value_length(pc.utf8_split_whitespace(t["text"])), 0)
                n0 = len(t); t = t.filter(pc.greater_equal(raw_words, min_words)); stats["too_short"] += n0 - len(t)
                if len(t) == 0:
                    continue
                has_issue = match(t["text"].combine_chunks(), issues_re)
                general = match(pc.fill_null(t["terms"], "").combine_chunks(), gen_re)
                keep = np.ones(len(t), dtype=bool)
                if subset == "no_issue":
                    keep = ~has_issue
                elif subset == "general_only":
                    keep = general.copy()
                stats["after_subset"] += int(keep.sum())
                ids = t["id"].to_pylist()
                keep &= half(ids) == 0
                stats["discovery_half"] += int(keep.sum())
                if not keep.any():
                    continue
                idx = np.flatnonzero(keep)
                parts.append(pd.DataFrame({
                    "id": [ids[i] for i in idx], "month": t["month"].to_numpy(zero_copy_only=False)[idx],
                    "ai": pc.fill_null(t["ai"], False).to_numpy(zero_copy_only=False)[idx],
                    "has_issue": has_issue[idx], "general_only": general[idx], "kind": kind}))
        if not parts:
            continue
        cand = pd.concat(parts, ignore_index=True)
        cand["period"] = _period_array(cand["month"].to_numpy())
        rng = np.random.default_rng([seed, zlib.crc32(sub.encode())])       # same order whatever else is run
        cand = cand.assign(r=rng.random(len(cand))).sort_values(["period", "r"], kind="stable").drop(columns="r")
        cand["pos"] = cand.groupby("period").cumcount()
        need = {p: per_cell for p in cand["period"].unique()}
        step, got, rnd = max(int(per_cell * oversample), 200), [], 0
        while need:                                  # step 2: read, clean and check in random order, in rounds
            take = cand[cand["period"].isin(list(need)) & (cand["pos"] >= rnd * step) & (cand["pos"] < (rnd + 1) * step)]
            if take.empty:
                break
            texts = {}
            for kind, g in take.groupby("kind"):
                want = pa.array(g["id"].tolist(), type=pa.string())
                for t in _texts(texts_dir / f"{s}_{kind}.parquet", ["id", "text"]):
                    t = t.filter(pc.is_in(t["id"], value_set=want))
                    texts.update(zip(t["id"].to_pylist(), t["text"].to_pylist()))
            take = take.assign(clean=[clean(texts.get(i) or "") for i in take["id"]])
            stats["cleaned"] += len(take)
            take["words"] = take["clean"].str.split().str.len()
            ok = take["words"] >= min_words
            stats["too_short_after_cleaning"] += int((~ok).sum())
            take = take[ok]
            fresh = []
            for h_ in pd.util.hash_pandas_object(take["clean"], index=False).to_numpy():
                fresh.append(h_ not in seen)
                seen.add(h_)
            fresh = np.array(fresh, dtype=bool)
            stats["duplicates"] += int((~fresh).sum())
            take = take[fresh]
            for p_, g in take.groupby("period"):
                k = need.get(p_, 0)
                if k:
                    got.append(g.head(k))
                    need[p_] = k - min(k, len(g))
            need = {p_: k for p_, k in need.items() if k > 0}
            rnd += 1
        if got:
            g = pd.concat(got, ignore_index=True)
            g["subreddit"], g["category"], g["half"] = sub, row.get("category", ""), 0
            out.append(g.drop(columns="pos"))
    if not out:
        raise SystemExit("No texts found. Run 05_ai_texts.py first.")
    df = pd.concat(out, ignore_index=True)
    stats.update(drawn=len(df), scope_by_subreddit=scopes, subset=subset)
    return df.reset_index(drop=True), stats


def draw_samples(df: pd.DataFrame, per_cell: int, balanced: int, seed: int) -> tuple[pd.DataFrame, pd.DataFrame]:
    # shuffle once, then take the first n of each cell: a random sample within every cell
    disc = df[df["half"] == 0].sample(frac=1, random_state=seed)
    per_sub = disc.groupby(["subreddit", "period"]).head(per_cell)
    pooled = per_sub.groupby(["subreddit", "period"]).head(balanced)
    return per_sub.reset_index(drop=True), pooled.reset_index(drop=True)


# --------------------------------------------------------------------------- the sample, saved for LDA

def tokens(text_label: str, _analyzer=[]) -> str:
    """The words the topic labels count, for one text: the label vectorizer's own tokenizer and stopwords,
    unigrams only (the LDA's vocabulary). Space-separated."""
    if not _analyzer:
        from sklearn.feature_extraction.text import CountVectorizer
        cv = CountVectorizer(stop_words=stopwords(), lowercase=False, preprocessor=None,
                             token_pattern=vectorizer(2).token_pattern)
        _analyzer.append(cv.build_analyzer())
    return " ".join(_analyzer[0](text_label))


def save_sample(per_sub: pd.DataFrame, pooled: pd.DataFrame, dest: Path, info: dict) -> pd.DataFrame:
    """Write the drawn texts for the LDA robustness check, so it models exactly the same documents.

    One row per text in either sample (per-subreddit or pooled), flagged in_per_subreddit and in_pooled. Three
    versions of each text: text_clean (what the embeddings read), text_label (lower case, apostrophes and
    possessives removed, lemmatized: what the c-TF-IDF labels read), tokens (text_label as the label vectorizer
    tokenizes it, stopwords removed). Plus the stopword list and the settings."""
    dest.mkdir(parents=True, exist_ok=True)
    union = pd.concat([per_sub, pooled]).drop_duplicates("id").reset_index(drop=True)
    out = union[["id", "subreddit", "category", "kind", "month", "period", "half", "ai", "has_issue",
                 "general_only", "words"]].copy()
    out["in_per_subreddit"] = out["id"].isin(set(per_sub["id"]))
    out["in_pooled"] = out["id"].isin(set(pooled["id"]))
    out["text_clean"] = union["clean"].to_numpy()
    out["text_label"] = [label_text(t) for t in tqdm(union["clean"], desc="Lemmatizing", unit="text", leave=False)]
    out["tokens"] = [tokens(t) for t in out["text_label"]]
    out.to_parquet(dest / "sample_texts.parquet", index=False)
    (dest / "stopwords.txt").write_text("\n".join(stopwords()) + "\n", encoding="utf-8")
    (dest / "sample_info.json").write_text(json.dumps(
        {**info, "rows": len(out), "per_subreddit_rows": int(out["in_per_subreddit"].sum()),
         "pooled_rows": int(out["in_pooled"].sum()), "periods": PERIODS,
         "token_pattern": vectorizer(2).token_pattern, "clean_version": CLEAN_VERSION}, indent=2, default=str))
    return out


# --------------------------------------------------------------------------- embeddings

def embed(texts: pd.DataFrame, model_name: str, cache_dir: Path, batch: int, max_len: int = 256) -> np.ndarray:
    """Normalised embeddings for texts['id'], computed once per model and cached on the laptop."""
    cache_dir.mkdir(parents=True, exist_ok=True)
    slug = re.sub(r"[^A-Za-z0-9]+", "_", model_name) + f"_{CLEAN_VERSION}_len{max_len}"   # new cleaning or length, new cache
    ids_path, vec_path = cache_dir / f"{slug}_ids.parquet", cache_dir / f"{slug}.npy"
    have_ids, have = [], np.zeros((0, 0), dtype=np.float32)
    if ids_path.exists() and vec_path.exists():
        have_ids = pd.read_parquet(ids_path)["id"].tolist()
        have = np.load(vec_path)
    pos = {i: k for k, i in enumerate(have_ids)}
    todo = texts[~texts["id"].isin(pos)].drop_duplicates("id")
    if len(todo):
        print(f"  embedding {len(todo):,} new texts with {model_name} ({len(pos):,} cached)")
        t0 = time.time()
        new = _encode(todo["clean"].tolist(), model_name, batch, max_len)
        print(f"  ... {(time.time() - t0) / 60:.1f} min")
        have = new if not len(have) else np.vstack([have, new])
        have_ids = have_ids + todo["id"].tolist()
        pq.write_table(pa.table({"id": have_ids}), ids_path)
        np.save(vec_path, have)
        pos = {i: k for k, i in enumerate(have_ids)}
    return have[[pos[i] for i in texts["id"]]]


def _encode(texts: list[str], model_name: str, batch: int, max_len: int = 256) -> np.ndarray:
    if model_name == "tfidf":
        # Test and fallback backend: TF-IDF + SVD, no download. Not for the real analysis.
        from sklearn.decomposition import TruncatedSVD
        from sklearn.feature_extraction.text import TfidfVectorizer
        x = TfidfVectorizer(min_df=1, stop_words="english").fit_transform(texts)
        v = TruncatedSVD(n_components=min(50, x.shape[1] - 1, len(texts) - 1), random_state=0).fit_transform(x)
    else:
        from sentence_transformers import SentenceTransformer
        model = SentenceTransformer(model_name)
        model.max_seq_length = min(max_len, model.max_seq_length)   # longer texts are cut: much faster on CPU
        v = model.encode(texts, batch_size=batch, show_progress_bar=True, convert_to_numpy=True)
    v = v.astype(np.float32)
    n = np.linalg.norm(v, axis=1, keepdims=True)
    n[n == 0] = 1
    return v / n


# --------------------------------------------------------------------------- labels and scores

def vectorizer(min_df: int):
    from sklearn.feature_extraction import text as sk_text
    from sklearn.feature_extraction.text import CountVectorizer
    return CountVectorizer(ngram_range=(1, 2), min_df=min_df,
                           stop_words=stopwords(),
                           preprocessor=label_text,
                           # words of 3+ characters starting with a letter (no numbers, no 2-letter fragments)
                           token_pattern=r"(?u)\b(?=[a-z0-9\-]{3,}\b)[a-z][a-z0-9\-]*[a-z0-9]\b")


def ctfidf(counts, labels: np.ndarray, k: int) -> np.ndarray:
    """Class-based TF-IDF (Grootendorst 2022): treat each topic as one long document.

    For term t and topic c:   W(t, c) = tf(t, c) * log(1 + A / f(t))
      tf(t, c)  how often t occurs in topic c, divided by all words in topic c
      f(t)      how often t occurs across all topics
      A         the average number of words per topic
    A term scores high when it is frequent within a topic and rare across topics.
    """
    import scipy.sparse as sp
    onehot = sp.csr_matrix((np.ones(len(labels)), (labels, np.arange(len(labels)))), shape=(k, len(labels)))
    tc = np.asarray((onehot @ counts).todense(), dtype=float)          # topics x terms
    tf = tc / np.maximum(tc.sum(axis=1, keepdims=True), 1)
    A = tc.sum() / k
    f = np.maximum(tc.sum(axis=0), 1)
    return tf * np.log(1 + A / f)


def top_terms(w: np.ndarray, vocab: np.ndarray, n: int) -> list[list[str]]:
    out = []
    for row in w:
        picked, seen = [], set()
        for j in np.argsort(row)[::-1]:
            if row[j] <= 0 or len(picked) >= n:
                break
            term = vocab[j]
            if term in seen:            # a unigram already covered by a higher-ranked bigram
                continue
            picked.append(term)
            seen.update(term.split())
        out.append(picked)
    return out


def npmi(binary, vocab_index: dict, topics: list[list[str]], n: int = 10) -> float:
    """Mean normalised pointwise mutual information of each topic's top words (document co-occurrence
    within the sample; Bouma 2009, as used for topic coherence by Lau, Newman and Baldwin 2014)."""
    N = binary.shape[0]
    df_ = np.asarray(binary.sum(axis=0)).ravel()
    scores = []
    for words in topics:
        idx = [vocab_index[w] for w in words[:n] if w in vocab_index and " " not in w]
        for a in range(len(idx)):
            for b in range(a + 1, len(idx)):
                i, j = idx[a], idx[b]
                pij = binary[:, i].multiply(binary[:, j]).sum() / N
                if pij == 0:
                    scores.append(-1.0)
                    continue
                pi, pj = df_[i] / N, df_[j] / N
                scores.append(np.log(pij / (pi * pj)) / -np.log(pij))
    return float(np.mean(scores)) if scores else float("nan")


def diversity(topics: list[list[str]], n: int = 25) -> float:
    """Share of unique words among all topics' top-n words (Dieng, Ruiz and Blei 2020)."""
    words = [w for t in topics for w in t[:n]]
    return len(set(words)) / max(len(words), 1)


# --------------------------------------------------------------------------- one model

def fit(name: str, d: pd.DataFrame, X: np.ndarray, ks: list[int], k_finals: list[int], seed: int,
        out: Path, hdbscan: bool, group: str) -> tuple[pd.DataFrame, dict | None]:
    """k sweep, then full outputs for each k in k_finals (in out/ for one k, out/k<k>/ for several)."""
    import umap
    from sklearn.cluster import KMeans
    from sklearn.metrics import adjusted_rand_score, silhouette_score

    out.mkdir(parents=True, exist_ok=True)
    n = len(d)
    ks = sorted({k for k in ks if k < n // 10} | {k for k in k_finals if k < n // 10}) \
        or [max(2, min(min(k_finals), n // 10))]
    k_finals = list(dict.fromkeys(k if k in ks else min(ks, key=lambda j: abs(j - k)) for k in k_finals))
    tqdm.write(f"  [{name}] {n:,} texts: reducing dimensions (UMAP) ...")
    nn = min(15, n - 1)
    Z = umap.UMAP(n_neighbors=nn, n_components=5, min_dist=0.0, metric="cosine", random_state=seed).fit_transform(X)
    Z2 = umap.UMAP(n_neighbors=nn, n_components=2, min_dist=0.1, metric="cosine", random_state=seed).fit_transform(X)

    cv = vectorizer(min_df=max(2, min(5, n // 200)))
    counts = cv.fit_transform(d["clean"])
    vocab = cv.get_feature_names_out()
    uni = np.array([" " not in v for v in vocab])
    binary = (counts[:, uni] > 0).astype(np.int8).tocsc()
    vocab_index = {w: i for i, w in enumerate(vocab[uni])}
    sil_idx = np.random.default_rng(seed).choice(n, min(n, 10000), replace=False)

    rows, labels_at = [], {}
    for k in tqdm(ks, desc=f"  [{name}] k sweep", unit="k", leave=False):
        runs = [KMeans(n_clusters=k, n_init=10, random_state=seed + r).fit_predict(Z) for r in range(3)]
        lab = runs[0]
        labels_at[k] = lab
        tops = top_terms(ctfidf(counts, lab, k), vocab, 25)
        rows.append({"k": k, "silhouette": silhouette_score(Z[sil_idx], lab[sil_idx]),
                     "coherence_npmi": npmi(binary, vocab_index, tops),
                     "diversity": diversity(tops),
                     "stability_ari": np.mean([adjusted_rand_score(lab, r) for r in runs[1:]]),
                     "smallest_topic": int(np.bincount(lab).min()), "largest_topic": int(np.bincount(lab).max())})
        tqdm.write(f"    k={k:>3}  silhouette={rows[-1]['silhouette']:.3f}  npmi={rows[-1]['coherence_npmi']:.3f}  "
              f"diversity={rows[-1]['diversity']:.2f}  stability={rows[-1]['stability_ari']:.2f}")
    sweep = pd.DataFrame(rows)
    sweep.to_csv(out / "k_sweep.csv", index=False)
    _plot_sweep(sweep, k_finals, out / "k_sweep.png", name)

    for i, k_final in enumerate(k_finals):
        o = out if len(k_finals) == 1 else out / f"k{k_final}"
        o.mkdir(parents=True, exist_ok=True)
        dk = _outputs(name, d, X, Z, Z2, counts, vocab, labels_at[k_final], k_final, o, group)
        if i == 0:
            d_first = dk
        d_first[f"topic_k{k_final}"] = labels_at[k_final]

    info = None
    if hdbscan:
        from sklearn.cluster import HDBSCAN
        tqdm.write(f"  [{name}] HDBSCAN check ...")
        h = HDBSCAN(min_cluster_size=max(15, n // 200)).fit_predict(Z)
        keep = h >= 0
        info = {"model": name, "texts": n, "hdbscan_clusters": int(h.max() + 1), "unassigned_share": round(1 - keep.mean(), 3)}
        for k in k_finals:
            info[f"ari_with_kmeans_k{k}_on_assigned"] = (round(adjusted_rand_score(h[keep], labels_at[k][keep]), 3)
                                                         if keep.any() else None)
    return d_first.assign(model=name), info


def _outputs(name: str, d: pd.DataFrame, X: np.ndarray, Z: np.ndarray, Z2: np.ndarray, counts, vocab: np.ndarray,
             lab: np.ndarray, k_final: int, out: Path, group: str) -> pd.DataFrame:
    """Topics, terms, word clouds, examples and shares for one k."""
    n = len(d)
    w = ctfidf(counts, lab, k_final)
    tops25 = top_terms(w, vocab, 25)
    tops = [t[:15] for t in tops25]
    d = d.assign(topic=lab, x=Z2[:, 0], y=Z2[:, 1])
    sizes = np.bincount(lab, minlength=k_final)
    topics = pd.DataFrame({"topic": range(k_final), "size": sizes, "share": np.round(sizes / n, 4),
                           "top_terms": [", ".join(t) for t in tops], "label": "", "description": ""})
    # main subreddit and period for each topic, to help naming
    for col in ("subreddit", "period"):
        top = d.groupby("topic")[col].agg(lambda s: s.value_counts(normalize=True).head(2).round(2).to_dict())
        topics[f"main_{col}"] = topics["topic"].map(lambda t: "; ".join(f"{a} {b:.0%}" for a, b in top.get(t, {}).items()))
    # how close each topic is to the others (cosine similarity of topic centres in the embedding space)
    cent = np.vstack([X[lab == t].mean(axis=0) if (lab == t).any() else np.zeros(X.shape[1]) for t in range(k_final)])
    cent /= np.maximum(np.linalg.norm(cent, axis=1, keepdims=True), 1e-9)
    sim = cent @ cent.T
    np.fill_diagonal(sim, np.nan)
    topics["closest_topic"] = [f"{int(np.nanargmax(r))} ({np.nanmax(r):.2f})" for r in sim]
    topics.to_csv(out / "topics.csv", index=False, encoding="utf-8-sig")
    pd.DataFrame([{"topic": t, "rank": r, "term": term, "weight": round(float(w[t, list(vocab).index(term)]), 5)}
                  for t, terms in enumerate(tops25) for r, term in enumerate(terms, 1)]).to_csv(
        out / "topic_terms_top25.csv", index=False, encoding="utf-8-sig")
    shared = _shared_terms(tops25)
    shared.to_csv(out / "shared_terms.csv", index=False, encoding="utf-8-sig")
    _plot_wordclouds(w, vocab, tops25, out / "wordclouds.png", name)
    _plot_shared(shared, len(tops25), out / "shared_terms.png", name)
    _plot_similarity(sim, tops, out / "topic_similarity.png", name)

    # texts nearest each topic's centre in the clustering space
    ex = []
    for t in range(k_final):
        idx = np.flatnonzero(lab == t)
        if not len(idx):
            continue
        c = Z[idx].mean(axis=0)
        near = idx[np.argsort(((Z[idx] - c) ** 2).sum(axis=1))[:10]]
        for r, i in enumerate(near, 1):
            row = d.iloc[i]
            ex.append({"topic": t, "rank": r, "id": row["id"], "subreddit": row["subreddit"], "kind": row["kind"],
                       "month": row["month"], "has_issue": row["has_issue"], "general_only": row["general_only"],
                       "text": row["clean"][:SNIPPET] + ("..." if len(row["clean"]) > SNIPPET else "")})
    pd.DataFrame(ex).to_csv(out / "examples.csv", index=False, encoding="utf-8-sig")

    shares = []
    for flag in (None, "has_issue", "general_only"):
        keys = ["subreddit", "period"] + ([flag] if flag else [])
        g = d.groupby(keys + ["topic"]).size().rename("n").reset_index()
        g["share"] = (g["n"] / g.groupby(keys)["n"].transform("sum")).round(4)
        g["split"] = flag or "all"
        if flag:
            g = g.rename(columns={flag: "flag"})
        shares.append(g)
    shares = pd.concat(shares, ignore_index=True)
    shares.to_csv(out / "shares.csv", index=False)
    _plot_umap(d, tops, out / "umap.png", name)
    _plot_shares(d, topics, group, out / "shares.png", name)

    return d


def _shared_terms(tops25: list[list[str]], min_topics: int = 3) -> pd.DataFrame:
    """Words in the top 25 of several topics: candidates for stopwords, or signs that topics overlap."""
    where: dict[str, list[int]] = {}
    for t, terms in enumerate(tops25):
        for term in terms:
            where.setdefault(term, []).append(t)
    rows = [{"term": term, "n_topics": len(ts), "topics": ", ".join(map(str, ts))}
            for term, ts in where.items() if len(ts) >= min_topics]
    return pd.DataFrame(rows, columns=["term", "n_topics", "topics"]).sort_values(["n_topics", "term"], ascending=[False, True])


def _plot_wordclouds(w: np.ndarray, vocab: np.ndarray, tops25: list[list[str]], path: Path, name: str) -> None:
    import matplotlib
    matplotlib.use("Agg")
    import matplotlib.pyplot as plt
    try:
        from wordcloud import WordCloud
    except ImportError:
        tqdm.write("  (word clouds skipped: pip install wordcloud)")
        return
    idx = {v: i for i, v in enumerate(vocab)}
    k = len(tops25)
    cols = 4 if k > 9 else 3
    rows = int(np.ceil(k / cols))
    fig, axes = plt.subplots(rows, cols, figsize=(cols * 4.2, rows * 3.0))
    axes = np.array(axes).reshape(-1)
    for t, ax in enumerate(axes):
        ax.axis("off")
        if t >= k or not tops25[t]:
            continue
        freqs = {term: float(w[t, idx[term]]) for term in tops25[t]}
        wc = WordCloud(width=600, height=400, background_color="white", colormap="viridis",
                       prefer_horizontal=0.9, random_state=0).generate_from_frequencies(freqs)
        ax.imshow(wc, interpolation="bilinear")
        ax.set_title(f"Topic {t}", fontsize=10)
    fig.suptitle(f"{name}: top 25 words per topic (size = c-TF-IDF weight)", fontsize=12)
    fig.tight_layout()
    fig.savefig(path, dpi=200, bbox_inches="tight")
    plt.close(fig)
    # one image per topic, for reading closely or putting on a slide
    one = path.parent / "wordclouds"
    one.mkdir(exist_ok=True)
    for t in range(k):
        if not tops25[t]:
            continue
        freqs = {term: float(w[t, idx[term]]) for term in tops25[t]}
        WordCloud(width=1200, height=800, background_color="white", colormap="viridis", prefer_horizontal=0.9,
                  random_state=0).generate_from_frequencies(freqs).to_file(str(one / f"topic_{t:02d}.png"))


def _plot_shared(shared: pd.DataFrame, k: int, path: Path, name: str) -> None:
    import matplotlib
    matplotlib.use("Agg")
    import matplotlib.pyplot as plt
    if shared.empty:
        return
    terms = shared["term"].tolist()[:40]
    fig, ax = plt.subplots(figsize=(0.45 * k + 3, 0.28 * len(terms) + 1.5))
    for i, term in enumerate(terms):
        ts = [int(x) for x in shared.loc[shared["term"] == term, "topics"].iloc[0].split(", ")]
        ax.scatter(ts, [i] * len(ts), s=30, color="#2b6cb0")
    ax.set_yticks(range(len(terms)), terms, fontsize=8)
    ax.set_xticks(range(k))
    ax.set_xlim(-0.5, k - 0.5)
    ax.invert_yaxis()
    ax.set_xlabel("topic")
    ax.set_title(f"{name}: words in the top 25 of three or more topics", fontsize=10)
    ax.grid(alpha=0.25)
    fig.tight_layout()
    fig.savefig(path, dpi=200)
    plt.close(fig)


def _plot_similarity(sim: np.ndarray, tops: list[list[str]], path: Path, name: str) -> None:
    import matplotlib
    matplotlib.use("Agg")
    import matplotlib.pyplot as plt
    k = len(tops)
    labels = [f"{t}: {', '.join(tops[t][:3])}" for t in range(k)]
    fig, ax = plt.subplots(figsize=(0.5 * k + 5, 0.4 * k + 2))
    im = ax.imshow(np.nan_to_num(sim, nan=1.0), cmap="Blues", vmin=np.nanmin(sim), vmax=np.nanmax(sim))
    ax.set_yticks(range(k), labels, fontsize=7)
    ax.set_xticks(range(k), range(k), fontsize=7)
    for (i, j), v in np.ndenumerate(sim):
        if not np.isnan(v):
            ax.text(j, i, f"{v:.2f}", ha="center", va="center", fontsize=5.5,
                    color="white" if v > np.nanpercentile(sim, 85) else "black")
    fig.colorbar(im, ax=ax, fraction=0.03, label="cosine similarity of topic centres")
    ax.set_title(f"{name}: how similar the topics are (high = candidates to merge)", fontsize=10)
    fig.tight_layout()
    fig.savefig(path, dpi=200)
    plt.close(fig)


def _plot_sweep(s: pd.DataFrame, k_finals: list[int], path: Path, name: str) -> None:
    import matplotlib
    matplotlib.use("Agg")
    import matplotlib.pyplot as plt
    fig, axes = plt.subplots(1, 4, figsize=(15, 3.2))
    for ax, col, title in zip(axes, ["silhouette", "coherence_npmi", "diversity", "stability_ari"],
                              ["Silhouette (UMAP space)", "Coherence (NPMI)", "Diversity", "Stability (ARI across seeds)"]):
        ax.plot(s["k"], s[col], marker="o", color="#2b6cb0")
        for k_final in k_finals:
            ax.axvline(k_final, color="#c05621", linestyle=":", label=f"k = {k_final} (outputs written)")
        ax.set_xticks(s["k"].astype(int).tolist())                     # only the k values that were run
        ax.set_title(title, fontsize=10)
        ax.set_xlabel("k (number of topics)")
        ax.grid(alpha=0.3)
    axes[0].legend(fontsize=7)
    fig.suptitle(f"{name}: choosing k", fontsize=11)
    fig.tight_layout()
    fig.savefig(path, dpi=200)
    plt.close(fig)


def _plot_umap(d: pd.DataFrame, tops: list[list[str]], path: Path, name: str) -> None:
    import matplotlib
    matplotlib.use("Agg")
    import matplotlib.pyplot as plt
    from matplotlib.patheffects import withStroke
    fig, ax = plt.subplots(figsize=(12, 9))
    k = len(tops)
    cmap = plt.get_cmap("tab20")
    for t in range(k):
        m = d["topic"].to_numpy() == t
        ax.scatter(d["x"][m], d["y"][m], s=4, alpha=0.5, color=cmap(t % 20), edgecolors="none")
        if m.any():
            ax.text(d["x"][m].median(), d["y"][m].median(), f"{t}: {', '.join(tops[t][:2])}", fontsize=7,
                    ha="center", path_effects=[withStroke(linewidth=2.5, foreground="white")])
    ax.set_xticks([]); ax.set_yticks([])
    ax.set_title(f"{name}: AI-matched posts and comments, by topic (k = {k})", fontsize=11)
    fig.tight_layout()
    fig.savefig(path, dpi=200)
    plt.close(fig)


def _plot_shares(d: pd.DataFrame, topics: pd.DataFrame, group: str, path: Path, name: str) -> None:
    import matplotlib
    matplotlib.use("Agg")
    import matplotlib.pyplot as plt
    if group == "period":
        cols = [p for p, _, _ in PERIODS]
        g = d.groupby(["period", "topic"]).size().unstack(fill_value=0).reindex(cols).dropna(how="all")
    else:
        g = d.groupby(["subreddit", "topic"]).size().unstack(fill_value=0)
    share = g.div(g.sum(axis=1), axis=0).T
    labels = [f"{t}: {', '.join(topics.loc[t, 'top_terms'].split(', ')[:3])}" for t in share.index]
    fig, ax = plt.subplots(figsize=(1.1 * share.shape[1] + 5, 0.32 * share.shape[0] + 1.5))
    im = ax.imshow(share.to_numpy(), aspect="auto", cmap="Blues")
    ax.set_yticks(range(len(labels)), labels, fontsize=7)
    ax.set_xticks(range(share.shape[1]), share.columns, rotation=30, ha="right", fontsize=8)
    for (i, j), v in np.ndenumerate(share.to_numpy()):
        if v >= 0.01:
            ax.text(j, i, f"{v:.0%}", ha="center", va="center", fontsize=6, color="white" if v > 0.15 else "black")
    fig.colorbar(im, ax=ax, fraction=0.03, label="share of the column's texts")
    ax.set_title(f"{name}: topic shares by {group}", fontsize=10)
    fig.tight_layout()
    fig.savefig(path, dpi=200)
    plt.close(fig)


# --------------------------------------------------------------------------- main

def git_version() -> str:
    try:
        r = subprocess.run(["git", "-C", str(REPO), "describe", "--always", "--dirty"], capture_output=True, text=True, timeout=10)
        return r.stdout.strip() or "unknown"
    except (OSError, subprocess.SubprocessError):
        return "unknown"


def main() -> None:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--subreddits", nargs="+", help="default: --set")
    ap.add_argument("--set", choices=list(SUB_SETS), default="study",
                    help="study: the 17 study subreddits (default); memo12: the 12 of the November runs")
    ap.add_argument("--mode", choices=["both", "pooled", "per-subreddit"], default="both")
    ap.add_argument("--scope", choices=["whole", "keywords"], default="whole",
                    help="whole: every post and comment of the AI communities (where 05 extracted them whole), keyword "
                         "matches elsewhere; keywords: keyword matches everywhere (the November runs)")
    ap.add_argument("--keyword-only", nargs="*", default=[],
                    help="AI communities to keep at keyword matches under --scope whole (e.g. accelerate if its "
                         "science and space talk swamps it)")
    ap.add_argument("--subset", choices=["all", "no_issue", "general_only"], default="all",
                    help="no_issue: only AI matches mentioning no issue; general_only: only those matching general AI terms")
    ap.add_argument("--per-cell", type=int, default=2000, help="per-subreddit models: texts per subreddit x period")
    ap.add_argument("--balanced", type=int, default=1000, help="pooled model: texts per subreddit x period")
    ap.add_argument("--min-words", type=int, default=20)
    ap.add_argument("--model", default="all-mpnet-base-v2",
                    help="sentence-transformers model; all-MiniLM-L6-v2 is about 5x faster on a CPU (use it to iterate)")
    ap.add_argument("--max-len", type=int, default=256, help="tokens per text the embedding model reads (longer texts are cut)")
    ap.add_argument("--k-sweep", type=int, nargs="+", default=[6, 8, 10, 12, 15], help="pooled model: k values to score")
    ap.add_argument("--k-sub-sweep", type=int, nargs="+", default=[4, 6, 8, 10, 12, 15],
                    help="per-subreddit models: k values to score")
    ap.add_argument("--k-pooled", type=int, nargs="+", default=[10, 15],
                    help="pooled model: write full outputs for each of these k (one folder each)")
    ap.add_argument("--k-sub", type=int, nargs="+", default=[6, 10],
                    help="per-subreddit models: write full outputs for each of these k")
    ap.add_argument("--label", help="name of this run's folder in latest/ (default: from --mode and --subreddits)")
    ap.add_argument("--no-hdbscan", action="store_true")
    ap.add_argument("--batch", type=int, default=64)
    ap.add_argument("--quick", action="store_true", help="small test: 300 per cell, 150 pooled, short k sweeps")
    ap.add_argument("--periods", choices=list(PERIOD_SETS), default="phases",
                    help="cells for sampling and shares: phases (4, as in the first pass) or years (5: before ChatGPT, "
                         "Dec 2022-2023, 2024, 2025, 2026)")
    ap.add_argument("--seed", type=int, default=42)
    ap.add_argument("--sample-only", action="store_true",
                    help="draw and save the sample (sample/ in the run folder) and stop: no embeddings or models")
    ap.add_argument("--config")
    args = ap.parse_args()
    global PERIODS
    PERIODS = PERIOD_SETS[args.periods]
    if args.quick:
        args.per_cell, args.balanced = 300, 150
        args.k_sweep, args.k_sub_sweep, args.k_pooled, args.k_sub = [8, 12], [4, 6], [12], [6]
    too_big = [k for k in args.k_pooled + args.k_sub if k > K_MAX]
    if too_big:
        print(f"Note: k above {K_MAX} ({too_big}) gives topics too fine to name; outputs are written anyway.")
    missing = [m for m in ("simplemma", "wordcloud") if importlib.util.find_spec(m) is None]
    if args.sample_only:                         # the sample needs the lemmatizer, not the word clouds
        missing = [m for m in missing if m != "wordcloud"]
    if missing:
        sys.exit(f"Missing {', '.join(missing)}: without them words are not lemmatized (using/used stay apart from "
                 f"use) and there are no word clouds. Run: pip install {' '.join(missing)}")
    if args.label:
        label = args.label
    elif args.subreddits is None:
        label = {"both": "all", "pooled": "pooled", "per-subreddit": "per_subreddit"}[args.mode]
        label += "" if args.set == "study" else f"_{args.set}"
    else:
        names = [norm_sub(x) for x in args.subreddits]
        label = "_".join(names) if len(names) <= 3 else f"{len(names)}_subreddits"
        label = label if args.mode == "both" else f"{label}_{args.mode.replace('-', '_')}"
    if args.subset != "all":
        label += f"_{args.subset}"
    if args.periods != "phases" and not args.label:
        label += f"_{args.periods}"
    if args.sample_only and not args.label:
        label += "_sample"
    if args.scope == "keywords" and not args.label:
        label += "_keywords"
    elif args.keyword_only and not args.label:
        label += "_kw_" + "_".join(norm_sub(x) for x in args.keyword_only)

    started = datetime.now()
    cfg = load_paths(args.config)
    work = cfg["work_root"]                      # the working folder: AI working set (ai_texts/), bots/, and outputs
    args.subreddits = args.subreddits or SUB_SETS[args.set]
    subs = load_subreddits(only=args.subreddits)
    print(f"Loading AI texts for {len(subs)} subreddits ...")
    df, stats = load_texts(work / "ai_texts", subs, args.min_words, args.scope, {norm_sub(x) for x in args.keyword_only},
                           args.per_cell, args.subset, args.seed)
    whole = [k for k, v in stats["scope_by_subreddit"].items() if v == "whole"]
    print(f"  whole community: {', '.join('r/' + x for x in whole) if whole else 'none'}; keyword matches: the rest"
          + ("" if whole or args.scope == "keywords" else
             " (run 05_ai_texts.py --whole-communities for the AI communities' whole content)"))
    per_sub, pooled = draw_samples(df, args.per_cell, args.balanced, args.seed)
    for d_ in (per_sub, pooled):
        for c in ("subreddit", "category", "kind"):
            d_[c] = d_[c].astype(str)
    stats.update(per_subreddit_sample=len(per_sub), pooled_sample=len(pooled))
    cells = per_sub.groupby(["subreddit", "period"]).size().unstack(fill_value=0)
    print(f"  {stats['texts_read']:,} texts read ({stats['ai_matches']:,} keyword matches); {stats['after_subset']:,} "
          f"eligible in subset '{args.subset}', discovery half {stats['discovery_half']:,}; "
          f"{stats['cleaned']:,} drawn and cleaned, {stats['drawn']:,} kept")
    print("  texts per subreddit and period (per-subreddit samples):")
    print(cells.reindex(columns=[p for p, _, _ in PERIODS], fill_value=0).to_string())

    root = work / "topics"
    run_id = started.strftime("%Y%m%d_%H%M%S")
    run_dir, n = root / "runs" / f"{run_id}_{label}", 2
    while run_dir.exists():
        run_dir, n = root / "runs" / f"{run_id}_{label}_{n}", n + 1
    run_dir.mkdir(parents=True)

    # The drawn sample, saved before any modelling so the LDA script reads exactly the same documents
    save_sample(per_sub, pooled, run_dir / "sample", {
        "label": label, "run_id": run_dir.name, "seed": args.seed, "scope": args.scope, "subset": args.subset,
        "per_cell": args.per_cell, "balanced": args.balanced, "min_words": args.min_words,
        "subreddits": args.subreddits, "keyword_only": args.keyword_only, "code_version": git_version(),
        "counts": stats})
    print(f"  sample saved: {len(pd.concat([per_sub, pooled]).drop_duplicates('id')):,} texts -> {run_dir / 'sample'}")

    if not args.sample_only:
        union = pd.concat([per_sub, pooled]).drop_duplicates("id")
        vecs = embed(union, args.model, root / "embeddings", args.batch, args.max_len)
        vec_of = dict(zip(union["id"], range(len(union))))

        assigned, checks = [], []
        if args.mode in ("both", "pooled"):
            X = vecs[[vec_of[i] for i in pooled["id"]]]
            a, c = fit("pooled", pooled.reset_index(drop=True), X, args.k_sweep, args.k_pooled, args.seed,
                       run_dir / "pooled", not args.no_hdbscan, "subreddit")
            assigned.append(a); checks.append(c)
            first = run_dir / "pooled" if len(args.k_pooled) == 1 else run_dir / "pooled" / f"k{args.k_pooled[0]}"
            t = pd.read_csv(first / "topics.csv")
            t.assign(include_when="", exclude_when="", maps_to_issue="", keep_for_classifier="", notes="").to_csv(
                run_dir / "codebook_draft.csv", index=False, encoding="utf-8-sig")
        if args.mode in ("both", "per-subreddit"):
            for sub in tqdm(per_sub["subreddit"].unique(), desc="Per-subreddit models", unit="model"):
                d = per_sub[per_sub["subreddit"] == sub].reset_index(drop=True)
                if len(d) < 200:
                    tqdm.write(f"  [r/{sub}] only {len(d)} texts; skipping")
                    continue
                X = vecs[[vec_of[i] for i in d["id"]]]
                a, c = fit(f"r/{sub}", d, X, args.k_sub_sweep, args.k_sub, args.seed,
                           run_dir / f"sub_{norm_sub(sub)}", not args.no_hdbscan, "period")
                assigned.append(a); checks.append(c)
        if any(checks):
            pd.DataFrame([c for c in checks if c]).to_csv(run_dir / "hdbscan_check.csv", index=False)
        docs = pd.concat(assigned)
        topic_cols = sorted([c for c in docs.columns if c.startswith("topic_k")], key=lambda c: int(c[7:]))
        docs[["model", "id", "subreddit", "category", "kind", "month", "period", "ai", "has_issue", "general_only", "words",
              "topic", *topic_cols, "x", "y"]].to_parquet(run_dir / "doc_topics.parquet", index=False)
    (run_dir / "run_info.json").write_text(json.dumps({
        "run_id": run_dir.name, "label": label, "started": started.isoformat(timespec="seconds"),
        "finished": datetime.now().isoformat(timespec="seconds"), "command": sys.argv,
        "code_version": git_version(), "embedding_model": None if args.sample_only else args.model, "settings": vars(args),
        "periods": PERIODS, "valence_contrasts": VALENCE_CONTRASTS, "stopwords_added": EXTRA_STOPWORDS, "stopwords_used": stopwords(), "counts": stats,
        "cells": {f"{s}|{p}": int(v) for (s, p), v in per_sub.groupby(["subreddit", "period"]).size().items()},
    }, indent=2, default=str))

    shared = cfg.get("outputs_root", REPO / "outputs") / "topics"
    # latest/<label>/: each kind of run keeps its own latest copy (pooled and r/antiai no longer overwrite each other)
    for latest in (root / "latest", shared / "latest"):
        if (latest / "run_info.json").exists():                        # old layout: one run straight in latest/
            shutil.rmtree(latest, ignore_errors=True)
    for dest, local in ((root / "latest" / label, True), (shared / "runs" / run_dir.name, False),
                        (shared / "latest" / label, False)):
        if dest.exists() and dest.parent.name == "latest":
            shutil.rmtree(dest, ignore_errors=True)
        shutil.copytree(run_dir, dest, dirs_exist_ok=True, ignore=None if local else shutil.ignore_patterns("*.parquet"))
    if args.sample_only:
        print(f"\nSample only, done in {(datetime.now() - started).seconds / 60:.1f} min -> {run_dir / 'sample'}\n"
              f"Copied to {root / 'latest' / label} (the parquet stays on the laptop). Next: the LDA script.")
        return
    first = "pooled" if args.mode != "per-subreddit" else f"sub_{norm_sub(per_sub['subreddit'].iloc[0])}"
    print(f"\nDone in {(datetime.now() - started).seconds / 60:.1f} min -> {run_dir}\n"
          f"Copied to {root / 'latest' / label} and {shared / 'latest' / label} (without the parquet files).\n"
          f"Start with {first}/k_sweep.png, then the topics.csv, wordclouds.png and examples.csv for each k.")


if __name__ == "__main__":
    main()
