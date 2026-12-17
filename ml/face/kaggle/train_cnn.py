"""Fine-tunes HSEmotion's mobilenet_7 on FER+ (and RAF-DB once added). Runs on Kaggle.

Inputs come from the private Kaggle dataset `empathos-face-data`: ferplus.npz (made by
prepare_ferplus.py), optionally rafdb.npz, mobilenet_7.h5 and face_common.py.
Only training and validation images are used here; the test images are never loaded.

Stage 1 trains the last two layers (`feats`, `emotion_preds`); stage 2 also trains the top of
the network at a lower rate. Batch-norm layers stay frozen. The best epoch by validation
macro-F1 is kept, and training stops when it has not improved for `patience` epochs.
Without a GPU the script does a short smoke run on a few hundred images (to catch mistakes
before spending GPU time).

Outputs (in /kaggle/working): model.keras, val_probs.npy, history.json, run.json.
"""
import glob
import json
import os
import sys
import time

import numpy as np
import tensorflow as tf
import keras

CONFIG = {
    "run": "ferplus-a",
    "datasets": ["ferplus"],
    "class_weight": "sqrt",   # none | sqrt (square root of inverse class frequency, capped)
    "stage1_epochs": 3,
    "stage2_epochs": 30,
    "unfreeze_from": "conv_dw_9",
    "lr1": 1e-3,
    "lr2": 1e-4,
    "batch": 64,
    "patience": 5,
    "grey_share": 0.2,        # colour images turned grey at random (FER+ is grey)
    "seed": 1,
}

DATA = next((os.path.dirname(p) for p in glob.glob("/kaggle/input/**/face_common.py", recursive=True)), None)
DATA = DATA or os.path.join(os.path.dirname(os.path.abspath(__file__)), "..")  # local smoke runs
sys.path.insert(0, DATA)
from face_common import MOBILENET_MEANS, MODEL_ORDER, scores  # noqa: E402

OUT = "/kaggle/working" if os.path.isdir("/kaggle/working") else os.path.join(DATA, "runs", CONFIG["run"])
os.makedirs(OUT, exist_ok=True)
GPU = bool(tf.config.list_physical_devices("GPU"))
SMOKE = not GPU
tf.keras.utils.set_random_seed(CONFIG["seed"])


def find(name):
    hits = glob.glob(os.path.join(DATA, "**", name), recursive=True) or glob.glob(os.path.join(DATA, "data", name))
    return hits[0] if hits else None


def load_split(split):
    """Images resized to 112x112 RGB uint8 (enough detail for 224 after augmentation), soft labels, hard labels."""
    xs, ys, hs = [], [], []
    for name in CONFIG["datasets"]:
        d = np.load(find(f"{name}.npz"))
        m = d["split"] == split
        imgs = d["images"][m]
        if imgs.ndim == 3:
            imgs = np.repeat(imgs[..., None], 3, axis=-1)
        imgs = tf.image.resize(imgs, (112, 112), method="bilinear").numpy().round().clip(0, 255).astype(np.uint8)
        xs.append(imgs); ys.append(d["soft"][m]); hs.append(d["hard"][m])
    x, y, h = np.concatenate(xs), np.concatenate(ys), np.concatenate(hs)
    if SMOKE:
        keep = np.random.default_rng(0).permutation(len(x))[: 512 if split == "train" else 256]
        x, y, h = x[keep], y[keep], h[keep]
    return x, y.astype(np.float32), h.astype(np.int64)


def class_weights(hard):
    counts = np.bincount(hard, minlength=7).astype(np.float64)
    if CONFIG["class_weight"] == "none":
        return np.ones(7, np.float32)
    w = np.sqrt(counts.max() / np.maximum(counts, 1))
    w = np.minimum(w, 10.0)
    return (w / (w * counts).sum() * counts.sum()).astype(np.float32)  # mean weight over images is 1


MEANS = tf.constant(MOBILENET_MEANS)


def to_input(x):
    """float 0-1 RGB at any size -> mobilenet_7 input (224, RGB 0-255 minus the means)."""
    x = tf.image.resize(x, (224, 224), method="bilinear")
    return x * 255.0 - MEANS


def augment(img, y, w):
    x = tf.image.convert_image_dtype(img, tf.float32)
    size = tf.cast(112 * tf.random.uniform([], 0.85, 1.0), tf.int32)       # crop and shift
    x = tf.image.random_crop(x, tf.stack([size, size, 3]))
    x = tf.image.random_flip_left_right(x)
    x = tf.image.random_brightness(x, 0.15)
    x = tf.image.random_contrast(x, 0.7, 1.3)
    x = tf.clip_by_value(x, 0.0, 1.0) ** tf.random.uniform([], 0.7, 1.4)    # gamma: light level
    if tf.random.uniform([]) < CONFIG["grey_share"]:
        x = tf.image.grayscale_to_rgb(tf.image.rgb_to_grayscale(x))
    if tf.random.uniform([]) < 0.3:                                          # low resolution
        small = tf.cast(tf.cast(size, tf.float32) * tf.random.uniform([], 0.4, 0.8), tf.int32)
        x = tf.image.resize(tf.image.resize(x, tf.stack([small, small])), tf.stack([size, size]))
    if tf.random.uniform([]) < 0.3:                                          # phone JPEG artefacts
        x = tf.image.random_jpeg_quality(tf.clip_by_value(x, 0.0, 1.0), 40, 95)
    return to_input(tf.clip_by_value(x, 0.0, 1.0)), y, w


rotate = keras.layers.RandomRotation(10 / 360, fill_mode="reflect")


def train_ds(x, y, h, weights):
    ds = tf.data.Dataset.from_tensor_slices((x, y, weights[h]))
    ds = ds.shuffle(len(x), seed=CONFIG["seed"], reshuffle_each_iteration=True)
    ds = ds.map(augment, num_parallel_calls=tf.data.AUTOTUNE).batch(CONFIG["batch"])
    ds = ds.map(lambda a, b, c: (rotate(a, training=True), b, c), num_parallel_calls=tf.data.AUTOTUNE)
    return ds.prefetch(tf.data.AUTOTUNE)


def plain_ds(x):
    return (tf.data.Dataset.from_tensor_slices(x)
            .map(lambda i: to_input(tf.image.convert_image_dtype(i, tf.float32)), num_parallel_calls=tf.data.AUTOTUNE)
            .batch(128).prefetch(tf.data.AUTOTUNE))


class KeepBest(keras.callbacks.Callback):
    """Validation macro-F1 after each epoch; keeps the best weights; stops after `patience` epochs without gain."""

    def __init__(self, xv, hv, stage, history, patience):
        super().__init__()
        self.xv, self.hv, self.stage, self.history, self.patience = xv, hv, stage, history, patience
        self.best, self.best_weights, self.wait = -1.0, None, 0

    def on_epoch_end(self, epoch, logs=None):
        probs = self.model.predict(plain_ds(self.xv), verbose=0)
        s = scores(self.hv, probs)
        self.history.append({"stage": self.stage, "epoch": epoch + 1, "loss": float(logs["loss"]),
                             "val_accuracy": s["accuracy"], "val_macro_f1": s["macro_f1"]})
        print(f"stage {self.stage} epoch {epoch + 1}: loss {logs['loss']:.4f}  val acc {s['accuracy']:.4f}  "
              f"val macro-F1 {s['macro_f1']:.4f}", flush=True)
        if s["macro_f1"] > self.best:
            self.best, self.best_weights, self.wait = s["macro_f1"], self.model.get_weights(), 0
        else:
            self.wait += 1
            if self.wait >= self.patience:
                self.model.stop_training = True

    def on_train_end(self, logs=None):
        if self.best_weights is not None:
            self.model.set_weights(self.best_weights)


def set_trainable(model, start):
    on = False
    for layer in model.layers:
        on = on or layer.name == start
        layer.trainable = on and not isinstance(layer, keras.layers.BatchNormalization)


def main():
    started = time.time()
    xt, yt, ht = load_split("train")
    xv, yv, hv = load_split("val")
    weights = class_weights(ht)
    print(f"GPU {GPU}  smoke {SMOKE}  train {len(xt)}  val {len(xv)}  weights {np.round(weights, 2).tolist()}", flush=True)
    model = keras.models.load_model(find("mobilenet_7.h5"), compile=False)
    history = []
    s0 = scores(hv, model.predict(plain_ds(xv), verbose=0))
    print(f"before training: val acc {s0['accuracy']:.4f}  val macro-F1 {s0['macro_f1']:.4f}", flush=True)
    ds = train_ds(xt, yt, ht, weights)
    loss = keras.losses.CategoricalCrossentropy()
    stages = [("feats", CONFIG["lr1"], 1 if SMOKE else CONFIG["stage1_epochs"]),
              (CONFIG["unfreeze_from"], CONFIG["lr2"], 1 if SMOKE else CONFIG["stage2_epochs"])]
    # One keeper for both stages, so stage 2 can never end below stage 1's best.
    keep = KeepBest(xv, hv, 1, history, CONFIG["patience"])
    for n, (start, lr, epochs) in enumerate(stages, 1):
        set_trainable(model, start)
        schedule = keras.optimizers.schedules.CosineDecay(lr, decay_steps=max(1, epochs * len(ds)), alpha=0.05)
        model.compile(optimizer=keras.optimizers.AdamW(schedule, weight_decay=1e-4), loss=loss)
        keep.stage, keep.wait = n, 0
        model.fit(ds, epochs=epochs, callbacks=[keep], verbose=2)
    probs = model.predict(plain_ds(xv), verbose=0)
    final = scores(hv, probs)
    model.save(os.path.join(OUT, "model.keras"))
    np.save(os.path.join(OUT, "val_probs.npy"), probs)
    json.dump(history, open(os.path.join(OUT, "history.json"), "w"), indent=1)
    json.dump({"config": CONFIG, "smoke": SMOKE, "gpu": GPU, "minutes": round((time.time() - started) / 60, 1),
               "class_weights": weights.tolist(), "before": s0, "val": final, "labels": MODEL_ORDER},
              open(os.path.join(OUT, "run.json"), "w"), indent=1)
    print(f"done in {(time.time() - started) / 60:.1f} min: val acc {final['accuracy']:.4f}  "
          f"val macro-F1 {final['macro_f1']:.4f}", flush=True)


if __name__ == "__main__":
    main()
