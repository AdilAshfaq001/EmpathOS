"""MediaPipe blendshapes (52) + head pose (yaw, pitch, roll) for every FER+ image -> data/blend_ferplus.npz.

Training images are read three times: as they are, mirrored, and with a random lighting and
blur change (seeded), so the comparison model sees the variety a phone camera gives.
Validation and test images are read once, unchanged. FER's 48x48 images are upscaled to 256
(bicubic) first; MediaPipe misses many faces at the original size.

Run: python blend/extract.py   (about 10-15 minutes on 3 processes)
"""
import math
import zlib
import sys
from concurrent.futures import ProcessPoolExecutor
from pathlib import Path

import numpy as np

HERE = Path(__file__).resolve().parent.parent
MODEL = HERE / "data" / "models" / "face_landmarker.task"
OUT = HERE / "data" / "blend_ferplus.npz"
VARIANTS = {"train": ("plain", "mirror", "light"), "val": ("plain",), "test": ("plain",)}
N_FEATURES = 55

_landmarker = None


def _get_landmarker():
    global _landmarker
    if _landmarker is None:
        from mediapipe.tasks.python import BaseOptions, vision
        opts = vision.FaceLandmarkerOptions(
            base_options=BaseOptions(model_asset_path=str(MODEL)), running_mode=vision.RunningMode.IMAGE,
            num_faces=1, output_face_blendshapes=True, output_facial_transformation_matrixes=True,
            min_face_detection_confidence=0.3, min_face_presence_confidence=0.3)
        _landmarker = vision.FaceLandmarker.create_from_options(opts)
    return _landmarker


def pose_degrees(matrix):
    """Yaw, pitch, roll (degrees) from MediaPipe's 4x4 face transformation matrix."""
    r = np.asarray(matrix)[:3, :3]
    pitch = math.degrees(math.atan2(r[2, 1], r[2, 2]))
    yaw = math.degrees(math.asin(max(-1.0, min(1.0, -r[2, 0]))))
    roll = math.degrees(math.atan2(r[1, 0], r[0, 0]))
    return yaw, pitch, roll


def vary(grey, variant, rng):
    import cv2
    if variant == "mirror":
        return grey[:, ::-1]
    if variant == "light":
        x = grey.astype(np.float32) / 255
        x = np.clip(x ** rng.uniform(0.6, 1.6), 0, 1)               # gamma: darker or brighter
        x = np.clip((x - 0.5) * rng.uniform(0.7, 1.3) + 0.5 + rng.uniform(-0.1, 0.1), 0, 1)
        x = (x * 255).astype(np.uint8)
        sigma = rng.uniform(0, 1.2)
        return cv2.GaussianBlur(x, (0, 0), sigma) if sigma > 0.3 else x
    return grey


def features(grey):
    """One grey face image -> 55 numbers, or None when no face is found."""
    import cv2
    import mediapipe as mp
    big = cv2.resize(np.ascontiguousarray(grey), (256, 256), interpolation=cv2.INTER_CUBIC)
    rgb = np.ascontiguousarray(np.repeat(big[..., None], 3, axis=-1))
    r = _get_landmarker().detect(mp.Image(image_format=mp.ImageFormat.SRGB, data=rgb))
    if not r.face_blendshapes:
        return None
    bs = [c.score for c in r.face_blendshapes[0]]
    return np.array(bs + list(pose_degrees(r.facial_transformation_matrixes[0])), dtype=np.float32)


def work(job):
    images, rows, variant, seed = job
    rng = np.random.default_rng(seed)
    out = np.zeros((len(images), N_FEATURES), np.float32)
    found = np.zeros(len(images), bool)
    for i, g in enumerate(images):
        f = features(vary(g, variant, rng))
        if f is not None:
            out[i], found[i] = f, True
    return rows, variant, out, found


def main(processes=3, chunk=500):
    d = np.load(HERE / "data" / "ferplus.npz")
    jobs = []
    for split, variants in VARIANTS.items():
        idx = np.nonzero(d["split"] == split)[0]
        for v in variants:
            for k in range(0, len(idx), chunk):
                rows = idx[k:k + chunk]
                jobs.append((d["images"][rows], rows, v, zlib.crc32(f"{split}-{v}-{k}".encode())))
    feats, found, rows_all, variant_all = [], [], [], []
    with ProcessPoolExecutor(processes) as pool:
        for n, (rows, v, f, ok) in enumerate(pool.map(work, jobs), 1):
            feats.append(f); found.append(ok); rows_all.append(rows); variant_all += [v] * len(rows)
            print(f"{n}/{len(jobs)} chunks", flush=True)
    rows = np.concatenate(rows_all)
    np.savez_compressed(OUT, features=np.concatenate(feats), found=np.concatenate(found), index=rows,
                        variant=np.array(variant_all, dtype="U6"), split=d["split"][rows], hard=d["hard"][rows],
                        soft=d["soft"][rows])
    ok = np.concatenate(found)
    print(f"faces found in {ok.mean():.1%} of {len(ok)} reads -> {OUT}")


if __name__ == "__main__":
    main(int(sys.argv[1]) if len(sys.argv) > 1 else 3)
