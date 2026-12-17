"""FER2013 images + FER+ votes -> data/ferplus.npz.

Rules (written down so the report can cite them):
- A single vote for an emotion is treated as noise and removed (as in Microsoft's FER+ code).
- An image is dropped when its top remaining vote is contempt, unknown or not-a-face, or when
  two labels tie for the top.
- The soft label is the share of the remaining votes for each of our 7 labels.
- "majority" marks images whose top label has more than half of all remaining votes; the
  FER+ papers report test accuracy on these, so the report gives both that and all images.
- Splits come from FER2013 itself: Training -> train, PublicTest -> val, PrivateTest -> test.

Run: python prepare_ferplus.py
"""
import sys
from pathlib import Path

import numpy as np
import pandas as pd

from labels import FERPLUS_COLUMNS, FERPLUS_DROPPED, MODEL_ORDER

RAW = Path(__file__).parent / "data" / "raw"
OUT = Path(__file__).parent / "data" / "ferplus.npz"
SPLITS = {"Training": "train", "PublicTest": "val", "PrivateTest": "test"}


def clean_votes(votes):
    """Votes (n, 10) in FERPLUS_COLUMNS order -> (keep, soft (n, 7) in MODEL_ORDER, hard, majority)."""
    v = np.asarray(votes, dtype=np.float64).copy()
    v[v <= 1] = 0  # single votes are noise
    total = v.sum(axis=1)
    top = v.max(axis=1)
    tied = (v == top[:, None]).sum(axis=1) > 1
    top_col = v.argmax(axis=1)
    dropped = np.isin(top_col, [FERPLUS_COLUMNS.index(c) for c in FERPLUS_DROPPED])
    ours = v[:, [FERPLUS_COLUMNS.index(c) for c in MODEL_ORDER]]
    ours_total = ours.sum(axis=1)
    keep = (total > 0) & ~tied & ~dropped & (ours_total > 0)
    soft = np.zeros_like(ours)
    soft[keep] = ours[keep] / ours_total[keep, None]
    hard = soft.argmax(axis=1)
    majority = keep & (top > 0.5 * total)
    return keep, soft.astype(np.float32), hard.astype(np.int8), majority


def main():
    pixels = pd.read_csv(RAW / "fer2013" / "fer2013.csv")
    votes = pd.read_csv(RAW / "fer2013new.csv")
    if len(pixels) != len(votes) or not (pixels["Usage"].values == votes["Usage"].values).all():
        sys.exit("fer2013.csv and fer2013new.csv do not line up row by row")
    keep, soft, hard, majority = clean_votes(votes[FERPLUS_COLUMNS].values)
    images = np.stack([np.array(p.split(), dtype=np.uint8).reshape(48, 48) for p in pixels["pixels"]])
    split = np.asarray(votes["Usage"].map(SPLITS).tolist(), dtype="U5")
    idx = np.nonzero(keep)[0]
    np.savez_compressed(
        OUT,
        images=images[idx], soft=soft[idx], hard=hard[idx], majority=majority[idx],
        split=split[idx], row=idx.astype(np.int32), labels=np.array(MODEL_ORDER),
    )
    print(f"kept {len(idx)} of {len(votes)} images -> {OUT}")
    for s in ("train", "val", "test"):
        m = split[idx] == s
        counts = np.bincount(hard[idx][m], minlength=7)
        print(f"{s:5} {m.sum():6}  majority {majority[idx][m].sum():6}  " +
              "  ".join(f"{n} {c}" for n, c in zip(MODEL_ORDER, counts)))


if __name__ == "__main__":
    main()
