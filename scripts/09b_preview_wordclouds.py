"""Preview word clouds from a finished topic run, with the current lemmatizing and stopwords.

Reads topic_terms_top25.csv from a 09_topics.py output folder (no texts, no model rerun), lemmatizes each term
(using/used -> use, jobs -> job), merges terms that share a lemma (their weights are added), drops stopwords
(and bigrams containing one), and draws one word cloud per topic. A rough look only: the real run recomputes
c-TF-IDF after lemmatizing, so its weights and top words will differ somewhat, and a topic may show fewer than
25 words here because dropped words are not replaced.

    pip install simplemma wordcloud
    python scripts/09b_preview_wordclouds.py "C:/Users/rmirza/Documents/RedditArchive/ai_politicization/topics/runs/20261119_203847/pooled"

Writes wordclouds_preview.png, wordclouds_preview/topic_NN.png and wordclouds_preview_changes.csv (what was
merged or dropped per topic) in that folder.
"""
from __future__ import annotations

import argparse
import importlib
import sys
from pathlib import Path

import numpy as np
import pandas as pd

sys.path.insert(0, str(Path(__file__).parent))


def main() -> None:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("folder", help="a model folder from 09_topics.py, e.g. .../runs/<id>/pooled")
    ap.add_argument("--top", type=int, default=25)
    args = ap.parse_args()
    for m in ("simplemma", "wordcloud"):
        if importlib.util.find_spec(m) is None:
            sys.exit(f"pip install {m}")
    t09 = importlib.import_module("09_topics")
    stop = set(t09.stopwords())
    folder = Path(args.folder)
    terms = pd.read_csv(folder / "topic_terms_top25.csv")

    rows, changes = [], []
    for (topic, term, weight) in terms[["topic", "term", "weight"]].itertuples(index=False):
        words = str(term).split()
        lem = " ".join(t09.lemma(w) for w in words)
        if any(w in stop for w in lem.split()):
            changes.append({"topic": topic, "term": term, "change": "dropped (stopword)"})
            continue
        if lem != term:
            changes.append({"topic": topic, "term": term, "change": f"merged into '{lem}'"})
        rows.append({"topic": topic, "term": lem, "weight": weight})
    new = (pd.DataFrame(rows).groupby(["topic", "term"], as_index=False)["weight"].sum()
           .sort_values(["topic", "weight"], ascending=[True, False]).groupby("topic").head(args.top))
    pd.DataFrame(changes).to_csv(folder / "wordclouds_preview_changes.csv", index=False, encoding="utf-8-sig")

    import matplotlib
    matplotlib.use("Agg")
    import matplotlib.pyplot as plt
    from wordcloud import WordCloud
    topics = sorted(terms["topic"].unique())
    one = folder / "wordclouds_preview"
    one.mkdir(exist_ok=True)
    cols = 4 if len(topics) > 9 else 3
    rows_n = int(np.ceil(len(topics) / cols))
    fig, axes = plt.subplots(rows_n, cols, figsize=(cols * 4.2, rows_n * 3.0))
    axes = np.array(axes).reshape(-1)
    for ax in axes:
        ax.axis("off")
    for ax, t in zip(axes, topics):
        freqs = dict(new.loc[new["topic"] == t, ["term", "weight"]].itertuples(index=False))
        if not freqs:
            continue
        wc = WordCloud(width=600, height=400, background_color="white", colormap="viridis", prefer_horizontal=0.9,
                       random_state=0).generate_from_frequencies(freqs)
        ax.imshow(wc, interpolation="bilinear")
        ax.set_title(f"Topic {t} ({len(freqs)} words)", fontsize=10)
        WordCloud(width=1200, height=800, background_color="white", colormap="viridis", prefer_horizontal=0.9,
                  random_state=0).generate_from_frequencies(freqs).to_file(str(one / f"topic_{t:02d}.png"))
    fig.suptitle(f"{folder.name}: preview with lemmas and current stopwords (rough: weights not recomputed)", fontsize=12)
    fig.tight_layout()
    fig.savefig(folder / "wordclouds_preview.png", dpi=200, bbox_inches="tight")
    plt.close(fig)
    n_drop = sum(c["change"].startswith("dropped") for c in changes)
    print(f"{len(topics)} topics: {n_drop} terms dropped as stopwords, {len(changes) - n_drop} merged into a lemma.\n"
          f"-> {folder / 'wordclouds_preview.png'} (one per topic in wordclouds_preview/), "
          f"changes in wordclouds_preview_changes.csv")


if __name__ == "__main__":
    main()
