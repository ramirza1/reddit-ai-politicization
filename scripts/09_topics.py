"""Topics in the AI talk: embedding-based topic discovery on AI-matched posts and comments.

    python scripts/09_topics.py --quick                     # small test: 300 texts per cell, few k
    python scripts/09_topics.py                             # the 9 memo subreddits, pooled + per subreddit
    python scripts/09_topics.py --subset no_issue           # only AI talk that mentions no dictionary issue
    python scripts/09_topics.py --k-pooled 30 --k-sub 12    # rerun with chosen k (embeddings are cached)

Discovery step of a discover-then-measure design (Egami et al. 2022): the topics found here become
a draft codebook (codebook_draft.csv) for the classifier that measures them later, on the other half
of the texts. Every text is put in one half or the other by a hash of its id; this script only ever
reads the discovery half, so the measurement half stays untouched.

Pipeline (the same architecture as BERTopic, Grootendorst 2022, and the COMM 5000 map_the_field.py):
  1. Texts: AI-matched posts (title + body) and comments from the AI working set (05_ai_texts.py),
     Nov 2021 to Oct 2026. Quoted lines, links and markup removed; at least --min-words words; exact
     duplicates (copypasta, bots) dropped. Each text is flagged has_issue (any issue in
     config/issues.csv) and general_only (matched only general AI terms such as "AI").
  2. Samples, drawn at random within each subreddit x period cell (periods: before ChatGPT,
     Dec 2022-2024, 2025, Jan-Oct 2026):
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
     every text matched an AI term; product and company names (ChatGPT, OpenAI, ...) are kept.

Output, one folder per run (never overwritten): <work_root>/topics/runs/<id>/ and latest/, copied to
<repo>/outputs/topics/ (OneDrive, outside Git) except doc_topics.parquet, which stays on the laptop:
  pooled/ and sub_<name>/, each with
    k_sweep.csv, k_sweep.png      scores for each k (choose k, then rerun with --k-pooled / --k-sub)
    topics.csv                    topic, size, top c-TF-IDF terms, blank label/description to fill in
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
import html
import json
import re
import shutil
import subprocess
import sys
import time
import warnings
from datetime import datetime
from pathlib import Path

import numpy as np
import pandas as pd
import pyarrow as pa
import pyarrow.parquet as pq
from tqdm import tqdm

from common import CONFIG, REPO, load_dictionary, load_paths, load_subreddits, match, norm_sub

warnings.filterwarnings("ignore", category=UserWarning)
warnings.filterwarnings("ignore", category=FutureWarning)
sys.path.insert(0, str(Path(__file__).parent))
_issues = __import__("06_issue_counts")          # reuse the issue list loader

MEMO_SUBS = ["antiai", "ChatGPT", "technology", "politics", "jobs", "Conservative", "democrats",
             "Virginia", "wisconsin"]
PERIODS = [("before ChatGPT", "2021-11", "2022-11"), ("Dec 2022-2024", "2022-12", "2024-12"),
           ("2025", "2025-01", "2025-12"), ("2026 (Jan-Oct)", "2026-01", "2026-10")]

# Stopwords for topic labels only: embeddings see the full cleaned text, where function words carry
# meaning. Labels use scikit-learn's English list, plus the Snowball list (quanteda's stopwords("english")),
# plus the groups below. Apostrophes are removed before matching, so "don't" is matched as "dont".
AI_WORDS = "ai ais a.i artificial intelligence".split()          # every text matched an AI term; names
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
https http www com org amp gt lt nbsp xb
""".split()
EXTRA_STOPWORDS = AI_WORDS + SNOWBALL + REDDIT_FILLER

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
BOT_RE = re.compile(r"(?i)\bI am a bot\b|this action was performed automatically|beep boop|"
                    r"contact the moderators of this subreddit|\bthis is an automated\b")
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


def label_text(text: str) -> str:
    """For topic labels only: lower case, possessives and apostrophes removed ("don't" -> "dont")."""
    t = re.sub(r"['\u2019]s\b", "", text.lower())
    return re.sub(r"['\u2019]", "", t)


def period_of(month: pd.Series) -> pd.Series:
    out = pd.Series(pd.NA, index=month.index, dtype="object")
    for name, a, b in PERIODS:
        out[(month >= a) & (month <= b)] = name
    return out


def half(ids: pd.Series) -> np.ndarray:
    """0 = discovery half, 1 = measurement half: fixed by the id, so it never changes between runs."""
    return np.array([int(hashlib.md5(i.encode()).hexdigest()[:8], 16) % 2 for i in ids], dtype=np.int8)


def load_texts(texts_dir: Path, subs: list[dict], min_words: int) -> tuple[pd.DataFrame, dict]:
    d = load_dictionary()
    kind_of = {t.term: t.kind for t in d.alone + d.context_terms + d.separate}
    issues_re = "|".join(f"(?:{p})" for p in _issues.load_issues(CONFIG / "issues.csv").values())
    frames, stats = [], {}
    for row in tqdm(subs, desc="Loading texts", unit="subreddit"):
        sub, s = row["subreddit"], norm_sub(row["subreddit"])
        for kind in ("submissions", "comments"):
            f = texts_dir / f"{s}_{kind}.parquet"
            if not f.exists():
                tqdm.write(f"  r/{sub} {kind}: no AI working set (run 05_ai_texts.py); skipping")
                continue
            t = pq.read_table(f, columns=["id", "month", "ai", "terms", "text"])
            t = t.filter(t["ai"])
            has_issue = match(t["text"].combine_chunks(), issues_re)
            df = t.to_pandas()
            df["has_issue"] = has_issue
            df["subreddit"], df["category"], df["kind"] = sub, row.get("category", ""), kind
            frames.append(df)
    if not frames:
        raise SystemExit("No texts found. Run 05_ai_texts.py first.")
    df = pd.concat(frames, ignore_index=True)
    n0 = len(df)
    df["period"] = period_of(df["month"])
    df = df[df["period"].notna()].copy()
    df["general_only"] = df["terms"].fillna("").map(
        lambda s: bool(s) and all(kind_of.get(x, "") in ("general", "infrastructure") for x in s.split("|")))
    bot = df["text"].fillna("").str.contains(BOT_RE)
    df = df[~bot].copy()
    df["clean"] = df["text"].map(clean)
    df["words"] = df["clean"].str.split().str.len()
    df = df[df["words"] >= min_words]
    n1 = len(df)
    df = df.drop_duplicates("clean")
    stats.update(ai_matches=n0, bot_boilerplate_dropped=int(bot.sum()), in_period_and_long_enough=n1,
                 after_dedup=len(df))
    df["half"] = half(df["id"])
    return df.drop(columns=["text", "terms", "ai"]).reset_index(drop=True), stats


def draw_samples(df: pd.DataFrame, per_cell: int, balanced: int, seed: int) -> tuple[pd.DataFrame, pd.DataFrame]:
    # shuffle once, then take the first n of each cell: a random sample within every cell
    disc = df[df["half"] == 0].sample(frac=1, random_state=seed)
    per_sub = disc.groupby(["subreddit", "period"]).head(per_cell)
    pooled = per_sub.groupby(["subreddit", "period"]).head(balanced)
    return per_sub.reset_index(drop=True), pooled.reset_index(drop=True)


# --------------------------------------------------------------------------- embeddings

def embed(texts: pd.DataFrame, model_name: str, cache_dir: Path, batch: int) -> np.ndarray:
    """Normalised embeddings for texts['id'], computed once per model and cached on the laptop."""
    cache_dir.mkdir(parents=True, exist_ok=True)
    slug = re.sub(r"[^A-Za-z0-9]+", "_", model_name) + "_" + CLEAN_VERSION   # new cleaning, new cache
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
        new = _encode(todo["clean"].tolist(), model_name, batch)
        print(f"  ... {(time.time() - t0) / 60:.1f} min")
        have = new if not len(have) else np.vstack([have, new])
        have_ids = have_ids + todo["id"].tolist()
        pq.write_table(pa.table({"id": have_ids}), ids_path)
        np.save(vec_path, have)
        pos = {i: k for k, i in enumerate(have_ids)}
    return have[[pos[i] for i in texts["id"]]]


def _encode(texts: list[str], model_name: str, batch: int) -> np.ndarray:
    if model_name == "tfidf":
        # Test and fallback backend: TF-IDF + SVD, no download. Not for the real analysis.
        from sklearn.decomposition import TruncatedSVD
        from sklearn.feature_extraction.text import TfidfVectorizer
        x = TfidfVectorizer(min_df=1, stop_words="english").fit_transform(texts)
        v = TruncatedSVD(n_components=min(50, x.shape[1] - 1, len(texts) - 1), random_state=0).fit_transform(x)
    else:
        from sentence_transformers import SentenceTransformer
        v = SentenceTransformer(model_name).encode(texts, batch_size=batch, show_progress_bar=True,
                                                   convert_to_numpy=True)
    v = v.astype(np.float32)
    n = np.linalg.norm(v, axis=1, keepdims=True)
    n[n == 0] = 1
    return v / n


# --------------------------------------------------------------------------- labels and scores

def vectorizer(min_df: int):
    from sklearn.feature_extraction import text as sk_text
    from sklearn.feature_extraction.text import CountVectorizer
    return CountVectorizer(ngram_range=(1, 2), min_df=min_df,
                           stop_words=sorted(set(sk_text.ENGLISH_STOP_WORDS) | set(EXTRA_STOPWORDS)),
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

def fit(name: str, d: pd.DataFrame, X: np.ndarray, ks: list[int], k_final: int, seed: int,
        out: Path, hdbscan: bool, group: str) -> pd.DataFrame:
    import umap
    from sklearn.cluster import KMeans
    from sklearn.metrics import adjusted_rand_score, silhouette_score

    out.mkdir(parents=True, exist_ok=True)
    n = len(d)
    ks = [k for k in ks if k < n // 10] or [max(2, min(k_final, n // 10))]
    k_final = k_final if k_final in ks else min(ks, key=lambda k: abs(k - k_final))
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
    _plot_sweep(sweep, k_final, out / "k_sweep.png", name)

    lab = labels_at[k_final]
    w = ctfidf(counts, lab, k_final)
    tops = top_terms(w, vocab, 15)
    d = d.assign(topic=lab, x=Z2[:, 0], y=Z2[:, 1])
    sizes = np.bincount(lab, minlength=k_final)
    topics = pd.DataFrame({"topic": range(k_final), "size": sizes, "share": np.round(sizes / n, 4),
                           "top_terms": [", ".join(t) for t in tops], "label": "", "description": ""})
    # main subreddit and period for each topic, to help naming
    for col in ("subreddit", "period"):
        top = d.groupby("topic")[col].agg(lambda s: s.value_counts(normalize=True).head(2).round(2).to_dict())
        topics[f"main_{col}"] = topics["topic"].map(lambda t: "; ".join(f"{a} {b:.0%}" for a, b in top.get(t, {}).items()))
    topics.to_csv(out / "topics.csv", index=False, encoding="utf-8-sig")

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

    if hdbscan:
        from sklearn.cluster import HDBSCAN
        tqdm.write(f"  [{name}] HDBSCAN check ...")
        h = HDBSCAN(min_cluster_size=max(15, n // 200)).fit_predict(Z)
        keep = h >= 0
        info = {"model": name, "texts": n, "hdbscan_clusters": int(h.max() + 1), "unassigned_share": round(1 - keep.mean(), 3),
                "ari_with_kmeans_on_assigned": round(adjusted_rand_score(h[keep], lab[keep]), 3) if keep.any() else None,
                "kmeans_k": k_final}
    else:
        info = None
    return d.assign(model=name), info


def _plot_sweep(s: pd.DataFrame, k_final: int, path: Path, name: str) -> None:
    import matplotlib
    matplotlib.use("Agg")
    import matplotlib.pyplot as plt
    fig, axes = plt.subplots(1, 4, figsize=(15, 3.2))
    for ax, col, title in zip(axes, ["silhouette", "coherence_npmi", "diversity", "stability_ari"],
                              ["Silhouette (UMAP space)", "Coherence (NPMI)", "Diversity", "Stability (ARI across seeds)"]):
        ax.plot(s["k"], s[col], marker="o", color="#2b6cb0")
        ax.axvline(k_final, color="#c05621", linestyle=":", label=f"k = {k_final}")
        ax.set_title(title, fontsize=10)
        ax.set_xlabel("k")
        ax.grid(alpha=0.3)
    axes[0].legend(fontsize=8)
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
    ap.add_argument("--subreddits", nargs="+", default=MEMO_SUBS)
    ap.add_argument("--mode", choices=["both", "pooled", "per-subreddit"], default="both")
    ap.add_argument("--subset", choices=["all", "no_issue", "general_only"], default="all",
                    help="no_issue: only AI matches mentioning no issue; general_only: only those matching general AI terms")
    ap.add_argument("--per-cell", type=int, default=5000, help="per-subreddit models: texts per subreddit x period")
    ap.add_argument("--balanced", type=int, default=1500, help="pooled model: texts per subreddit x period")
    ap.add_argument("--min-words", type=int, default=20)
    ap.add_argument("--model", default="all-mpnet-base-v2", help="sentence-transformers model (or all-MiniLM-L6-v2: faster)")
    ap.add_argument("--k-sweep", type=int, nargs="+", default=[10, 15, 20, 25, 30, 40])
    ap.add_argument("--k-sub-sweep", type=int, nargs="+", default=[6, 8, 10, 12, 15, 20])
    ap.add_argument("--k-pooled", type=int, default=25)
    ap.add_argument("--k-sub", type=int, default=12)
    ap.add_argument("--no-hdbscan", action="store_true")
    ap.add_argument("--batch", type=int, default=64)
    ap.add_argument("--quick", action="store_true", help="small test: 300 per cell, 150 pooled, short k sweeps")
    ap.add_argument("--seed", type=int, default=42)
    ap.add_argument("--config")
    args = ap.parse_args()
    if args.quick:
        args.per_cell, args.balanced = 300, 150
        args.k_sweep, args.k_sub_sweep, args.k_pooled, args.k_sub = [8, 12], [4, 6], 12, 6

    started = datetime.now()
    cfg = load_paths(args.config)
    work = cfg["work_root"]
    subs = load_subreddits(only=args.subreddits)
    print(f"Loading AI texts for {len(subs)} subreddits ...")
    df, stats = load_texts(work / "ai_texts", subs, args.min_words)
    if args.subset == "no_issue":
        df = df[~df["has_issue"]]
    elif args.subset == "general_only":
        df = df[df["general_only"]]
    per_sub, pooled = draw_samples(df, args.per_cell, args.balanced, args.seed)
    stats.update(subset=args.subset, after_subset=len(df), discovery_half=int((df["half"] == 0).sum()),
                 per_subreddit_sample=len(per_sub), pooled_sample=len(pooled))
    cells = per_sub.groupby(["subreddit", "period"]).size().unstack(fill_value=0)
    print(f"  {stats['ai_matches']:,} AI matches; {stats['after_dedup']:,} long enough and unique; "
          f"{len(df):,} in subset '{args.subset}'; discovery half {stats['discovery_half']:,}")
    print("  texts per subreddit and period (per-subreddit samples):")
    print(cells.reindex(columns=[p for p, _, _ in PERIODS], fill_value=0).to_string())

    union = pd.concat([per_sub, pooled]).drop_duplicates("id")
    vecs = embed(union, args.model, work / "topics" / "embeddings", args.batch)
    vec_of = dict(zip(union["id"], range(len(union))))

    root = work / "topics"
    run_id = started.strftime("%Y%m%d_%H%M%S")
    run_dir, n = root / "runs" / run_id, 2
    while run_dir.exists():
        run_dir, n = root / "runs" / f"{run_id}_{n}", n + 1
    run_dir.mkdir(parents=True)

    assigned, checks = [], []
    if args.mode in ("both", "pooled"):
        X = vecs[[vec_of[i] for i in pooled["id"]]]
        a, c = fit("pooled", pooled.reset_index(drop=True), X, args.k_sweep, args.k_pooled, args.seed,
                   run_dir / "pooled", not args.no_hdbscan, "subreddit")
        assigned.append(a); checks.append(c)
        t = pd.read_csv(run_dir / "pooled" / "topics.csv")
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
    pd.concat(assigned)[["model", "id", "subreddit", "category", "kind", "month", "period", "has_issue",
                         "general_only", "words", "topic", "x", "y"]].to_parquet(run_dir / "doc_topics.parquet", index=False)
    (run_dir / "run_info.json").write_text(json.dumps({
        "run_id": run_dir.name, "started": started.isoformat(timespec="seconds"),
        "finished": datetime.now().isoformat(timespec="seconds"), "command": sys.argv,
        "code_version": git_version(), "embedding_model": args.model, "settings": vars(args),
        "periods": PERIODS, "stopwords_added": EXTRA_STOPWORDS, "counts": stats,
        "cells": {f"{s}|{p}": int(v) for (s, p), v in per_sub.groupby(["subreddit", "period"]).size().items()},
    }, indent=2, default=str))

    shared = cfg.get("outputs_root", REPO / "outputs") / "topics"
    for dest in (root / "latest", shared / "runs" / run_dir.name, shared / "latest"):
        if dest.exists() and dest.name == "latest":
            shutil.rmtree(dest, ignore_errors=True)
        shutil.copytree(run_dir, dest, dirs_exist_ok=True,
                        ignore=None if dest.parent == root else shutil.ignore_patterns("*.parquet"))
    print(f"\nDone in {(datetime.now() - started).seconds / 60:.1f} min -> {run_dir}\n"
          f"Copied to {root / 'latest'} and {shared} (without doc_topics.parquet).\n"
          f"Start with pooled/k_sweep.png, then pooled/topics.csv and pooled/examples.csv.")


if __name__ == "__main__":
    main()
