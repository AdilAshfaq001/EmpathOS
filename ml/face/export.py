"""Phase 5: the fine-tuned model -> TFLite for the phone, plus its settings and parity samples.

The exported model takes a 224x224 RGB face crop with values 0-255 (float32) and returns the
7 calibrated probabilities in MODEL_ORDER. The mean subtraction and the temperature are inside
the model, so the app only crops, resizes and reads 7 numbers.

Checks (the export fails loudly if they don't hold):
- TFLite and Keras give the same top label on at least 99% of FER+ test images.
- labels.json lists the labels in the model's output order.

Run: python export.py runs/<run> [fp16|fp32]
"""
import json
import sys
from pathlib import Path

import numpy as np

from calibrate import soften
from face_common import MOBILENET_MEANS, MODEL_ORDER, centre_crop, to_rgb

HERE = Path(__file__).parent


def wrapped(model, temperature):
    """Means in, temperature out, built from keras.ops (Lambda layers lost the output shape on export)."""
    import keras
    from keras import ops
    inp = keras.Input((224, 224, 3), name="face_rgb_0_255")
    p = model(inp - ops.convert_to_tensor(MOBILENET_MEANS, "float32"))
    if isinstance(p, (list, tuple)):  # the saved model returns its one output in a list
        p = p[0]
    z = ops.log(ops.clip(p, 1e-7, 1.0)) / temperature
    out = keras.layers.Softmax(name="emotion_probs")(z)
    return keras.Model(inp, out)


def to_224(images):
    import tensorflow as tf
    return tf.image.resize(tf.cast(centre_crop(to_rgb(images), 1.0), tf.float32), (224, 224), method="bilinear").numpy()


def run_tflite(path, x):
    import tensorflow as tf
    it = tf.lite.Interpreter(model_path=str(path))
    it.allocate_tensors()
    i, o = it.get_input_details()[0]["index"], it.get_output_details()[0]["index"]
    out = []
    for row in x:
        it.set_tensor(i, row[None].astype(np.float32))
        it.invoke()
        out.append(it.get_tensor(o)[0])
    return np.array(out)


def main(run, precision="fp16"):
    import keras
    import tensorflow as tf
    run = Path(run)
    cal = json.loads((run / "calibration.json").read_text())
    model = keras.models.load_model(run / "model.keras", compile=False)
    full = wrapped(model, cal["temperature"])
    conv = tf.lite.TFLiteConverter.from_keras_model(full)
    if precision == "fp16":
        conv.optimizations = [tf.lite.Optimize.DEFAULT]
        conv.target_spec.supported_types = [tf.float16]
    out = run / "export"
    out.mkdir(exist_ok=True)
    tfl = out / "face_emotion.tflite"
    tfl.write_bytes(conv.convert())

    d = np.load(HERE / "data" / "ferplus.npz")
    te = d["split"] == "test"
    x = to_224(d["images"][te])
    # Reference: the original Keras model plus the temperature in numpy, independent of the wrapper.
    k = soften(np.asarray(model.predict(x - np.array(MOBILENET_MEANS, np.float32), batch_size=128, verbose=0)).reshape(-1, 7),
               cal["temperature"])
    t = run_tflite(tfl, x)
    agree = float((k.argmax(1) == t.argmax(1)).mean())
    max_diff = float(np.abs(k - t).max())
    print(f"{precision}: {tfl.stat().st_size / 1e6:.1f} MB, top label agrees on {agree:.2%} of test images, "
          f"largest probability difference {max_diff:.4f}")
    if agree < 0.99:
        sys.exit("TFLite and Keras disagree on more than 1% of test images: not exported")

    # A few samples with expected outputs, for the on-phone parity test.
    pick = np.random.default_rng(3).choice(len(x), 24, replace=False)
    np.savez_compressed(out / "parity_samples.npz", inputs=x[pick].round().astype(np.uint8), expected=t[pick])
    settings = {
        "labels": MODEL_ORDER,
        "input": {"size": 224, "colour": "RGB", "range": "0-255 float32", "crop": "face box, no extra margin"},
        "temperature": cal["temperature"],
        "unsure_cutoff": cal["unsure_cutoff"],
        "precision": precision,
        "parity": {"top_label_agreement": agree, "max_probability_difference": max_diff},
        "source": "HSEmotion mobilenet_7 (EmotiEffLib, Apache-2.0) fine-tuned by EmpathOS",
    }
    (out / "labels.json").write_text(json.dumps(settings, indent=1))
    print(f"-> {out}")


if __name__ == "__main__":
    main(sys.argv[1], sys.argv[2] if len(sys.argv) > 2 else "fp16")
