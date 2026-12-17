# Face emotion model: evaluation report (FER+ stage)

Status: **FER+ only.** RAF-DB has been requested. When it arrives, the final model is trained on FER+ and RAF-DB
together from the original HSEmotion weights. This report is then redone with RAF-DB's colour test images and its
per-group (race, gender, age) results. All numbers below come from greyscale FER+ images.

## 1. Setup

| | |
|---|---|
| Base model | HSEmotion `mobilenet_7` (EmotiEffLib, Apache-2.0), MobileNet v1, 224×224 RGB, 3.49 M parameters |
| Classes (7) | anger, disgust, fear, happiness, neutral, sadness, surprise |
| Data | FER2013 images with FER+ annotator votes (10 per image) |
| Label cleaning | votes ≤ 1 removed; images whose top vote is contempt, unknown or not-a-face are dropped, as are ties; soft labels over the 7 classes |
| Splits | the official ones: Training → train (26,778), PublicTest → validation (3,372), PrivateTest → **test (3,350)** |
| "Majority" subset | test images where the winning emotion has more than half the votes (3,137 of 3,350) |
| Training | Kaggle GPU (P100/T4). Stage 1: head only, lr 1e-3; stage 2: unfreeze from `conv_dw_9`, lr 1e-4, AdamW + cosine. Soft-label cross-entropy, sqrt inverse class-frequency weights. Augmentation: crop, flip, brightness, contrast, gamma, greyscale, low resolution, JPEG, rotation |
| Model choice | three runs, chosen **on validation only** (§2). The test set was used once, after every choice was made |

## 2. Model selection (validation set)

| Run | Change | Val accuracy | Val macro-F1 | Fear recall | Sadness recall | Disgust recall |
|---|---|---|---|---|---|---|
| **A (chosen)** | sqrt class weights, unfreeze from `conv_dw_9` | 0.869 | 0.813 | **0.77** | **0.80** | **0.65** |
| B | no class weights | 0.876 | 0.814 | 0.63 | 0.67 | 0.58 |
| C | as A, unfreeze from `conv_dw_6`, longer | 0.872 | 0.812 | 0.74 | 0.76 | 0.65 |

All three score about the same overall. A was picked because it recognises the rarer, harder emotions best, which
matters more in a wellbeing app than one point of overall accuracy on mostly neutral and happy faces.

## 3. Test results (FER+ PrivateTest, 3,350 images, 95% bootstrap ranges)

| Model | Images | Accuracy | Macro-F1 | Majority subset: accuracy | Majority subset: macro-F1 |
|---|---|---|---|---|---|
| HSEmotion `mobilenet_7`, untouched | all | 0.553 (0.536–0.569) | 0.457 (0.439–0.474) | 0.574 | 0.470 |
| **Fine-tuned `mobilenet_7` (ours)** | all | **0.859 (0.846–0.870)** | **0.768 (0.735–0.797)** | **0.882** (0.871–0.894) | **0.803** (0.766–0.835) |
| Blendshapes + head pose, Random Forest | faces MediaPipe found (92.8%) | 0.764 (0.749–0.778) | 0.618 (0.573–0.658) | 0.782 | 0.641 |
| Blendshapes + head pose, MLP | faces MediaPipe found | 0.719 (0.704–0.734) | 0.544 (0.508–0.578) | 0.738 | 0.564 |
| Fine-tuned, same images as the blendshape models | faces MediaPipe found | 0.868 (0.857–0.879) | 0.776 (0.742–0.805) | 0.891 | 0.816 |

- **Validation vs test:** test accuracy 0.859 against 0.869 on validation, so the tuning didn't overfit to validation.
  Macro-F1 falls more (0.813 → 0.768), mostly through fear and disgust (§4).
- **Fine-tuning vs untouched:** fine-tuning adds about 30 points of accuracy. The untouched model was trained on
  AffectNet colour photos, so it is a poor fit for FER+ greyscale images. It over-predicts fear and disgust and
  misses neutral (recall 0.39).
- **Blendshapes vs the CNN:** compared on the same images, the CNN is 10 points more accurate than the Random Forest,
  and macro-F1 is 0.16 higher. The blendshapes lose most on sadness (recall 0.34), anger (0.49) and fear (0.31): those
  differences are subtle in the 52 blendshape scores. The comparison supports using the CNN.

## 4. Per-class results, fine-tuned model, test set (all 3,350 images)

| | anger | disgust | fear | happiness | neutral | sadness | surprise |
|---|---|---|---|---|---|---|---|
| Images | 316 | **22** | 92 | 909 | 1,166 | 424 | 421 |
| Precision | 0.86 | 0.48 | 0.65 | 0.95 | 0.88 | 0.69 | 0.85 |
| Recall | 0.81 | 0.55 | 0.58 | 0.95 | 0.85 | 0.78 | 0.90 |
| F1 | 0.83 | 0.51 | 0.61 | 0.95 | 0.87 | 0.73 | 0.87 |

Confusion matrix, rows = true emotion, columns = predicted (same order):

```
             ang  dis  fea  hap  neu  sad  sur
anger        256    6    3    8   26   10    7
disgust        5   12    1    0    0    3    1
fear           2    1   53    0    6    8   22
happiness      8    1    1  859   17    5   18
neutral       13    1    6   22  989  118   17
sadness       11    4    3    8   67  330    1
surprise       4    0   14   11   14    1  377
```

Image files: `runs/ferplus-a/test/confusion_*.png`.

**The weak points:**
- **Disgust has only 22 test images**, so its scores are very uncertain: one image changes recall by 4.5 points.
  The training set has only 175 disgust images. Treat disgust as unreliable until RAF-DB (which has more) is added.
- **Fear** (recall 0.58) is mostly mistaken for surprise (22 of 92). The two share wide eyes and an open mouth.
  Validation fear recall was 0.77, so the test number is the more honest one.
- **Neutral vs sadness** is the largest error by count: 118 neutral faces are read as sad and 67 sad faces as neutral.
  In the app this is the error that matters most, so the unsure cut-off (§5) and the smoothing over several seconds
  (Phase 6) are there to damp it.

## 5. Calibration and the "not sure" answer

The model's probabilities were made honest with one temperature (T = 0.66), fitted on validation.

| | Before | After |
|---|---|---|
| Expected calibration error, validation | 0.066 | 0.019 |
| Expected calibration error, **test** | 0.054 | **0.016** |

When the top probability is below **0.57**, the app shows "not sure" instead of an emotion. That cut-off was chosen on
validation so that shown answers are right 90% of the time.

| On the test set | |
|---|---|
| Images where an emotion is shown | 91.9% |
| Right when shown | 89.0% (target 90%, set on validation) |

Validation coverage curve (cut-off → share shown → right when shown): 0.5 → 97% → 88.2%; 0.6 → 89% → 91.0%;
0.7 → 81% → 94.1%; 0.8 → 72% → 96.6%; 0.9 → 60% → 98.7%.

## 6. Robustness (test images, altered)

| Condition | Untouched: accuracy | Fine-tuned: accuracy | Fine-tuned: macro-F1 |
|---|---|---|---|
| Clean | 0.553 | 0.859 | 0.768 |
| Darker | 0.509 | **0.862** | 0.778 |
| JPEG quality 30 | 0.424 | 0.781 | 0.691 |
| Low resolution | 0.491 | 0.682 | 0.507 |
| Blurred | 0.499 | 0.657 | 0.430 |

- Darker images cost nothing and heavy JPEG compression costs about 8 points.
- **Blur and low resolution are real weaknesses** (−18 to −20 points). FER+ faces are already only 48×48, so these
  tests are harsh. A phone's front camera gives far more detail, but the app will still check each frame for blur,
  face size and lighting before reading it (Phase 6), and say "hold still" or "move closer" instead of guessing.

## 7. Phone model (Phase 5)

- **Format:** TFLite, fp16 weights (about 7 MB). The input is a 224×224 RGB face crop, values 0–255. The mean
  subtraction and the temperature are inside the model, so the app only crops, resizes and reads 7 probabilities.
- **Parity:** the export is refused unless the TFLite model gives the same top answer as Keras on at least 99% of
  the test images. **Result: the fp16 model (6.9 MB) gives the same top answer on 99.88% of the 3,350 test images**
  (4 differ). The largest probability difference is 0.024. fp32 was not needed.
- **On-phone check:** 24 sample faces with their expected outputs (`parity_samples.npz`) are used by a test on the
  device.

## 8. Not covered yet, and limits

- **Fairness by race, gender and age:** FER+ has no such labels. RAF-DB has them; that breakdown comes with the
  RAF-DB run.
- **Colour images:** FER+ is greyscale. The model was trained with greyscale and colour-style augmentation, but colour
  performance can only be measured on RAF-DB.
- **Real use is harder than a benchmark:** benchmark faces are posed or acted, and mostly frontal. Real expressions in
  a quiet moment are subtler. Results in the app are labelled **"Indicative only, not a diagnosis"**.
- **Glasses, beards, head angle:** not measured separately. A small volunteer check is planned (§9).

## 9. Volunteer check (after Phase 8)

With consent, 5–10 volunteers of different skin tones, with and without glasses. Each acts the 7 emotions plus a
relaxed face, in good light and in dim light, frontal and at about 30°. Record only the app's answer and the intended
emotion, never the video. Report how often they agree, per condition. This is a sanity check, not a benchmark.

## 10. Cost

Kaggle GPU: run A 40 min, B 37 min, C 27 min, about **1.7 hours** of the 30-hour weekly quota. The blendshape
feature extraction and every evaluation ran locally on CPU.
