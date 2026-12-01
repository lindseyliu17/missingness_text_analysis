"""Samples for checking the workload measure by hand, and their scores.

Two samples, both drawn in a fixed random order (stable hash of the post index):

  development  120 comments: 60 flagged and 60 not flagged by the version 1
               keyword list. Coded by hand and used to write the second
               (amount) list, so it is not an independent check of the final
               measure. File: data/validation/workload_sample_checked.csv
  holdout      80 new comments: 40 flagged and 40 not flagged by the combined
               list, excluding the development comments. The file to code shows
               only the comment, so coding is blind to the keyword flags; the
               flags are kept in a separate key file.
               Files: data/validation/workload_holdout.csv (to code) and
               data/validation/workload_holdout_key.csv

Coding rule: mentions_workload = 1 if the comment says something about the
amount of work or time the course demands, heavy or light; 0 otherwise (exams
or grading alone, lecture style, general difficulty).

Because both samples are stratified by flag, precision and recall are weighted
by each stratum's share of all comments. Files are never overwritten.

Run from the repository root (after python/01_build_features.py):
    python python/02_sample_validation.py draw    # write the holdout sample
    python python/02_sample_validation.py score   # accuracy from coded samples
"""

import hashlib
import importlib.util
import sys
from pathlib import Path

import pandas as pd

ROOT = Path(__file__).resolve().parents[1]
VAL = ROOT / "data" / "validation"
DEV_CHECKED = VAL / "workload_sample_checked.csv"
HOLDOUT = VAL / "workload_holdout.csv"
HOLDOUT_KEY = VAL / "workload_holdout_key.csv"
HOLDOUT_CHECKED = VAL / "workload_holdout_checked.csv"
RESULTS = ROOT / "results" / "workload_validation.csv"
SEED = "2026"

spec = importlib.util.spec_from_file_location("features", ROOT / "python" / "01_build_features.py")
features = importlib.util.module_from_spec(spec)
spec.loader.exec_module(features)


def stable_rank(key: str, salt: str = "") -> str:
    return hashlib.sha1(f"{SEED}{salt}-{key}".encode()).hexdigest()


def commented() -> pd.DataFrame:
    df = features.load()
    df = df[df["commented"] == 1].copy()
    df["v1"] = df["comment"].map(lambda t: int(bool(features.workload_v1_matches(t))))
    df["combined"] = df["comment"].map(lambda t: int(bool(features.workload_matches(t))))
    return df


def development_rows(df: pd.DataFrame) -> pd.Index:
    """Redraw the 120-comment development sample (60 per version 1 stratum)."""
    h = pd.Series([stable_rank(str(i)) for i in df.index], index=df.index)
    return df.assign(h=h).sort_values("h").groupby("v1").head(60).index


def draw() -> None:
    if HOLDOUT.exists():
        print(f"{HOLDOUT} already exists; not overwriting.")
        return
    df = commented()
    dev = development_rows(df)
    checked = pd.read_csv(DEV_CHECKED)
    assert set(df.loc[dev, "comment"]) == set(checked["comment"]), "development sample does not match"
    rest = df.drop(index=dev)
    rest = rest.assign(h=[stable_rank(str(i), salt="holdout") for i in rest.index])
    sample = rest.sort_values("h").groupby("combined").head(40).sort_values("h")
    sample = sample.assign(sample_id=range(1, len(sample) + 1))
    sample.assign(mentions_workload="", note="")[["sample_id", "comment", "mentions_workload", "note"]].to_csv(
        HOLDOUT, index=False)
    sample.assign(matched=sample["comment"].map(lambda t: ", ".join(features.workload_matches(t))))[
        ["sample_id", "combined", "matched"]].to_csv(HOLDOUT_KEY, index=False)
    print(f"Wrote {len(sample)} comments to {HOLDOUT} (flags in {HOLDOUT_KEY.name})")


def weighted_accuracy(coded: pd.Series, flag: pd.Series, stratum: pd.Series, share_flagged: float) -> dict:
    w = stratum.map({1: share_flagged / (stratum == 1).sum(), 0: (1 - share_flagged) / (stratum == 0).sum()})
    tp = (w * ((flag == 1) & (coded == 1))).sum()
    return {"precision": tp / (w * (flag == 1)).sum(), "recall": tp / (w * (coded == 1)).sum(),
            "true_share": (w * coded).sum(), "flagged_share": (w * flag).sum(), "n_coded": len(coded)}


def score() -> None:
    df = commented()
    rows = []
    dev = pd.read_csv(DEV_CHECKED).merge(df[["comment", "v1", "combined"]].drop_duplicates("comment"), on="comment")
    for measure in ("v1", "combined"):
        rows.append({"sample": "development", "measure": measure,
                     **weighted_accuracy(dev["mentions_workload"], dev[measure], dev["v1"], df["v1"].mean())})
    if HOLDOUT_CHECKED.exists():
        ho = pd.read_csv(HOLDOUT_CHECKED).merge(pd.read_csv(HOLDOUT_KEY), on="sample_id")
        rows.append({"sample": "holdout", "measure": "combined",
                     **weighted_accuracy(ho["mentions_workload"], ho["combined"], ho["combined"],
                                         df["combined"].mean())})
    out = pd.DataFrame(rows)
    RESULTS.parent.mkdir(exist_ok=True)
    out.to_csv(RESULTS, index=False)
    print(out.round(3).to_string(index=False))


if __name__ == "__main__":
    {"draw": draw, "score": score}[sys.argv[1] if len(sys.argv) > 1 else "draw"]()
