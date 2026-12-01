"""Download the RateMyProfessor sample data (He, 2020; CC BY 4.0).

Source: He, J. (2020). Big data set from RateMyProfessor.com for professors'
teaching evaluation (Version 2). Mendeley Data. https://doi.org/10.17632/fvtfjyvw7d.2

The public sample has 20,000 comment records. Comments are students' own
writing, so the raw file stays in data/raw and is never committed.

Run from the repository root:
    python python/00_download_data.py
"""

from pathlib import Path

import requests

ROOT = Path(__file__).resolve().parents[1]
RAW = ROOT / "data" / "raw"
URL = ("https://data.mendeley.com/public-files/datasets/fvtfjyvw7d/files/"
       "256a4429-4fc3-4872-9a7c-26b44a820a8c/file_downloaded")
OUT = RAW / "rmp_sample.csv"
EXPECTED_BYTES = 10_860_387


def main() -> None:
    RAW.mkdir(parents=True, exist_ok=True)
    if OUT.exists() and OUT.stat().st_size == EXPECTED_BYTES:
        print(f"Already downloaded: {OUT}")
        return
    resp = requests.get(URL, timeout=120, headers={"User-Agent": "missingness-text-analysis/0.1"})
    resp.raise_for_status()
    OUT.write_bytes(resp.content)
    size = OUT.stat().st_size
    if size != EXPECTED_BYTES:
        raise RuntimeError(f"Unexpected file size {size:,} (expected {EXPECTED_BYTES:,})")
    print(f"Saved {OUT} ({size:,} bytes)")


if __name__ == "__main__":
    main()
