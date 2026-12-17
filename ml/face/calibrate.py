"""Temperature scaling and the "unsure" cut-off, both chosen on validation images only.

- Temperature T: minimises the negative log-likelihood of the validation labels for
  softmax(log(p) / T). T > 1 softens an over-confident model.
- Unsure cut-off: the smallest top probability (after T) at which the validation predictions
  kept are right at least TARGET of the time. Below it the app says "Not sure".

Run: python calibrate.py runs/<run>   (needs val_probs.npy from the training run)
"""
import json
import sys
from pathlib import Path

import numpy as np

TARGET = 0.90


def soften(probs, t):
    z = np.log(np.clip(probs, 1e-7, 1)) / t
    z -= z.max(axis=1, keepdims=True)
    e = np.exp(z)
    return e / e.sum(axis=1, keepdims=True)


def nll(probs, y):
    return float(-np.log(np.clip(probs[np.arange(len(y)), y], 1e-7, 1)).mean())


def fit_temperature(probs, y):
    grid = np.arange(0.5, 5.0001, 0.01)
    losses = [nll(soften(probs, t), y) for t in grid]
    return float(grid[int(np.argmin(losses))])


def ece(probs, y, bins=15):
    """Expected calibration error: how far confidence is from accuracy, averaged over confidence bins."""
    conf, pred = probs.max(1), probs.argmax(1)
    edges = np.linspace(0, 1, bins + 1)
    total = 0.0
    for lo, hi in zip(edges[:-1], edges[1:]):
        m = (conf > lo) & (conf <= hi)
        if m.any():
            total += m.mean() * abs((pred[m] == y[m]).mean() - conf[m].mean())
    return float(total)


def unsure_cutoff(probs, y, target=TARGET):
    conf, right = probs.max(1), probs.argmax(1) == y
    for t in np.arange(0.0, 1.0, 0.01):
        kept = conf >= t
        if kept.sum() >= 50 and right[kept].mean() >= target:
            return float(round(t, 2)), float(kept.mean())
    return 1.0, 0.0


def coverage_curve(probs, y):
    conf, right = probs.max(1), probs.argmax(1) == y
    return [{"cutoff": round(float(t), 2), "shown": float((conf >= t).mean()),
             "right_when_shown": float(right[conf >= t].mean()) if (conf >= t).any() else None}
            for t in np.arange(0.2, 0.96, 0.05)]


def main(run):
    run = Path(run)
    here = Path(__file__).parent
    d = np.load(here / "data" / "ferplus.npz")
    y = d["hard"][d["split"] == "val"].astype(int)
    probs = np.load(run / "val_probs.npy")
    assert len(probs) == len(y), "val_probs.npy does not match the validation images"
    t = fit_temperature(probs, y)
    cal = soften(probs, t)
    cutoff, shown = unsure_cutoff(cal, y)
    out = {"temperature": t, "target_right_when_shown": TARGET, "unsure_cutoff": cutoff, "val_shown_share": shown,
           "val_nll_before": nll(probs, y), "val_nll_after": nll(cal, y),
           "val_ece_before": ece(probs, y), "val_ece_after": ece(cal, y), "curve": coverage_curve(cal, y)}
    (run / "calibration.json").write_text(json.dumps(out, indent=1))
    print(f"T {t:.2f}  ECE {out['val_ece_before']:.3f} -> {out['val_ece_after']:.3f}  "
          f"unsure below {cutoff:.2f} (shown on {shown:.0%} of validation images)")


if __name__ == "__main__":
    main(sys.argv[1])
