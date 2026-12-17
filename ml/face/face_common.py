"""Image preparation and metrics shared by the local scripts and the Kaggle training script.

Kept free of local imports so the Kaggle run can import it from the private dataset.
"""
import numpy as np

MODEL_ORDER = ["anger", "disgust", "fear", "happiness", "neutral", "sadness", "surprise"]
MOBILENET_MEANS = np.array([103.939, 116.779, 123.68], dtype=np.float32)
INPUT_SIZE = 224


def to_rgb(images):
    """uint8 (n, h, w) grey or (n, h, w, 3) RGB -> (n, h, w, 3)."""
    images = np.asarray(images)
    return np.repeat(images[..., None], 3, axis=-1) if images.ndim == 3 else images


def centre_crop(images, keep):
    """Keep the central `keep` share of each side (1.0 = the whole image)."""
    if keep >= 1:
        return images
    h, w = images.shape[1:3]
    ch, cw = round(h * keep), round(w * keep)
    y, x = (h - ch) // 2, (w - cw) // 2
    return images[:, y:y + ch, x:x + cw]


def prepare(images, crop=1.0, means=MOBILENET_MEANS):
    """uint8 face images -> mobilenet_7 input: RGB, 224x224 (bilinear), 0-255 minus the means."""
    import tensorflow as tf
    x = centre_crop(to_rgb(images), crop)
    x = tf.image.resize(tf.cast(x, tf.float32), (INPUT_SIZE, INPUT_SIZE), method="bilinear")
    return (x - means).numpy()


def predict(model, images, crop=1.0, means=MOBILENET_MEANS, batch=128):
    out = [model.predict(prepare(images[i:i + batch], crop, means), verbose=0) for i in range(0, len(images), batch)]
    return np.concatenate(out)


def scores(y_true, probs):
    """Accuracy, macro-F1 and per-class precision/recall/F1 for hard labels."""
    from sklearn.metrics import accuracy_score, f1_score, precision_recall_fscore_support
    y_pred = np.asarray(probs).argmax(axis=1)
    p, r, f, n = precision_recall_fscore_support(y_true, y_pred, labels=range(7), zero_division=0)
    return {
        "accuracy": float(accuracy_score(y_true, y_pred)),
        "macro_f1": float(f1_score(y_true, y_pred, labels=range(7), average="macro", zero_division=0)),
        "per_class": {MODEL_ORDER[i]: {"precision": float(p[i]), "recall": float(r[i]), "f1": float(f[i]), "n": int(n[i])}
                      for i in range(7)},
    }
