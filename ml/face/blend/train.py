"""Comparison models on MediaPipe blendshapes (+ head pose): a Random Forest and the design's MLP.

Trained on FER+ training reads (plain, mirrored, lighting-changed); chosen and compared on
validation images only. Validation scores are given two ways: on images where MediaPipe found
a face, and on all validation images with a missed face counted as wrong (what a user would get).

Run: python blend/train.py
"""
import json
import sys
from pathlib import Path

import numpy as np

HERE = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(HERE))
from face_common import scores  # noqa: E402

OUT = HERE / "runs" / "blend"
FEATURE_SETS = {"blendshapes": slice(0, 52), "blendshapes+pose": slice(0, 55)}


def load():
    d = np.load(HERE / "data" / "blend_ferplus.npz")
    return {k: d[k] for k in d.files}


def sqrt_weights(hard):
    counts = np.bincount(hard, minlength=7).astype(np.float64)
    w = np.minimum(np.sqrt(counts.max() / np.maximum(counts, 1)), 10.0)
    return w / (w * counts).sum() * counts.sum()


def train_mlp(xt, yt, ht, xv, hv, seed=1):
    import keras
    keras.utils.set_random_seed(seed)
    model = keras.Sequential([
        keras.Input((xt.shape[1],)),
        keras.layers.Dense(64, activation="relu"), keras.layers.Dropout(0.3),
        keras.layers.Dense(32, activation="relu"), keras.layers.Dropout(0.3),
        keras.layers.Dense(7, activation="softmax"),
    ])
    model.compile(optimizer=keras.optimizers.Adam(1e-3), loss="categorical_crossentropy")
    w = sqrt_weights(ht)[ht]
    best, best_w, wait = -1.0, None, 0
    for epoch in range(300):
        model.fit(xt, yt, sample_weight=w, batch_size=256, epochs=1, verbose=0, shuffle=True)
        f1 = scores(hv, model.predict(xv, verbose=0))["macro_f1"]
        if f1 > best:
            best, best_w, wait = f1, model.get_weights(), 0
        else:
            wait += 1
            if wait >= 20:
                break
    model.set_weights(best_w)
    return model, epoch + 1


def main():
    from sklearn.ensemble import RandomForestClassifier
    import joblib
    d = load()
    tr = (d["split"] == "train") & d["found"]
    va_all = d["split"] == "val"
    va = va_all & d["found"]
    OUT.mkdir(parents=True, exist_ok=True)
    found_rate = {s: float(d["found"][d["split"] == s].mean()) for s in ("train", "val", "test")}
    missed = {s: {str(c): int(((d["split"] == s) & ~d["found"] & (d["hard"] == c)).sum()) for c in range(7)}
              for s in ("val", "test")}
    results = {"found_rate": found_rate, "missed_per_class": missed}
    for name, cols in FEATURE_SETS.items():
        xt, xv = d["features"][tr][:, cols], d["features"][va][:, cols]
        mean, std = xt.mean(0), xt.std(0) + 1e-6
        xt_n, xv_n = (xt - mean) / std, (xv - mean) / std
        rf = RandomForestClassifier(n_estimators=400, min_samples_leaf=2, class_weight="balanced_subsample",
                                    n_jobs=4, random_state=1).fit(xt, d["hard"][tr])
        mlp, epochs = train_mlp(xt_n, d["soft"][tr], d["hard"][tr], xv_n, d["hard"][va])
        for model_name, probs in (("random_forest", rf.predict_proba(xv)), ("mlp", mlp.predict(xv_n, verbose=0))):
            s_found = scores(d["hard"][va], probs)
            # All validation images: a missed face counts as wrong (an impossible label, -1).
            all_probs = np.zeros((va_all.sum(), 7), np.float32)
            all_probs[d["found"][va_all]] = probs
            pred = np.where(d["found"][va_all], all_probs.argmax(1), -1)
            acc_all = float((pred == d["hard"][va_all]).mean())
            results[f"{model_name} / {name}"] = {"val_found_faces": s_found, "val_all_accuracy": acc_all}
            print(f"{model_name:13} {name:17} val (faces found) acc {s_found['accuracy']:.3f}  macro-F1 "
                  f"{s_found['macro_f1']:.3f}   val (all images) acc {acc_all:.3f}", flush=True)
        joblib.dump({"rf": rf, "mean": mean, "std": std, "cols": [cols.start, cols.stop]}, OUT / f"rf_{name}.joblib")
        mlp.save(OUT / f"mlp_{name}.keras")
        np.savez(OUT / f"norm_{name}.npz", mean=mean, std=std)
        results[f"mlp / {name}"]["epochs"] = epochs
    (OUT / "val_results.json").write_text(json.dumps(results, indent=1))
    print("faces found:", {k: f"{v:.1%}" for k, v in found_rate.items()})


if __name__ == "__main__":
    main()
