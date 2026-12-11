"""Tests for scripts/26_emotion_benchmarks.py with fake models (--mock): no downloads, no PyTorch.
    python tests/test_emotion_benchmarks.py            (from the repo folder)
"""
import importlib.util
import json
import subprocess
import sys
import tempfile
from pathlib import Path

import numpy as np
import pandas as pd

repo = Path(__file__).resolve().parent.parent
spec = importlib.util.spec_from_file_location("bench", repo / "scripts" / "26_emotion_benchmarks.py")
bench = importlib.util.module_from_spec(spec)
spec.loader.exec_module(bench)
fails = 0


def check(label, ok):
    global fails
    print("ok  " if ok else "FAIL", label)
    fails += 0 if ok else 1


# 1. The mapping and the PERT checkpoint reader
check("GoEmotions map: all 28 labels, each to a codebook emotion",
      len(bench.EMOTION_MAP) == 28 and set(bench.EMOTION_MAP.values()) <= set(bench.CODEBOOK_EMOTIONS) and
      bench.EMOTION_MAP["nervousness"] == "fear" and bench.EMOTION_MAP["neutral"] == "none" and
      bench.EMOTION_MAP["disapproval"] == "disappointment" and bench.EMOTION_MAP["gratitude"] == "joy" and
      bench.EMOTION_MAP["desire"] == "none")
shapes = {"roberta.embeddings.word_embeddings.weight": (50265, 1024), "roberta.encoder.layer.0.attention.self.query.weight": (1024, 1024),
          "regressor.weight": (3, 1024), "regressor.bias": (3,)}
check("PERT checkpoint: encoder prefix and head found", bench.split_pert_state(shapes) == ("roberta.", "regressor.weight", "regressor.bias"))
shapes2 = {"model.roberta.embeddings.word_embeddings.weight": (10, 8), "model.fc.weight": (3, 8), "model.fc.bias": (3,)}
check("PERT checkpoint: other names", bench.split_pert_state(shapes2) == ("model.roberta.", "model.fc.weight", "model.fc.bias"))
try:
    bench.split_pert_state({"roberta.embeddings.word_embeddings.weight": (10, 8), "a.weight": (3, 8), "b.weight": (3, 8), "a.bias": (3,)})
    check("PERT checkpoint: two candidate heads refused", False)
except ValueError:
    check("PERT checkpoint: two candidate heads refused", True)
check("model text: title, blank line, body", bench.model_text("T", "body") == "T\n\nbody" and bench.model_text(np.nan, "b") == "b")
check("mean valence from 'target=value' pairs", abs(bench.mean_valence("ai_technology=-0.6; other=0.2") + 0.2) < 1e-9 and
      np.isnan(bench.mean_valence("")))

# 2. A run on fake inputs
tmp = Path(tempfile.mkdtemp())
out = tmp / "outputs"
(tmp / "paths.yaml").write_text(f'outputs_root: "{out.as_posix()}"\n')
rng = np.random.default_rng(1)
words = ["angry", "hate", "scared", "love", "lol", "hope", "fine", "ok"]
emo_for = {"angry": "anger", "hate": "disgust", "scared": "fear", "love": "joy", "lol": "amusement", "hope": "optimism",
           "fine": "none", "ok": "none"}
n_hand = 40
hw = [words[i % len(words)] for i in range(n_hand)]
hand = pd.DataFrame({
    "row": range(1, n_hand + 1), "id": [f"t1_h{i:02d}" for i in range(n_hand)], "subreddit": "antiai", "category": "AI communities",
    "kind": "comment", "period": "2025", "title": None, "text": [f"I am {w} about AI art and jobs, number {i}" for i, w in enumerate(hw)],
    "ai_relevant": ["FALSE" if i in (3, 17) else "TRUE" for i in range(n_hand)],
    "target_1": "ai_technology", "valence_1": ["very negative" if w in ("angry", "hate", "scared") else "positive" for w in hw],
    "target_2": None, "valence_2": None, "target_3": None, "valence_3": None,
    "emotion": [emo_for[w] for w in hw], "arousal": ["very high" if w in ("angry", "scared") else "low" for w in hw]})
hd = out / "hand_coding" / "20261205_145926_n150_cap1000"
hd.mkdir(parents=True)
with pd.ExcelWriter(hd / "hand_coding_revised.xlsx") as xw:
    hand.to_excel(xw, sheet_name="coding", index=False)
sel_dir = out / "model_selection" / "20261206_031432_round2_no_reasoning"
sel_dir.mkdir(parents=True)
pred = pd.concat([pd.DataFrame({
    "id": hand["id"], "model": "claude-haiku-5-5", "iteration": k, "ok": True, "valid": True,
    "emotion_m": [e if (i + k) % 5 else "none" for i, e in enumerate(hand["emotion"])],
    "valence_values": [f"ai_technology={-0.7 if w in ('angry', 'hate', 'scared') else 0.5}" for w in hw],
    "arousal_value": [85 if w in ("angry", "scared") else 30 for w in hw]}) for k in (1, 2, 3)]
    + [pd.DataFrame({"id": hand["id"], "model": "other-model", "iteration": 1, "ok": True, "valid": True,
                     "emotion_m": "none", "valence_values": "", "arousal_value": 50})])
pred.to_csv(sel_dir / "predictions.csv", index=False)
fr = out / "full_run" / "claude-haiku-5-5_v2_no_reasoning"
fr.mkdir(parents=True)
n_full = 300
fw = [words[i % len(words)] for i in range(n_full)]
ids = [f"t1_f{i:03d}" for i in range(n_full)] + list(hand["id"][:5])          # 5 hand-coded texts are in the full run too
sample = pd.DataFrame({"id": ids, "subreddit": "antiai", "title": [("A title" if i % 4 == 0 else None) for i in range(len(ids))],
                       "text": [f"So {fw[i % n_full]} about this AI thing {i}" for i in range(len(ids))]})
sample.to_parquet(fr / "sample.parquet", index=False)
cls = pd.DataFrame({"id": ids, "valid": [i != 7 for i in range(len(ids))], "relevant": [i % 10 != 9 for i in range(len(ids))],
                    "emotion": [emo_for[fw[i % n_full]] for i in range(len(ids))],
                    "arousal": [80.0 if fw[i % n_full] in ("angry", "scared") else 30.0 for i in range(len(ids))]})
cls.to_parquet(fr / "classifications.parquet", index=False)
tg = pd.DataFrame({"id": ids + ids[:50], "target": ["ai_technology"] * len(ids) + ["other"] * 50, "other_name": None,
                   "valence": [-0.6 if fw[i % n_full] in ("angry", "hate", "scared") else 0.4 for i in range(len(ids))] + [0.0] * 50})
tg.to_csv(fr / "targets.csv", index=False)


def run(*extra):
    return subprocess.run([sys.executable, str(repo / "scripts" / "26_emotion_benchmarks.py"), "--config", str(tmp / "paths.yaml"),
                           "--mock", *extra], capture_output=True, text=True)


r = run("--n", "100")
if r.returncode:
    print(r.stdout, r.stderr)
bd = sorted((out / "emotion_benchmarks").glob("*_mock"))
rd = bd[-1] if bd else None
check("run finished", r.returncode == 0 and rd is not None)
sc = pd.read_csv(rd / "scores.csv")
check("scores: 38 hand-coded texts about AI (2 not about AI left out) and 100 full-run texts",
      (sc["set"] == "hand150").sum() == 38 and (sc["set"] == "full2000").sum() == 100)
full_ids = set(sc.loc[sc["set"] == "full2000", "id"])
eligible = set(cls.loc[cls["valid"] & cls["relevant"], "id"]) - set(hand["id"])
check("full-run sample: texts about AI with a valid answer, no hand-coded text (those coded not about AI too)",
      full_ids <= eligible and "t1_h03" not in full_ids)
check("GoEmotions: 28 probabilities, top label mapped ('angry' -> anger, 'lol' -> amusement)",
      all(f"ge_{lab}" in sc.columns for lab in bench.GOEMOTIONS_LABELS) and
      (sc.loc[sc["ge_top"] == "anger", "ge_emotion"] == "anger").all() and
      (sc.loc[sc["ge_top"] == "amusement", "ge_emotion"] == "amusement").all() and
      (sc["ge_top_emotion"] != "neutral").all())
em = pd.read_csv(rd / "emotion_agreement.csv")
need = {"goemotions_vs_hand", "goemotions_forced_vs_hand", "goemotions_vs_llm", "goemotions_forced_vs_llm",
        "claude-haiku-5-5_run1_vs_hand", "goemotions_vs_claude-haiku-5-5_run3"}
check("emotion agreement: every comparison, only the chosen model's runs", need <= set(em["comparison"]) and
      not em["comparison"].str.contains("other-model").any() and (em["n"] > 0).all())
g = em.set_index("comparison")
check("the fake models agree with the fake codes where they should (anger, disgust, fear, joy, amusement, optimism)",
      g.loc["goemotions_vs_llm", "accuracy_both_emotional"] > 0.95)
dm = pd.read_csv(rd / "dimensions.csv")
check("valence and arousal: correlations with intervals for every pair; PERT arousal tracks the LLM's",
      len(dm) == 9 and dm["spearman"].notna().all() and (dm["spearman_low"] <= dm["spearman"]).all() and
      dm.loc[(dm["set"] == "full2000") & (dm["second"] == "llm_arousal"), "spearman"].iloc[0] > 0.8)
ci = pd.read_csv(rd / "circumplex.csv")
llm = ci[(ci["coder"] == "LLM")].set_index("emotion")
check("circumplex: anger below joy on valence, above it on arousal",
      llm.loc["anger", "pert_valence"] < llm.loc["joy", "pert_valence"] and llm.loc["anger", "pert_arousal"] > llm.loc["joy", "pert_arousal"])
check("confusion tables and figures written",
      (rd / "confusion_full2000_goemotions_vs_llm.csv").exists() and (rd / "circumplex_llm_emotions.png").exists() and
      (rd / "pert_vs_llm_arousal.png").exists())
info = json.loads((rd / "run_info.json").read_text())
check("run_info: models, template, mapping, inputs", info["mock"] and info["n_full"] == 100 and "nervousness" in info["emotion_map"])

r2 = run("--n", "150")
check("rerun with a larger sample: only the new texts are scored", r2.returncode == 0 and "Scoring 50 texts (100 from the cache)" in r2.stdout)

print(f"{fails} test(s) failed" if fails else "All tests passed.")
sys.exit(1 if fails else 0)
