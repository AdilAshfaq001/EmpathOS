"""How big should the phone's face crop be? (Phase 6)

The app finds the face with MediaPipe's BlazeFace and cuts a square around its box. The model
learned on whole FER+ images, so the crop should cover what a FER+ image covers. This runs
BlazeFace on FER+ validation images (padded, so the face isn't at the border) and reports
image side / BlazeFace box side. Validation only; the test set is not touched.

Run: python crop_scale.py <path to blaze_face_short_range.tflite>
"""
import sys
from pathlib import Path

import cv2
import mediapipe as mp
import numpy as np

HERE = Path(__file__).parent


def main(model_path):
    d = np.load(HERE / "data" / "ferplus.npz")
    val = np.where(d["split"] == "val")[0][:1500]
    images = d["images"][val]  # load once (each d["images"] reads the whole array again)
    opts = mp.tasks.vision.FaceDetectorOptions(
        base_options=mp.tasks.BaseOptions(model_asset_path=model_path), min_detection_confidence=0.5)
    ratios = []
    with mp.tasks.vision.FaceDetector.create_from_options(opts) as det:
        for img in images:
            if img.ndim == 3:
                img = img[..., 0]
            big = cv2.resize(img, (192, 192), interpolation=cv2.INTER_CUBIC)
            pad = cv2.copyMakeBorder(big, 96, 96, 96, 96, cv2.BORDER_REPLICATE)
            rgb = np.ascontiguousarray(np.stack([pad] * 3, -1))
            found = det.detect(mp.Image(image_format=mp.ImageFormat.SRGB, data=rgb)).detections
            if not found:
                continue
            b = max(found, key=lambda f: f.bounding_box.width * f.bounding_box.height).bounding_box
            ratios.append(192 / max(b.width, b.height))
    r = np.array(ratios)
    print(f"found {len(r)} of {len(val)}; image side / box side: median {np.median(r):.3f}, "
          f"quartiles {np.percentile(r, 25):.3f}-{np.percentile(r, 75):.3f}")


if __name__ == "__main__":
    main(sys.argv[1])
