"""The untouched HSEmotion mobilenet_7 on FER+ validation images, with a few image preparations.

Finds the preparation the model was trained with (the one that scores clearly best), before
any training. Validation images only; the test images are not touched here.

Run: python check_hse.py
"""
import json
from pathlib import Path

import numpy as np

from face_common import MOBILENET_MEANS, predict, scores

HERE = Path(__file__).parent


def main():
    import keras
    d = np.load(HERE / "data" / "ferplus.npz")
    val = d["split"] == "val"
    x, y = d["images"][val], d["hard"][val]
    model = keras.models.load_model(HERE / "data" / "models" / "mobilenet_7.h5", compile=False)
    results = {}
    for name, means in (("means as in the example", MOBILENET_MEANS), ("means reversed", MOBILENET_MEANS[::-1])):
        for crop in (1.0, 0.9, 0.8):
            s = scores(y, predict(model, x, crop, means))
            key = f"{name}, crop {crop:.1f}"
            results[key] = s
            print(f"{key:34} accuracy {s['accuracy']:.3f}  macro-F1 {s['macro_f1']:.3f}", flush=True)
    (HERE / "runs").mkdir(exist_ok=True)
    (HERE / "runs" / "hse_check_val.json").write_text(json.dumps(results, indent=2))


if __name__ == "__main__":
    main()
