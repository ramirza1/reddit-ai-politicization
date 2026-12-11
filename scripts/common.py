"""Shared helpers for the analysis scripts.

- Paths come from config/paths.yaml (copy config/paths.example.yaml).
- Subreddits come from config/subreddits.csv (rows with include = yes).
- The AI dictionary comes from config/keywords.csv (rows with include = yes).
- Parquet is read one file at a time with only the columns needed, so memory stays small
  even for r/politics.
- Bots and deleted accounts are excluded from anything about users.
"""
from __future__ import annotations

import csv
import hashlib
import re
from collections import defaultdict
from dataclasses import dataclass, field
from pathlib import Path
from typing import Iterator

import numpy as np
import pandas as pd
import pyarrow as pa
import pyarrow.compute as pc
import pyarrow.parquet as pq
import yaml

REPO = Path(__file__).resolve().parents[1]
CONFIG = REPO / "config"


# --------------------------------------------------------------------------- config

def load_paths(path: str | Path | None = None) -> dict[str, Path]:
    p = Path(path) if path else CONFIG / "paths.yaml"
    if not p.exists():
        raise SystemExit(f"{p} not found: copy config/paths.example.yaml to config/paths.yaml and edit it")
    with open(p, encoding="utf-8") as fh:
        raw = yaml.safe_load(fh) or {}
    return {k: Path(v) for k, v in raw.items() if v}


def read_csv_rows(path: Path) -> list[dict]:
    with open(path, encoding="utf-8-sig", newline="") as fh:
        return [{k.strip(): (v or "").strip() for k, v in r.items() if k} for r in csv.DictReader(fh)]


def norm_sub(name: str) -> str:
    return name.strip().removeprefix("r/").removeprefix("/r/").lower()


def load_subreddits(path: Path | None = None, only: list[str] | None = None) -> list[dict]:
    # REDDIT_AI_SUBREDDITS_CSV: another list (the tests use a copy whose fixtures predate some series starts)
    import os
    path = path or Path(os.environ.get("REDDIT_AI_SUBREDDITS_CSV") or CONFIG / "subreddits.csv")
    rows = [r for r in read_csv_rows(path) if r.get("include", "").lower() == "yes"]
    if only:
        want = {norm_sub(s) for s in only}
        rows = [r for r in rows if norm_sub(r["subreddit"]) in want]
        missing = want - {norm_sub(r["subreddit"]) for r in rows}
        if missing:
            raise SystemExit(f"Not in subreddits.csv with include = yes: {', '.join(sorted(missing))}")
    return rows


# --------------------------------------------------------------------------- dictionary

@dataclass
class Term:
    term: str
    pattern: str          # RE2 / Python syntax, as written in keywords.csv
    case_sensitive: bool
    rule: str             # "counts alone" | "needs context word" | "separate measure"
    kind: str

    @property
    def regex(self) -> str:
        """The pattern with its case setting built in, so terms can be combined."""
        return self.pattern if self.case_sensitive else f"(?i:{self.pattern})"


@dataclass
class Dictionary:
    alone: list[Term] = field(default_factory=list)
    context_terms: list[Term] = field(default_factory=list)
    separate: list[Term] = field(default_factory=list)
    context_words: list[str] = field(default_factory=list)
    fingerprint: str = ""                                     # changes whenever an included row changes
    watch: list[str] = field(default_factory=list)            # new terms that get their own check sample

    @staticmethod
    def _join(terms: list[Term]) -> str | None:
        return "|".join(f"(?:{t.regex})" for t in terms) or None

    @property
    def alone_re(self) -> str | None:
        return self._join(self.alone)

    @property
    def context_terms_re(self) -> str | None:
        return self._join(self.context_terms)

    @property
    def context_words_re(self) -> str | None:
        if not self.context_words:
            return None
        # each word is a stem: "generat" covers generate, generated, generative; "image" covers images
        return r"(?i)\b(?:" + "|".join(map(re.escape, self.context_words)) + r")\w*"

    @property
    def separate_re(self) -> str | None:
        return self._join(self.separate)


def load_dictionary(path: Path | None = None) -> Dictionary:
    d = Dictionary()
    words: set[str] = set()
    h = hashlib.sha256()
    for r in read_csv_rows(path or CONFIG / "keywords.csv"):
        if r.get("include", "").lower() != "yes":
            continue
        h.update("|".join(r.get(k, "") for k in ("term", "pattern", "case_sensitive", "rule")).encode() + b"\n")
        if r.get("source", "").lower().startswith("recall check"):
            d.watch.append(r["term"])
        t = Term(r["term"], r["pattern"], r.get("case_sensitive", "").lower().startswith("yes"),
                 r.get("rule", "").lower(), r.get("kind", ""))
        if t.rule.startswith("needs context"):
            m = re.search(r"\(([^)]*)\)", t.rule)
            if m:
                words.update(w.strip().lower() for w in m.group(1).split("|") if w.strip())
            d.context_terms.append(t)
        elif t.rule.startswith("separate"):
            d.separate.append(t)
        else:
            d.alone.append(t)
    d.context_words = sorted(words)
    d.fingerprint = h.hexdigest()[:8]
    return d


def match(arr: pa.Array, pattern: str | None) -> np.ndarray:
    """RE2 regex search on a string column -> numpy bool (null text = no match)."""
    if pattern is None:
        return np.zeros(len(arr), dtype=bool)
    return pc.fill_null(pc.match_substring_regex(arr, pattern), False).to_numpy(zero_copy_only=False)


def terms_matched(text: list[str | None], terms: list[Term]) -> list[str]:
    """For a (small) list of matched texts, the '|'-joined names of the terms found in each."""
    arr = pa.array(text, type=pa.string())
    hits = [match(arr, t.regex) for t in terms]
    return ["|".join(t.term for t, h in zip(terms, hits) if h[i]) for i in range(len(text))]



def load_issues(path: Path) -> dict[str, str]:
    """Keyword category -> one regex (its terms joined, each with its own case setting), from config/issues.csv.
    Used by 09_topics.py to flag texts that mention any issue."""
    parts: dict[str, list[str]] = defaultdict(list)
    for r in read_csv_rows(path):
        if r.get("include", "").lower() != "yes" or not r.get("pattern"):
            continue
        pat = r["pattern"] if r.get("case_sensitive", "").lower().startswith("yes") else f"(?i:{r['pattern']})"
        parts[r["issue"]].append(f"(?:{pat})")
    return {issue: "|".join(p) for issue, p in parts.items()}


# --------------------------------------------------------------------------- data

def parquet_files(derived: Path, sub: str, kind: str, years: set[int] | None = None) -> list[tuple[int, Path]]:
    base = derived / norm_sub(sub) / kind
    out = []
    for d in sorted(base.glob("year=*")) if base.exists() else []:
        y = int(d.name[5:])
        if years and y not in years:
            continue
        out += [(y, f) for f in sorted(d.glob("*.parquet"))]
    return out


def read_columns(path: Path, wanted: list[str]) -> pa.Table:
    """Read only the columns that exist in this file (older files may lack some)."""
    have = set(pq.read_schema(path).names)
    t = pq.read_table(path, columns=[c for c in wanted if c in have])
    for c in wanted:
        if c not in have:
            t = t.append_column(c, pa.nulls(len(t)))
    return t


def months(created_utc: np.ndarray) -> np.ndarray:
    """Unix seconds -> 'YYYY-MM' strings."""
    return created_utc.astype("datetime64[s]").astype("datetime64[M]").astype(str)


NOT_A_PERSON = {"[deleted]", "[removed]", "AutoModerator", ""}
BOT_RE = re.compile(r"bot$", re.IGNORECASE)


def is_person(author: pd.Series) -> np.ndarray:
    a = author.fillna("")
    return (~a.isin(NOT_A_PERSON) & ~a.str.contains(BOT_RE)).to_numpy()


def is_bot(author: pd.Series) -> np.ndarray:
    """Bot accounts: AutoModerator and usernames ending in "bot" (RemindMeBot, ...). [deleted] is not a bot."""
    a = author.fillna("")
    return (a.eq("AutoModerator") | a.str.contains(BOT_RE)).to_numpy()


def hash_authors(author: pd.Series) -> np.ndarray:
    """Stable 64-bit hashes of usernames: count distinct users without keeping names."""
    return pd.util.hash_array(author.fillna("").to_numpy(dtype=object), categorize=True)


# --------------------------------------------------------------------------- bots

# Text of bot and moderator boilerplate (AutoModerator replies and similar)
BOT_TEXT_RE = re.compile(r"(?i)\bI am a bot\b|this action was performed automatically|beep boop|"
                         r"contact the moderators of this subreddit|\bthis is an automated\b")


def load_bot_ids(work_root: Path) -> set[str]:
    """Ids of bot and template texts found by 01b_bot_texts.py (empty if it has not been run)."""
    p = Path(work_root) / "bots" / "latest" / "bot_ids.parquet"
    if not p.exists():
        return set()
    return set(pq.read_table(p, columns=["id"])["id"].to_pylist())


# --------------------------------------------------------------------------- what is addressable (05 -> 09, 17)
# In an AI community every post and comment is about AI by the community's own definition, so its whole content can
# be extracted (05_ai_texts.py --whole-communities); elsewhere only the keyword matches are. The `ai` flag is kept
# on every text, so the keyword-matched subset can always be taken again.
WHOLE_CATEGORY = "AI communities"


def series_start(row: dict) -> str:
    """First month (YYYY-MM) of a subreddit's series, from config/subreddits.csv, or "" for the whole window.
    01 and 02 leave earlier months out when they build; 09 and 17 also drop them from the working set, in case
    it was built before the start was set."""
    return (row.get("series_start") or "").strip()


def whole_extracted(texts_dir: Path, sub: str) -> bool:
    """True if 05 extracted every post and comment of this subreddit (not only its keyword matches)."""
    import json
    try:
        info = json.loads((Path(texts_dir) / f"{norm_sub(sub)}.json").read_text())
    except (OSError, ValueError):
        return False
    return info.get("scope") == "whole"


def text_scope(texts_dir: Path, row: dict, scope: str, keyword_only: set[str]) -> str:
    """'whole' (every text read) or 'keywords' (only the AI matches) for one subreddit in 09 or 17.
    whole needs: --scope whole, an AI community, not named in --keyword-only, and 05 run with --whole-communities."""
    sub = row["subreddit"]
    if (scope == "whole" and row.get("category", "") == WHOLE_CATEGORY and norm_sub(sub) not in keyword_only
            and whole_extracted(texts_dir, sub)):
        return "whole"
    return "keywords"


# --------------------------------------------------------------------------- pseudonyms and quarters (02 -> 03, 08)
# 02 writes each user as "u" + 16 hex characters. Later scripts hold them as 64-bit integers (the same hex
# number), which group and join far faster and in a fraction of the memory; uid_str turns them back.

def uid64(pseudonyms) -> np.ndarray:
    arr = np.asarray(pseudonyms, dtype=object)
    if len(arr) == 0:
        return np.zeros(0, dtype=np.uint64)
    return np.frombuffer(bytes.fromhex("".join(s[1:] for s in arr)), dtype=">u8").astype(np.uint64)


def uid_str(uids) -> np.ndarray:
    return np.array([f"u{int(u):016x}" for u in np.asarray(uids, dtype=np.uint64)], dtype=object)


def month_int(months: pd.Series) -> np.ndarray:
    """'YYYY-MM' -> months since Jan 1970."""
    m = months.astype(str)
    return ((m.str[:4].astype(int) - 1970) * 12 + m.str[5:7].astype(int) - 1).to_numpy(np.int32)


def month_label(i: int) -> str:
    return f"{1970 + int(i) // 12}-{int(i) % 12 + 1:02d}"


def quarter_of_month(mi) -> np.ndarray:
    """Months since 1970 -> quarters since 1970 (Q1 1970 = 0)."""
    return (np.asarray(mi) // 3).astype(np.int32)


def quarter_label(q: int) -> str:
    return f"{1970 + int(q) // 4}Q{int(q) % 4 + 1}"


def quarter_index(label: str) -> int:
    y, q = label.upper().split("Q")
    return (int(y) - 1970) * 4 + int(q) - 1


def read_with_uids(path: Path, columns: list[str], user_col: str = "user", batch: int = 2_000_000) -> pd.DataFrame:
    """Reads one of 02's tables with the pseudonym column turned into a 64-bit uid, batch by batch, so the
    pseudonyms never sit in memory as millions of Python strings."""
    f = pq.ParquetFile(path)
    other = [c for c in columns if c != user_col]
    parts = []
    for b in f.iter_batches(batch_size=batch, columns=[user_col, *other]):
        d = b.select(other).to_pandas() if other else pd.DataFrame(index=range(b.num_rows))
        d.insert(0, "uid", uid64(b.column(user_col).to_numpy(zero_copy_only=False)))
        parts.append(d)
    if not parts:
        return pd.DataFrame(columns=["uid", *other])
    return pd.concat(parts, ignore_index=True)
