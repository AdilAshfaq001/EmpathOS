"""The 7 emotion labels, in one place.

MODEL_ORDER is the output order of HSEmotion's mobilenet_7 (EmotiEffLib, idx_to_class for
"_7" models). We keep that order for every model we train, so the pretrained head is reused
as is. The app maps labels by name (see the exported labels.json), never by position.
"""

# Output order of mobilenet_7 and of every model trained here.
MODEL_ORDER = ["anger", "disgust", "fear", "happiness", "neutral", "sadness", "surprise"]

# Order used in the design document (section 5.1) and in the app's breakdown.
EMPATHOS_ORDER = ["neutral", "happiness", "sadness", "anger", "fear", "disgust", "surprise"]

# FER+ vote columns (fer2013new.csv), in file order.
FERPLUS_COLUMNS = [
    "neutral", "happiness", "surprise", "sadness", "anger", "disgust", "fear",
    "contempt", "unknown", "NF",
]
# Columns that are not one of our 7 labels: an image whose top vote is one of these is dropped.
FERPLUS_DROPPED = ["contempt", "unknown", "NF"]

# The mean subtracted per channel before mobilenet_7 (EmotiEffLib display_emotions.ipynb:
# RGB image, 0-255, these values subtracted from channels 0, 1, 2 in that order).
MOBILENET_MEANS = (103.939, 116.779, 123.68)
INPUT_SIZE = 224

assert sorted(MODEL_ORDER) == sorted(EMPATHOS_ORDER)
