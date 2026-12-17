"""The single test run (Phase 4): every model on the FER+ test images, written to REPORT data.

Models: the untouched HSEmotion mobilenet_7, our fine-tuned model (calibrated), and the
blendshape Random Forest and MLP. Run this once, after all choices are made on validation.

Run: python evaluate.py runs/<run>
"""
import json
import sys
from pathlib import Path

import numpy as np

from calibrate import ece, soften
from face_common import MODEL_ORDER, predict, scores

HERE = Path(__file__).parent
RNG = np.random.default_rng(7)


def bootstrap(y, probs, n=1000):
    """95% range of accuracy and macro-F1 over resampled test sets."""
    from sklearn.metrics import f1_score
    pred = probs.argmax(1)
    acc, f1 = [], []
    for _ in range(n):
        i = RNG.integers(0, len(y), len(y))
        acc.append((pred[i] == y[i]).mean())
        f1.append(f1_score(y[i], pred[i], labels=range(7), average="macro", zero_division=0))
    return {"accuracy_95": [float(np.percentile(acc, 2.5)), float(np.percentile(acc, 97.5))],
            "macro_f1_95": [float(np.percentile(f1, 2.5)), float(np.percentile(f1, 97.5))]}


def full_scores(y, probs):
    s = scores(y, probs)
    s.update(bootstrap(y, probs))
    s["confusion"] = confusion(y, probs).tolist()
    return s


def confusion(y, probs):
    m = np.zeros((7, 7), int)
    for t, p in zip(y, probs.argmax(1)):
        m[t, p] += 1
    return m


def plot_confusion(m, title, path):
    import matplotlib
    matplotlib.use("Agg")
    import matplotlib.pyplot as plt
    share = m / np.maximum(m.sum(1, keepdims=True), 1)
    fig, ax = plt.subplots(figsize=(6.4, 5.6))
    ax.imshow(share, cmap="Blues", vmin=0, vmax=1)
    ax.set_xticks(range(7), MODEL_ORDER, rotation=40, ha="right")
    ax.set_yticks(range(7), [f"{n} ({m[i].sum()})" for i, n in enumerate(MODEL_ORDER)])
    for i in range(7):
        for j in range(7):
            ax.text(j, i, f"{share[i, j]:.0%}", ha="center", va="center", fontsize=8,
                    color="white" if share[i, j] > 0.55 else "#1d2530")
    ax.set_xlabel("Predicted"); ax.set_ylabel("True label (test images)"); ax.set_title(title, fontsize=10)
    fig.tight_layout(); fig.savefig(path, dpi=150); plt.close(fig)


def degrade(images, kind):
    """Harder copies of the test images: darker, blurred, heavy JPEG, low resolution."""
    import cv2
    out = []
    for g in images:
        if kind == "darker":
            x = ((g / 255.0) ** 1.8 * 0.8 * 255).astype(np.uint8)
        elif kind == "blurred":
            x = cv2.GaussianBlur(g, (0, 0), 1.5)
        elif kind == "jpeg q30":
            x = cv2.imdecode(cv2.imencode(".jpg", g, [cv2.IMWRITE_JPEG_QUALITY, 30])[1], cv2.IMREAD_UNCHANGED)
        else:  # low resolution
            x = cv2.resize(cv2.resize(g, (19, 19), interpolation=cv2.INTER_AREA), g.shape[::-1], interpolation=cv2.INTER_LINEAR)
        out.append(x)
    return np.stack(out)


def main(run):
    import keras
    run = Path(run)
    cal = json.loads((run / "calibration.json").read_text())
    d = np.load(HERE / "data" / "ferplus.npz")
    te = d["split"] == "test"
    x, y, maj = d["images"][te], d["hard"][te].astype(int), d["majority"][te]
    results = {"test_images": int(te.sum()), "majority_images": int(maj.sum()), "calibration": cal, "models": {}}

    def report(name, probs, mask=None):
        m = np.ones(len(y), bool) if mask is None else mask
        r = {"all": full_scores(y[m], probs[m]), "majority": full_scores(y[m & maj], probs[m & maj])}
        results["models"][name] = r
        print(f"{name:42} all: acc {r['all']['accuracy']:.3f} F1 {r['all']['macro_f1']:.3f}   "
              f"majority: acc {r['majority']['accuracy']:.3f} F1 {r['majority']['macro_f1']:.3f}", flush=True)
        return r

    base = keras.models.load_model(HERE / "data" / "models" / "mobilenet_7.h5", compile=False)
    p_base = predict(base, x)
    report("HSEmotion mobilenet_7, untouched", p_base)
    tuned = keras.models.load_model(run / "model.keras", compile=False)
    p_raw = predict(tuned, x)
    p_tuned = soften(p_raw, cal["temperature"])
    report("Fine-tuned mobilenet_7 (ours)", p_tuned)
    results["calibration_test"] = {"ece_before": ece(p_raw, y), "ece_after": ece(p_tuned, y)}
    conf = p_tuned.max(1)
    shown = conf >= cal["unsure_cutoff"]
    results["unsure_test"] = {"cutoff": cal["unsure_cutoff"], "shown_share": float(shown.mean()),
                              "right_when_shown": float((p_tuned.argmax(1) == y)[shown].mean())}

    # Blendshape models: on images where MediaPipe found a face, and on all images (missed = wrong).
    import joblib
    b = np.load(HERE / "data" / "blend_ferplus.npz")
    bt = b["split"] == "test"
    order = np.argsort(b["index"][bt])
    feats, found = b["features"][bt][order], b["found"][bt][order]
    assert (b["index"][bt][order] == np.nonzero(te)[0]).all()
    blend_val = json.loads((HERE / "runs" / "blend" / "val_results.json").read_text())
    best_set = max(("blendshapes", "blendshapes+pose"),
                   key=lambda s: blend_val[f"mlp / {s}"]["val_found_faces"]["macro_f1"])
    results["blend_feature_set"] = best_set
    rf = joblib.load(HERE / "runs" / "blend" / f"rf_{best_set}.joblib")
    cols = slice(*rf["cols"])
    mlp = keras.models.load_model(HERE / "runs" / "blend" / f"mlp_{best_set}.keras", compile=False)
    for name, fn in (("Blendshapes: Random Forest", lambda f: rf["rf"].predict_proba(f)),
                     ("Blendshapes: MLP (design D8)", lambda f: mlp.predict((f - rf["mean"]) / rf["std"], verbose=0))):
        probs = np.zeros((len(y), 7), np.float32)
        probs[found] = fn(feats[found][:, cols])
        report(f"{name}, faces found", probs, found)
        miss = probs.copy(); miss[~found] = 0  # an all-zero row never matches the label
        acc_all = float(((miss.argmax(1) == y) & found).mean())
        results["models"][f"{name}, faces found"]["all_images_accuracy"] = acc_all
    report("Fine-tuned mobilenet_7, same images as blendshapes", p_tuned, found)
    results["blend_found_share_test"] = float(found.mean())

    # Robustness: the fine-tuned and untouched models on harder copies of the test images.
    results["robustness"] = {}
    for kind in ("darker", "blurred", "jpeg q30", "low resolution"):
        xd = degrade(x, kind)
        results["robustness"][kind] = {
            "untouched": scores(y, predict(base, xd)),
            "fine_tuned": scores(y, soften(predict(tuned, xd), cal["temperature"])),
        }
        r = results["robustness"][kind]
        print(f"  {kind:15} untouched acc {r['untouched']['accuracy']:.3f}   fine-tuned acc {r['fine_tuned']['accuracy']:.3f}",
              flush=True)

    out = run / "test"
    out.mkdir(exist_ok=True)
    for name, r in results["models"].items():
        slug = name.split(",")[0].lower().replace(" ", "_").replace(":", "").replace("(", "").replace(")", "")
        if "same images" in name:
            continue
        plot_confusion(np.array(r["all"]["confusion"]), f"{name}: FER+ test", out / f"confusion_{slug}.png")
    (out / "results.json").write_text(json.dumps(results, indent=1))
    print(f"-> {out / 'results.json'}")


if __name__ == "__main__":
    main(sys.argv[1])
