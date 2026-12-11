# Provenance: COMM_5500_Project-Analysis scripts/dev/make_no_reasoning.py (commit cfa247e), brought here on 11 Dec 2026.
"""Make the no-reasoning prompt and schema from a codebook version (for the full classification run, 07).

    python scripts/dev/make_no_reasoning.py v2

Reads docs/llm/LLM_Prompt_<v>.md and config/llm_schema_<v>.json; writes docs/llm/LLM_Prompt_<v>_no_reasoning.md and
config/llm_schema_<v>_no_reasoning.json. The schema keeps its structure (the same objects, so answers parse the same
way) with every "reasoning" field removed; the prompt loses the instructions to give reasoning, and the worked
examples lose their reasoning fields. Every rule and definition is otherwise unchanged. Stops if any expected
sentence is missing, so a change to the prompt cannot silently leave a reasoning instruction behind.
"""
import json
import re
import sys
from pathlib import Path

repo = Path(__file__).resolve().parents[2]
v = sys.argv[1] if len(sys.argv) > 1 else "v2"
prompt = (repo / "docs" / "llm" / f"LLM_Prompt_{v}.md").read_text(encoding="utf-8")
schema = json.loads((repo / "config" / f"llm_schema_{v}.json").read_text(encoding="utf-8"))

# The prompt: the sentences that ask for reasoning (each must be found exactly once)
cuts = [
    ("  these must rest on the text. Where a code depends substantially on the\n  subreddit, say so in the reasoning.\n",
     "  these must rest on the text.\n"),
    ("- For every dimension, write a brief reasoning (one or two sentences) before\n  giving the label or score.\n", ""),
    ("evaluation rather than averaging them mechanically, and explain the mix in\nthe reasoning. Where",
     "evaluation rather than averaging them mechanically. Where"),
    ("Return a single JSON object that matches the schema provided. Within each field, give the reasoning\nbefore the label or score.\n",
     "Return a single JSON object that matches the schema provided.\n"),
]
for old, new in cuts:
    if prompt.count(old) != 1:
        sys.exit(f"Expected once in the prompt, found {prompt.count(old)}: {old!r}")
    prompt = prompt.replace(old, new)
n_before = prompt.count('"reasoning"')
prompt = re.sub(r'"reasoning": "(?:[^"\\]|\\.)*", ', "", prompt)          # worked examples
if '"reasoning"' in prompt or "reasoning" in prompt.lower():
    left = [ln for ln in prompt.splitlines() if "reasoning" in ln.lower()]
    sys.exit("Reasoning left in the prompt:\n" + "\n".join(left))


# The schema: drop every "reasoning" property and its place in "required"
def strip(x):
    if isinstance(x, dict):
        x = {k: strip(val) for k, val in x.items()}
        if "properties" in x and "reasoning" in x["properties"]:
            x["properties"] = {k: val for k, val in x["properties"].items() if k != "reasoning"}
            x["required"] = [r for r in x["required"] if r != "reasoning"]
        return x
    if isinstance(x, list):
        return [strip(i) for i in x]
    return x


schema = strip(schema)
schema["name"] = schema["name"] + "_no_reasoning"
assert "reasoning" not in json.dumps(schema["schema"])

(repo / "docs" / "llm" / f"LLM_Prompt_{v}_no_reasoning.md").write_text(prompt, encoding="utf-8")
with open(repo / "config" / f"llm_schema_{v}_no_reasoning.json", "w", encoding="utf-8") as f:
    json.dump(schema, f, indent=2, ensure_ascii=False)
    f.write("\n")
print(f"{n_before} reasoning fields removed from the examples; wrote docs/llm/LLM_Prompt_{v}_no_reasoning.md and "
      f"config/llm_schema_{v}_no_reasoning.json")
