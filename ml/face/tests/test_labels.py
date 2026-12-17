import numpy as np

from labels import FERPLUS_COLUMNS, MODEL_ORDER
from prepare_ferplus import clean_votes


def row(**votes):
    return [votes.get(c, 0) for c in FERPLUS_COLUMNS]


def test_soft_labels_follow_model_order_and_drop_single_votes():
    keep, soft, hard, majority = clean_votes([row(happiness=6, surprise=3, anger=1)])
    assert keep[0] and majority[0]
    assert MODEL_ORDER[hard[0]] == "happiness"
    assert np.isclose(soft[0][MODEL_ORDER.index("happiness")], 6 / 9)
    assert np.isclose(soft[0][MODEL_ORDER.index("surprise")], 3 / 9)
    assert soft[0][MODEL_ORDER.index("anger")] == 0  # a single vote is noise
    assert np.isclose(soft[0].sum(), 1)


def test_drops_contempt_unknown_not_a_face_and_ties():
    keep, *_ = clean_votes([
        row(contempt=6, neutral=4), row(unknown=5, sadness=3), row(NF=10),
        row(fear=4, surprise=4, neutral=2), row(neutral=10),
    ])
    assert keep.tolist() == [False, False, False, False, True]


def test_contempt_votes_do_not_count_towards_our_labels_but_do_count_for_majority():
    keep, soft, hard, majority = clean_votes([row(disgust=4, contempt=3, anger=3)])
    assert keep[0] and MODEL_ORDER[hard[0]] == "disgust"
    assert np.isclose(soft[0][MODEL_ORDER.index("disgust")], 4 / 7)
    assert not majority[0]  # 4 of 10 remaining votes is not a majority
