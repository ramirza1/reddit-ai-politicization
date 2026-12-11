# Provenance: COMM_5500_Project-Analysis scripts/10_emotion_benchmarks.py (commit cfa247e), brought here on 11 Dec 2026.
"""26_emotion_benchmarks.py: open-source emotion models as a convergent-validity check on the LLM's emotion coding.

    python scripts/26_emotion_benchmarks.py                 # both sets, both models (downloads them once)
    python scripts/26_emotion_benchmarks.py --n 500         # a smaller sample of the full run
    python scripts/26_emotion_benchmarks.py --mock          # fake models: tests the pipeline in seconds

Models (run locally; no text leaves the computer):
  GoEmotions   SamLowe/roberta-base-go_emotions (RoBERTa-base trained on GoEmotions, Demszky et al. 2020): a
               probability for each of 28 labels (27 emotions and neutral). The strongest label is taken as given
               and mapped to the codebook's 11 (EMOTION_MAP below; neutral and labels with no code -> none; the
               6 Dec mapping listed 27 labels, and desire, the 28th, goes to none). A
               second reading, "forced", takes the strongest of the 27 emotions, ignoring neutral.
  PERT-EmoPair edsi-umd/PERT-EmoPair (RoBERTa-large with a regression head, trained on EmoPair): valence,
               arousal and dominance for the text as a whole. Each text is wrapped in the model card's prompt;
               long texts are cut so the prompt still fits in 256 tokens. Its scale is not documented, so it
               is compared by correlation only.

Texts:
  hand150      the hand-coded texts about AI (--hand, the revised workbook, codebook v2)
  full2000     a simple random sample (--n, --seed) of the full run's texts about AI with a valid answer,
               leaving out every hand-coded text (--full-run: sample.parquet, classifications.parquet, targets.csv)
Posts are scored as the LLM saw them: title, a blank line, body.

Comparisons (each also written as a table):
  emotion      GoEmotions (mapped) against the hand codes, each round 2 run of the chosen model
               (--selection: the run folder of 22's no-reasoning variant, --selection-model), and the full run's
               LLM codes; the chosen model against the hand codes as a reference. Accuracy, Cohen's kappa and
               macro-F1, on all texts and on texts both sides give an emotion; confusion tables.
  valence      PERT valence against the hand codes (the mean of the text's target valence bands, at the band
               midpoints -0.8 ... 0.8), the LLM's mean target valence, and the LLM's valence toward AI technology
  arousal      PERT arousal against the hand arousal band (1-5) and the LLM's arousal (0-100)
               Pearson and Spearman, with a 95% interval for Spearman (Fisher z, Bonett-Wright standard error)
  circumplex   mean PERT valence and arousal for each emotion the LLM (and GoEmotions) gives: anger and fear
               should sit at negative valence and higher arousal, joy and excitement at positive valence

Writes <outputs_root>/emotion_benchmarks/<YYYYMMDD_HHMMSS>/: scores.csv (one row per text and set: every
GoEmotions probability, the top labels, PERT's three scores), emotion_agreement.csv, confusion_<set>_<pair>.csv,
dimensions.csv, circumplex.csv, three figures, run_info.json. Model scores are cached by text
(<outputs_root>/emotion_benchmarks/cache/), so a rerun or a larger --n scores only new texts.

Needs: pip install -r requirements-benchmarks.txt (torch, transformers, huggingface_hub, pandas, pyarrow,
openpyxl, scikit-learn, scipy, matplotlib, pyyaml). About 2 GB of model downloads the first time. On a CPU,
expect very roughly 10-40 minutes for 2,150 texts (PERT, RoBERTa-large, is the slow one); a GPU is used if found.
"""

from __future__ import annotations

import argparse
import hashlib
import json
import math
import re
import sys
import time
from datetime import datetime
from pathlib import Path

import numpy as np
import pandas as pd

GOEMOTIONS_MODEL = "SamLowe/roberta-base-go_emotions"
PERT_MODEL = "edsi-umd/PERT-EmoPair"
PERT_MAX_TOKENS = 256
# The model card's prompt (Context, then a masked statement for each dimension)
PERT_TEMPLATE = ("Context: '{text}' - Valence: The emotional valence of the context is <mask>. \n"
                 "- Arousal: The level of arousal of the context is <mask>. \n"
                 "- Dominance: The perceived dominance associated with the context is <mask>. \n"
                 "Please predict the missing value for each dimension using the content provided.")

# GoEmotions' 28 labels -> the codebook's 11 (analysis plan, 6 Dec). "none": neutral, or no clean code
EMOTION_MAP = {
    "anger": "anger", "annoyance": "anger",
    "disapproval": "disappointment", "disappointment": "disappointment",
    "disgust": "disgust",
    "fear": "fear", "nervousness": "fear",          # the codebook's fear covers worry and anxiety
    "sadness": "sadness", "grief": "sadness", "remorse": "sadness",
    "joy": "joy", "pride": "joy", "gratitude": "joy",
    "excitement": "excitement", "optimism": "optimism", "relief": "relief", "amusement": "amusement",
    "embarrassment": "none", "surprise": "none", "admiration": "none", "love": "none", "approval": "none",
    "caring": "none", "realization": "none", "confusion": "none", "curiosity": "none", "neutral": "none",
    "desire": "none",   # not in the 6 Dec mapping (27 labels listed; GoEmotions has 28): no clean code
}
GOEMOTIONS_LABELS = sorted(EMOTION_MAP)
CODEBOOK_EMOTIONS = ["anger", "disgust", "fear", "sadness", "disappointment", "joy", "excitement", "optimism",
                     "relief", "amusement", "none"]
VALENCE_MID = {"very negative": -0.8, "negative": -0.4, "neutral": 0.0, "positive": 0.4, "very positive": 0.8,
               # labels before 6 Dec
               "very low": -0.8, "low": -0.4, "high": 0.4, "very high": 0.8}
AROUSAL_ORD = {"very low": 1, "low": 2, "moderate": 3, "neutral": 3, "high": 4, "very high": 5}


# --------------------------------------------------------------------------- paths and inputs

def find_repo() -> Path:
    here = Path(__file__).resolve().parent
    return here.parent if (here.parent / "config").exists() else Path.cwd()


def outputs_root(repo: Path, config: str | None) -> Path:
    import yaml
    cfg_path = Path(config) if config else repo / "config" / "paths.yaml"
    cfg = yaml.safe_load(cfg_path.read_text(encoding="utf-8")) if cfg_path.exists() else {}
    return Path(cfg.get("outputs_root") or repo / "outputs")


def model_text(title, text) -> str:
    """The text as the LLM saw it: a post's title, a blank line, its body."""
    title = "" if title is None or (isinstance(title, float) and math.isnan(title)) else str(title).strip()
    text = "" if text is None or (isinstance(text, float) and math.isnan(text)) else str(text).strip()
    return f"{title}\n\n{text}".strip() if title else text


def is_true(v) -> bool:
    return str(v).strip().lower() in ("true", "1", "yes")


def read_hand(path: Path) -> tuple[pd.DataFrame, set]:
    """The hand-coded texts about AI (emotions are coded only for those), and every hand-coded id."""
    h = pd.read_excel(path, sheet_name="coding", dtype=str)
    all_ids = set(h["id"])
    h = h[h["ai_relevant"].map(is_true)].copy()
    vals = []
    for _, r in h.iterrows():
        v = [VALENCE_MID.get(str(r.get(f"valence_{k}", "")).strip().lower()) for k in (1, 2, 3)]
        v = [x for x in v if x is not None]
        vals.append(float(np.mean(v)) if v else np.nan)
    h["hand_valence"] = vals
    h["hand_arousal"] = h["arousal"].map(lambda a: AROUSAL_ORD.get(str(a).strip().lower(), np.nan))
    h["hand_emotion"] = h["emotion"].fillna("").str.strip().str.lower().replace("", np.nan)
    h["text_in"] = [model_text(t, x) for t, x in zip(h.get("title"), h["text"])]
    return h[["id", "subreddit", "text_in", "hand_emotion", "hand_valence", "hand_arousal"]], all_ids


def mean_valence(s) -> float:
    """'ai_technology=-0.6; other=0.2' -> -0.2"""
    if not isinstance(s, str) or not s.strip():
        return np.nan
    v = []
    for part in s.split(";"):
        m = re.search(r"=\s*(-?[0-9.]+)\s*$", part)
        if m:
            v.append(float(m.group(1)))
    return float(np.mean(v)) if v else np.nan


def read_selection(run_dir: Path, model: str) -> pd.DataFrame:
    p = pd.read_csv(run_dir / "predictions.csv", dtype={"id": str})
    p = p[(p["model"] == model) & (p["valid"].map(is_true))].copy()
    if p.empty:
        sys.exit(f"No valid answers of {model} in {run_dir / 'predictions.csv'}")
    p["sel_emotion"] = p["emotion_m"].str.lower()
    p["sel_valence"] = p["valence_values"].map(mean_valence)
    p["sel_arousal"] = pd.to_numeric(p["arousal_value"], errors="coerce")
    return p[["id", "iteration", "sel_emotion", "sel_valence", "sel_arousal"]]


def read_full_run(d: Path, n: int, seed: int, exclude: set) -> pd.DataFrame:
    s = pd.read_parquet(d / "sample.parquet", columns=["id", "subreddit", "title", "text"])
    c = pd.read_parquet(d / "classifications.parquet", columns=["id", "valid", "relevant", "emotion", "arousal"])
    t = pd.read_csv(d / "targets.csv", dtype={"id": str})
    t["valence"] = pd.to_numeric(t["valence"], errors="coerce")
    c = c[(c["valid"] == True) & (c["relevant"] == True) & (~c["id"].isin(exclude))]  # noqa: E712
    if len(c) < n:
        print(f"Only {len(c):,} texts about AI with a valid answer: taking all of them")
    c = c.sample(n=min(n, len(c)), random_state=seed)
    v_mean = t.groupby("id")["valence"].mean().rename("llm_valence")
    v_ai = t[t["target"] == "ai_technology"].groupby("id")["valence"].mean().rename("llm_valence_ai_technology")
    out = c.merge(s, on="id", how="left").merge(v_mean, on="id", how="left").merge(v_ai, on="id", how="left")
    out["text_in"] = [model_text(a, b) for a, b in zip(out["title"], out["text"])]
    out = out.rename(columns={"emotion": "llm_emotion", "arousal": "llm_arousal"})
    return out[["id", "subreddit", "text_in", "llm_emotion", "llm_valence", "llm_valence_ai_technology", "llm_arousal"]]


# --------------------------------------------------------------------------- the models

def split_pert_state(shapes: dict) -> tuple[str, str, str]:
    """From a PERT checkpoint's {key: shape}: the encoder's key prefix, and the regression head's weight and bias
    keys (the one 2-D weight with 3 rows, and its 3-long bias)."""
    emb = [k for k in shapes if k.endswith("embeddings.word_embeddings.weight")]
    if len(emb) != 1:
        raise ValueError(f"PERT checkpoint: expected one word-embedding matrix, found {emb}")
    prefix = emb[0][: -len("embeddings.word_embeddings.weight")]
    heads = [k for k, s in shapes.items() if not k.startswith(prefix) and len(s) == 2 and s[0] == 3]
    if len(heads) != 1:
        raise ValueError(f"PERT checkpoint: expected one 3-output head outside the encoder, found {heads}")
    bias = heads[0][: -len("weight")] + "bias"
    if tuple(shapes.get(bias, ())) != (3,):
        raise ValueError(f"PERT checkpoint: no 3-long bias {bias}")
    return prefix, heads[0], bias


class Models:
    """The two models, or fakes (--mock). goemotions(texts) -> DataFrame of 28 probabilities; pert(texts) ->
    DataFrame valence, arousal, dominance."""

    def __init__(self, mock: bool, batch_size: int, device: str):
        self.mock, self.bs = mock, batch_size
        if mock:
            return
        import torch
        from transformers import AutoTokenizer, pipeline
        self.torch = torch
        self.device = (0 if torch.cuda.is_available() else -1) if device == "auto" else (-1 if device == "cpu" else 0)
        dev = "cuda" if self.device == 0 else "cpu"
        print(f"Loading {GOEMOTIONS_MODEL} and {PERT_MODEL} on {dev}")
        self.ge = pipeline("text-classification", model=GOEMOTIONS_MODEL, top_k=None, truncation=True,
                           max_length=512, device=self.device)
        self.tok = AutoTokenizer.from_pretrained(PERT_MODEL)
        self.pert = self._load_pert(dev)
        self.dev = dev

    def _load_pert(self, dev):
        torch = self.torch
        from huggingface_hub import hf_hub_download
        from transformers import AutoConfig, RobertaModel
        state = torch.load(hf_hub_download(PERT_MODEL, "pytorch_model.bin"), map_location="cpu", weights_only=True)
        state = state.get("model_state_dict", state)
        prefix, hw, hb = split_pert_state({k: tuple(v.shape) for k, v in state.items()})
        try:
            config = AutoConfig.from_pretrained(PERT_MODEL)
        except Exception:                                            # no config in the repo: the base model's
            config = AutoConfig.from_pretrained("roberta-large")
        has_pooler = any(k.startswith(prefix + "pooler.") for k in state)

        class RobertaVAD(torch.nn.Module):
            def __init__(self):
                super().__init__()
                self.roberta = RobertaModel(config, add_pooling_layer=has_pooler)
                self.dropout = torch.nn.Dropout(0.1)
                self.head = torch.nn.Linear(config.hidden_size, 3)

            def forward(self, input_ids, attention_mask):
                h = self.roberta(input_ids=input_ids, attention_mask=attention_mask).last_hidden_state[:, 0, :]
                return self.head(self.dropout(h))

        m = RobertaVAD()
        enc = {k[len(prefix):]: v for k, v in state.items() if k.startswith(prefix)}
        missing, unexpected = m.roberta.load_state_dict(enc, strict=False)
        missing = [k for k in missing if not k.endswith("position_ids")]
        if missing or unexpected:
            raise RuntimeError(f"PERT encoder weights do not fit: missing {missing[:5]}, unexpected {unexpected[:5]}")
        m.head.load_state_dict({"weight": state[hw], "bias": state[hb]})
        return m.eval().to(dev)

    def goemotions(self, texts: list[str]) -> pd.DataFrame:
        if self.mock:
            rows = []
            for t in texts:
                rng = np.random.default_rng(int(hashlib.md5(t.encode()).hexdigest()[:8], 16))
                p = rng.random(len(GOEMOTIONS_LABELS)) * 0.3
                for word, lab in (("angry", "anger"), ("hate", "disgust"), ("scared", "fear"), ("love", "joy"),
                                  ("lol", "amusement"), ("hope", "optimism")):
                    if word in t.lower():
                        p[GOEMOTIONS_LABELS.index(lab)] = 0.9
                rows.append(dict(zip(GOEMOTIONS_LABELS, p)))
            return pd.DataFrame(rows)
        out = []
        for i in range(0, len(texts), self.bs):
            for res in self.ge(texts[i:i + self.bs], batch_size=self.bs):
                out.append({d["label"]: d["score"] for d in res})
            print(f"  GoEmotions {min(i + self.bs, len(texts)):,} of {len(texts):,}", end="\r")
        print()
        return pd.DataFrame(out)[GOEMOTIONS_LABELS]

    def pert_scores(self, texts: list[str]) -> pd.DataFrame:
        if self.mock:
            rows = []
            for t in texts:
                low = t.lower()
                v = 0.7 if any(w in low for w in ("love", "hope", "lol")) else 0.3 if any(
                    w in low for w in ("angry", "hate", "scared")) else 0.5
                a = 0.8 if any(w in low for w in ("angry", "scared", "!")) else 0.4
                rows.append({"valence": v + len(t) % 7 / 100, "arousal": a + len(t) % 5 / 100, "dominance": 0.5})
            return pd.DataFrame(rows)
        torch, tok = self.torch, self.tok
        overhead = len(tok(PERT_TEMPLATE.format(text=""))["input_ids"])
        room = max(16, PERT_MAX_TOKENS - overhead)
        prompts = []
        for t in texts:                                              # cut the text, not the prompt
            ids = tok(t, add_special_tokens=False)["input_ids"][:room]
            prompts.append(PERT_TEMPLATE.format(text=tok.decode(ids)))
        out = []
        with torch.no_grad():
            for i in range(0, len(prompts), self.bs):
                enc = tok(prompts[i:i + self.bs], truncation=True, max_length=PERT_MAX_TOKENS, padding=True,
                          return_tensors="pt").to(self.dev)
                out.append(self.pert(enc["input_ids"], enc["attention_mask"]).float().cpu().numpy())
                print(f"  PERT-EmoPair {min(i + self.bs, len(prompts)):,} of {len(prompts):,}", end="\r")
        print()
        return pd.DataFrame(np.vstack(out), columns=["valence", "arousal", "dominance"])


def score(texts: pd.DataFrame, models: Models, cache_file: Path) -> pd.DataFrame:
    """Both models' scores for texts (id, text_in), from the cache where the same text was scored before."""
    texts = texts.copy()
    texts["key"] = [hashlib.sha1(t.encode("utf-8")).hexdigest() for t in texts["text_in"]]
    cache = pd.read_parquet(cache_file) if cache_file.exists() else pd.DataFrame(columns=["key"])
    todo = texts[~texts["key"].isin(cache["key"])].drop_duplicates("key")
    if len(todo):
        print(f"Scoring {len(todo):,} texts ({len(texts) - len(todo):,} from the cache)")
        t0 = time.time()
        ge = models.goemotions(todo["text_in"].tolist()).add_prefix("ge_")
        pe = models.pert_scores(todo["text_in"].tolist()).add_prefix("pert_")
        new = pd.concat([todo[["key"]].reset_index(drop=True), ge, pe], axis=1)
        cache = pd.concat([cache, new], ignore_index=True) if len(cache) else new
        cache_file.parent.mkdir(parents=True, exist_ok=True)
        cache.to_parquet(cache_file, index=False)
        print(f"  {len(todo):,} texts in {time.time() - t0:,.0f} s")
    s = texts.merge(cache, on="key", how="left")
    probs = s[[f"ge_{lab}" for lab in GOEMOTIONS_LABELS]].to_numpy(dtype=float)
    top = probs.argmax(axis=1)
    s["ge_top"] = [GOEMOTIONS_LABELS[i] for i in top]
    s["ge_top_score"] = probs.max(axis=1)
    no_neutral = probs.copy()
    no_neutral[:, GOEMOTIONS_LABELS.index("neutral")] = -1
    s["ge_top_emotion"] = [GOEMOTIONS_LABELS[i] for i in no_neutral.argmax(axis=1)]
    s["ge_emotion"] = s["ge_top"].map(EMOTION_MAP)                 # the strongest label, mapped
    s["ge_emotion_forced"] = s["ge_top_emotion"].map(EMOTION_MAP)  # the strongest of the 27 emotions, mapped
    return s.drop(columns=["key"])


# --------------------------------------------------------------------------- comparisons

def agreement(a: pd.Series, b: pd.Series) -> dict:
    from sklearn.metrics import cohen_kappa_score, f1_score
    ok = a.notna() & b.notna()
    a, b = a[ok].astype(str), b[ok].astype(str)
    if not len(a):
        return {"n": 0}
    labels = sorted(set(a) | set(b))
    both = (a != "none") & (b != "none")
    return {
        "n": int(len(a)), "accuracy": float((a == b).mean()),
        "kappa": float(cohen_kappa_score(a, b, labels=labels)) if len(set(a) | set(b)) > 1 else np.nan,
        "macro_f1": float(f1_score(a, b, labels=labels, average="macro", zero_division=0)),
        "share_none_first": float((a == "none").mean()), "share_none_second": float((b == "none").mean()),
        "n_both_emotional": int(both.sum()),
        "accuracy_both_emotional": float((a[both] == b[both]).mean()) if both.any() else np.nan,
    }


def correlation(x: pd.Series, y: pd.Series) -> dict:
    from scipy.stats import pearsonr, spearmanr
    ok = x.notna() & y.notna()
    x, y = x[ok].astype(float), y[ok].astype(float)
    n = int(len(x))
    if n < 5 or x.nunique() < 2 or y.nunique() < 2:
        return {"n": n}
    rho = float(spearmanr(x, y).statistic)
    se = math.sqrt((1 + rho ** 2 / 2) / (n - 3))                     # Bonett and Wright (2000)
    z = math.atanh(max(min(rho, 0.9999), -0.9999))
    return {"n": n, "pearson": float(pearsonr(x, y).statistic), "spearman": rho,
            "spearman_low": math.tanh(z - 1.96 * se), "spearman_high": math.tanh(z + 1.96 * se)}


def main():
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("--config")
    ap.add_argument("--hand", help="the revised hand-coding workbook (codebook v2)")
    ap.add_argument("--selection", help="22's no-reasoning run folder (predictions.csv)")
    ap.add_argument("--selection-model", default="claude-haiku-5-5")
    ap.add_argument("--full-run", help="23's run folder")
    ap.add_argument("--n", type=int, default=2000)
    ap.add_argument("--seed", type=int, default=20261206)
    ap.add_argument("--batch-size", type=int, default=16)
    ap.add_argument("--device", default="auto", choices=["auto", "cpu", "cuda"])
    ap.add_argument("--mock", action="store_true", help="fake models, for tests")
    a = ap.parse_args()

    repo = find_repo()
    out_root = outputs_root(repo, a.config)
    hand_path = Path(a.hand) if a.hand else out_root / "hand_coding" / "20261205_145926_n150_cap1000" / "hand_coding_revised.xlsx"
    full_dir = Path(a.full_run) if a.full_run else out_root / "full_run" / f"{a.selection_model}_v2_no_reasoning"
    if a.selection:
        sel_dir = Path(a.selection)
    else:
        runs = sorted((out_root / "model_selection").glob("*_round2_no_reasoning"))
        if not runs:
            sys.exit("No round 2 no-reasoning run in outputs/model_selection: give --selection <run folder>")
        sel_dir = runs[-1]
    for p in (hand_path, full_dir / "classifications.parquet", full_dir / "sample.parquet", sel_dir / "predictions.csv"):
        if not p.exists():
            sys.exit(f"Not found: {p}")

    started = datetime.now()
    run_dir = out_root / "emotion_benchmarks" / (started.strftime("%Y%m%d_%H%M%S") + ("_mock" if a.mock else ""))
    run_dir.mkdir(parents=True)
    print(f"Hand codes: {hand_path}\nRound 2: {sel_dir} ({a.selection_model})\nFull run: {full_dir}\n-> {run_dir}")

    hand, hand_ids = read_hand(hand_path)
    sel = read_selection(sel_dir, a.selection_model)
    full = read_full_run(full_dir, a.n, a.seed, hand_ids)
    print(f"{len(hand)} hand-coded texts about AI; {len(full):,} full-run texts")

    models = Models(a.mock, a.batch_size, a.device)
    cache = out_root / "emotion_benchmarks" / "cache" / ("scores_mock.parquet" if a.mock else "scores.parquet")
    h = score(hand, models, cache)
    f = score(full, models, cache)
    h_sel = sel.groupby("id").agg(sel_emotion_mode=("sel_emotion", lambda s: s.mode().iloc[0] if s.notna().any() else np.nan),
                                  sel_valence=("sel_valence", "mean"), sel_arousal=("sel_arousal", "mean")).reset_index()
    h = h.merge(h_sel, on="id", how="left")
    scores = pd.concat([h.assign(set="hand150"), f.assign(set="full2000")], ignore_index=True)
    scores.drop(columns=["text_in"]).to_csv(run_dir / "scores.csv", index=False)

    # Emotions
    rows, conf = [], {}

    def add(set_, pair, first, second, a_, b_):
        rows.append({"set": set_, "comparison": pair, "first": first, "second": second, **agreement(a_, b_)})
        ok = a_.notna() & b_.notna()
        conf[f"{set_}_{pair}"] = pd.crosstab(a_[ok].rename(first), b_[ok].rename(second))

    add("hand150", "goemotions_vs_hand", "GoEmotions", "hand", h["ge_emotion"], h["hand_emotion"])
    add("hand150", "goemotions_forced_vs_hand", "GoEmotions (forced)", "hand", h["ge_emotion_forced"], h["hand_emotion"])
    for k, g in sel.groupby("iteration"):
        hk = h[["id", "ge_emotion", "hand_emotion"]].merge(g, on="id", how="inner")
        add("hand150", f"goemotions_vs_{a.selection_model}_run{k}", "GoEmotions", a.selection_model, hk["ge_emotion"], hk["sel_emotion"])
        add("hand150", f"{a.selection_model}_run{k}_vs_hand", a.selection_model, "hand", hk["sel_emotion"], hk["hand_emotion"])
    add("full2000", "goemotions_vs_llm", "GoEmotions", "LLM (full run)", f["ge_emotion"], f["llm_emotion"])
    add("full2000", "goemotions_forced_vs_llm", "GoEmotions (forced)", "LLM (full run)", f["ge_emotion_forced"], f["llm_emotion"])
    emo = pd.DataFrame(rows)
    emo.to_csv(run_dir / "emotion_agreement.csv", index=False)
    for k, t in conf.items():
        t.to_csv(run_dir / f"confusion_{k}.csv")

    # Valence and arousal
    dims = []
    for set_, d, pairs in (
        ("hand150", h, [("valence", "pert_valence", "hand_valence", "hand: mean target valence (band midpoints)"),
                        ("valence", "pert_valence", "sel_valence", f"{a.selection_model}: mean target valence (mean of runs)"),
                        ("arousal", "pert_arousal", "hand_arousal", "hand: arousal band (1-5)"),
                        ("arousal", "pert_arousal", "sel_arousal", f"{a.selection_model}: arousal (mean of runs)"),
                        ("valence", "sel_valence", "hand_valence", f"reference: {a.selection_model} vs hand"),
                        ("arousal", "sel_arousal", "hand_arousal", f"reference: {a.selection_model} vs hand")]),
        ("full2000", f, [("valence", "pert_valence", "llm_valence", "LLM: mean target valence"),
                         ("valence", "pert_valence", "llm_valence_ai_technology", "LLM: valence toward AI technology"),
                         ("arousal", "pert_arousal", "llm_arousal", "LLM: arousal (0-100)")])):
        for dim, x, y, label in pairs:
            dims.append({"set": set_, "dimension": dim, "first": x, "second": y, "label": label, **correlation(d[x], d[y])})
    dims = pd.DataFrame(dims)
    dims.to_csv(run_dir / "dimensions.csv", index=False)

    # Circumplex: PERT's valence and arousal by the emotion each coder gives
    circ = []
    for set_, d, col, who in (("full2000", f, "llm_emotion", "LLM"), ("full2000", f, "ge_emotion", "GoEmotions"),
                              ("hand150", h, "hand_emotion", "hand")):
        g = d.groupby(col).agg(n=("pert_valence", "size"), pert_valence=("pert_valence", "mean"),
                               pert_arousal=("pert_arousal", "mean")).reset_index().rename(columns={col: "emotion"})
        circ.append(g.assign(set=set_, coder=who))
    circ = pd.concat(circ, ignore_index=True)[["set", "coder", "emotion", "n", "pert_valence", "pert_arousal"]]
    circ.to_csv(run_dir / "circumplex.csv", index=False)

    figures(f, circ, run_dir)
    info = {"started": started.isoformat(timespec="seconds"), "finished": datetime.now().isoformat(timespec="seconds"),
            "mock": a.mock, "goemotions_model": GOEMOTIONS_MODEL, "pert_model": PERT_MODEL, "pert_template": PERT_TEMPLATE,
            "pert_max_tokens": PERT_MAX_TOKENS, "emotion_map": EMOTION_MAP, "hand": str(hand_path), "selection": str(sel_dir),
            "selection_model": a.selection_model, "full_run": str(full_dir), "n_hand": int(len(h)), "n_full": int(len(f)),
            "seed": a.seed, "command": sys.argv}
    (run_dir / "run_info.json").write_text(json.dumps(info, indent=2), encoding="utf-8")

    show = emo[["set", "comparison", "n", "accuracy", "kappa", "macro_f1", "accuracy_both_emotional"]]
    print("\nDiscrete emotions\n" + show.to_string(index=False, float_format=lambda v: f"{v:.2f}"))
    print("\nValence and arousal\n" + dims[["set", "label", "n", "spearman", "spearman_low", "spearman_high"]].to_string(
        index=False, float_format=lambda v: f"{v:.2f}"))
    print(f"\n-> {run_dir}")


def figures(f: pd.DataFrame, circ: pd.DataFrame, run_dir: Path):
    import matplotlib
    matplotlib.use("Agg")
    import matplotlib.pyplot as plt
    for y, x, name, xlabel in (("pert_arousal", "llm_arousal", "pert_vs_llm_arousal.png", "LLM arousal (0-100)"),
                               ("pert_valence", "llm_valence", "pert_vs_llm_valence.png", "LLM mean target valence (-1 to 1)")):
        d = f[[x, y]].dropna()
        fig, ax = plt.subplots(figsize=(5.5, 4.5))
        ax.scatter(d[x], d[y], s=8, alpha=0.35, color="#3B6E8F", edgecolors="none")
        ax.set_xlabel(xlabel)
        ax.set_ylabel(f"PERT-EmoPair {y.split('_')[1]}")
        ax.set_title(f"Full-run sample (n = {len(d):,})", fontsize=10, loc="left")
        ax.spines[["top", "right"]].set_visible(False)
        fig.tight_layout()
        fig.savefig(run_dir / name, dpi=200)
        plt.close(fig)
    d = circ[(circ["set"] == "full2000") & (circ["coder"] == "LLM") & (circ["n"] >= 10)]
    fig, ax = plt.subplots(figsize=(6, 5))
    ax.scatter(d["pert_valence"], d["pert_arousal"], s=np.sqrt(d["n"]) * 6, color="#B5523B", alpha=0.7, edgecolors="white")
    for _, r in d.iterrows():
        ax.annotate(f"{r['emotion']} ({r['n']})", (r["pert_valence"], r["pert_arousal"]), fontsize=8,
                    xytext=(4, 3), textcoords="offset points")
    ax.set_xlabel("Mean PERT-EmoPair valence")
    ax.set_ylabel("Mean PERT-EmoPair arousal")
    ax.set_title("Emotions the LLM codes, placed by PERT-EmoPair (emotions with 10+ texts)", fontsize=10, loc="left")
    ax.spines[["top", "right"]].set_visible(False)
    fig.tight_layout()
    fig.savefig(run_dir / "circumplex_llm_emotions.png", dpi=200)
    plt.close(fig)


if __name__ == "__main__":
    main()
