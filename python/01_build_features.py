"""Turn RateMyProfessor comments into numeric text measures.

NLP is the measurement layer of the study:
  tone      P(positive) - P(negative) from a three-class sentiment model
            (cardiffnlp/twitter-roberta-base-sentiment-latest; Loureiro et al., 2022)
  workload  1 if the comment talks about the amount of work or time the course
            demands, from the keyword lists below (checked by hand; see
            python/02_sample_validation.py)

Writes data/processed/rmp_features.csv with one row per post that has a quality
and difficulty rating. The output holds only numbers: no comment text and no
professor or school names (professors are replaced by an integer cluster id).

Run from the repository root:
    python python/01_build_features.py
"""

import re
import time
from pathlib import Path

import numpy as np
import pandas as pd
import torch
from transformers import AutoModelForSequenceClassification, AutoTokenizer

ROOT = Path(__file__).resolve().parents[1]
RAW = ROOT / "data" / "raw" / "rmp_sample.csv"
OUT = ROOT / "data" / "processed" / "rmp_features.csv"
MODEL = "cardiffnlp/twitter-roberta-base-sentiment-latest"
NO_COMMENT = {"no comments", "nan", ""}

# Workload: comments about the amount of work or time a course demands, heavy or
# light. Exams and grading on their own do not count. The measure combines two
# keyword lists. The first (version 1) flags mentions of coursework; the second
# flags explicit statements about amount. Version 1 alone was checked by hand on
# 120 comments (the development sample); the second list was written after that
# check, so the combined list is checked on a fresh holdout sample
# (python/02_sample_validation.py).
WORKLOAD_TERMS = [
    "homework", "hw", "assignment", "assignments", "paper", "papers", "essay", "essays",
    "reading", "readings", "workload", "busy work", "busywork", "lots of work",
    "a lot of work", "project", "projects",
]
WORKLOAD_V1_RE = re.compile(r"\b(?:" + "|".join(re.escape(t) for t in WORKLOAD_TERMS) + r")\b")

_ITEMS = (r"(?:work|homework|hw|reading|readings|papers?|essays?|assignments?|projects?|writing|"
          r"studying|quizzes|problem sets?)")
_AMOUNT = (r"(?:lots? of|a lot of|alot of|a ton of|tons? of|loads? of|so much|too much|much|very little|"
           r"little|minimal|no|not much|not a lot of|plenty of|ridiculous amounts? of|rediculous amounts? of|"
           r"huge amounts? of|amount of|heavy|light|extra|constant|endless|weekly|daily)")
AMOUNT_PATTERNS = [
    rf"\b{_AMOUNT}\s+(?:\w+\s+){{0,2}}?{_ITEMS}\b",                                # "lots of homework", "no homework"
    rf"\b{_ITEMS}\s+(?:\w+\s+){{0,2}}?(?:every|each)\s+(?:week|day|class|night)\b",  # "papers due every week"
    r"\bwork\s?load\b", r"\bbusy\s?work\b", r"\btime[- ]consuming\b", r"\btime (?:commitment|dedication)\b",
    r"\b(?:give|gives|gave|assign|assigns|assigned)\s+(?:way\s+)?(?:too\s+|so\s+|a\s+lot\s+of\s+|lots\s+of\s+)?"
    r"(?:much\s+)?(?:work|homework)\b",
    r"\b(?:does ?n[o']?t|did ?n[o']?t|never)\s+(?:assign|give)\s+(?:that\s+|very\s+)?much\b",
    r"\b(?:need|have|had|has) to study\b", r"\bstudy (?:a lot|hard|constantly|every day)\b",
    r"\bbe prepared to work\b", r"\b(?:demanding|rigorous)\b",
]
AMOUNT_RE = re.compile("|".join(AMOUNT_PATTERNS))


def workload_v1_matches(text: str) -> list[str]:
    """Matches from the version 1 list only (used to redraw the development sample)."""
    return sorted(set(WORKLOAD_V1_RE.findall(text.lower())))


def workload_matches(text: str) -> list[str]:
    """Matches from the combined list, the workload measure used in the study."""
    low = text.lower()
    return sorted(set(WORKLOAD_V1_RE.findall(low)) | {m.group(0) for m in AMOUNT_RE.finditer(low)})


def load() -> pd.DataFrame:
    df = pd.read_csv(RAW, low_memory=False)
    df = df[df["student_star"].notna() & df["student_difficult"].notna()].copy()
    df["comment"] = (df["comments"].fillna("").astype(str)
                     .str.replace("\\'", "'", regex=False).str.strip())  # the source escapes apostrophes
    df["commented"] = (~df["comment"].str.lower().isin(NO_COMMENT)).astype(int)
    df["cluster"] = pd.factorize(df["professor_name"].astype(str) + "|" + df["school_name"].astype(str))[0]
    df["year"] = pd.to_numeric(df["post_date"].astype(str).str[-4:], errors="coerce")
    return df.reset_index(drop=True)


def score_tone(texts: list[str]) -> np.ndarray:
    tok = AutoTokenizer.from_pretrained(MODEL)
    model = AutoModelForSequenceClassification.from_pretrained(MODEL)
    device = "mps" if torch.backends.mps.is_available() else "cpu"
    model.to(device).eval()
    order = np.argsort([len(t) for t in texts])
    tone = np.zeros(len(texts))
    with torch.no_grad():
        for i in range(0, len(order), 256):
            idx = order[i:i + 256]
            enc = tok([texts[j] for j in idx], padding=True, truncation=True,
                      max_length=256, return_tensors="pt").to(device)
            p = torch.softmax(model(**enc).logits, dim=-1).cpu().numpy()
            tone[idx] = p[:, 2] - p[:, 0]
    return tone


def main() -> None:
    df = load()
    has = df["commented"] == 1
    t0 = time.time()
    df["tone"] = np.nan
    df.loc[has, "tone"] = score_tone(df.loc[has, "comment"].tolist())
    df["workload"] = np.where(has, df["comment"].map(lambda t: int(bool(workload_matches(t)))), np.nan)
    feat = df[["cluster", "student_star", "student_difficult", "year", "IsCourseOnline",
               "commented", "word_comment", "tone", "workload"]].rename(columns={
        "student_star": "star", "student_difficult": "difficulty",
        "IsCourseOnline": "online", "word_comment": "words"})
    feat.insert(0, "post_id", np.arange(len(feat)))
    OUT.parent.mkdir(parents=True, exist_ok=True)
    feat.to_csv(OUT, index=False)
    c = feat[feat.commented == 1]
    print(f"{len(feat):,} rated posts; {len(c):,} with comments; {feat.cluster.nunique():,} professors "
          f"(tone scored in {time.time() - t0:.0f}s)")
    print(f"Mean tone {c.tone.mean():.3f}; workload mentioned in {c.workload.mean():.1%} of comments")
    print("Correlations with the star rating:", c[["tone", "workload", "difficulty"]].corrwith(c.star).round(2).to_dict())


if __name__ == "__main__":
    main()
