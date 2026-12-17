"""Booking, Cancellation & Rescheduling Policy (Version 2): every table and example
in it, the edges between rows, and the whole flow through the API. The clock is
stopped and moved by the tests."""
import threading
from datetime import datetime, timedelta, timezone

import pytest

from app import appointments as ap
from app import booking, reliability, video
from app import booking_rules as rules

H, M, D = timedelta(hours=1), timedelta(minutes=1), timedelta(days=1)
S = datetime(2026, 12, 20, 12, 0, tzinfo=timezone.utc)  # a session
TICK = timedelta(microseconds=1)


# ============================================================ the rules themselves
@pytest.mark.parametrize("before, left", [
    (2 * D, 12 * H),          # 2 days before: 12 hrs after acceptance
    (5 * H, 4 * H),           # 5 hrs before: 1 hr before the session
    (30 * M, 30 * M),         # 30 min before: the session start
    (80 * M, 30 * M),         # at least 30 min
    (10 * M, 10 * M),         # never past the start
])
def test_section_1_payment_deadline(before, left):
    assert rules.pay_by(S - before, S) == S - before + left


def test_section_1_reply_deadline():
    assert rules.reply_by(S - 3 * D, S) == S - 2 * D
    assert rules.reply_by(S - 5 * H, S) == S


@pytest.mark.parametrize("before, percent", [
    (24 * H + TICK, 100), (24 * H, 50), (2 * H, 50), (2 * H - TICK, 0), (M, 0)])
def test_section_4_refunds(before, percent):
    assert rules.refund_percent({"start": S}, S - before)[0] == percent


def test_section_4_grace_period():
    assert rules.grace_until(S - 24 * H - TICK, S) is None
    assert rules.grace_until(S - 24 * H, S) == S - 23 * H
    assert rules.grace_until(S - 2 * H, S) == S - H
    assert rules.grace_until(S - 90 * M, S) == S - 75 * M
    assert rules.grace_until(S - 10 * M, S) == S
    # "a user pays for a session 5 hrs away"
    a = {"start": S, "graceUntil": rules.grace_until(S - 5 * H, S)}
    assert [(t["percent"], t["until"]) for t in rules.refund_timeline(a, S - 5 * H)] == [
        (100, S - 4 * H), (50, S - 2 * H + TICK), (0, S)]


def test_section_5_deadline_and_cutoff():
    far = S + 7 * D
    assert rules.move_reply_by(S - 3 * D, S, far) == S - 3 * D + 12 * H
    assert rules.move_reply_by(S - 5 * H, S, far) == S - 2 * H
    assert rules.can_move(S - 2 * H - TICK, S) and not rules.can_move(S - 2 * H, S)


@pytest.mark.parametrize("before, cancelled, moved", [
    (3 * D + TICK, 0.25, 0), (3 * D, 0.5, 0), (24 * H, 0.5, 0), (24 * H - TICK, 1, 0.5), (M, 1, 0.5)])
def test_sections_6_and_7_weights(before, cancelled, moved):
    assert rules.cancel_weight(S - before, S) == cancelled
    assert rules.moved_weight(S - before, S) == moved


def test_section_8_score_and_bands():
    assert rules.score(50, 2) == 96.0  # the policy's example
    assert rules.score(9, 5) is None and rules.band(9, 5) == "new"
    assert [rules.band(100, b) for b in (0, 2, 2.5, 5, 5.25, 10, 10.25)] == [
        "green", "green", "orange", "orange", "red", "red", "suspend"]
    assert rules.band(10, 2) == "red"  # 80%, but fewer than 3 broken sessions
    assert rules.band(10, 3) == "suspend" and rules.score(10, 12) == 0.0


def test_section_8_suspensions_get_longer():
    assert [(rules.suspension_until(n, S) - S).days for n in (1, 2, 3)] == [30, 90, 365]
    assert rules.suspension_until(4, S) == rules.FOREVER


def test_odd_rupee_and_working_days():
    assert rules.split(2501, 50) == (1251, 1250) and rules.split(3000, 100) == (3000, 0)
    friday = datetime(2026, 12, 18, 9, tzinfo=timezone.utc)
    assert rules.working_days_after(friday).date().isoformat() == "2026-12-25"


# ============================================================ the flow
class Flow:
    """One therapist, one client, and short names for what they do."""

    def __init__(self, world, clock):
        self.w, self.c = world, clock
        self.tid, self.ttok = world.therapist()
        self.uid, self.utok = world.client()
        self.aid = None

    def a(self):
        return self.w.appt(self.aid)

    def slot(self, in_):
        return self.w.slot(self.tid, self.c.at + in_)

    def held(self):
        """Start times (from now) of every slot this appointment holds."""
        return sorted(d["start"] - self.c.at for d in self.w.db.dump(f"therapists/{self.tid}/availability/").values()
                      if d.get("booked") and d.get("appointmentId") == self.aid)

    def request(self, in_):
        self.aid, self.sid = self.w.request(self.tid, self.utok, self.c.at + in_)
        return self

    def book(self, in_):
        self.request(in_)
        self.t("accept")
        self.u("pay", amount=3000)
        return self

    def u(self, action, **body):
        return self.w.ok(self.utok, f"/appointments/{self.aid}/{action}", **body)

    def t(self, action, **body):
        return self.w.ok(self.ttok, f"/appointments/{self.aid}/{action}", **body)

    def no(self, tok, action, **body):
        r = self.w.post(tok, f"/appointments/{self.aid}/{action}", **body)
        assert r.status_code == 409, (r.status_code, r.text)
        return r.json()["detail"]

    def options(self, tok):
        r = self.w.api.get(f"/appointments/{self.aid}/options", headers=self.w.h(tok))
        assert r.status_code == 200, r.text
        return r.json()

    def ledger(self):
        return {d["kind"]: d["amount"] for d in self.w.db.dump(f"payments/{self.aid}-").values()}

    def told(self, uid, kind):
        return [n["payload"] for n in self.w.notifications(uid, kind) if n["payload"]["appointmentId"] == self.aid]


@pytest.fixture
def flow(world, clock):
    return Flow(world, clock)


# ------------------------------------------------------------ section 1
def test_request_accept_pay(flow):
    f = flow.request(3 * D)
    a = f.a()
    assert a["status"] == "Pending" and a["fee"] == 3000 and a["replyBy"] == f.c.at + D
    assert f.ledger() == {} and "notebookId" not in a
    f.c.go(hours=1)
    f.t("accept")
    a = f.a()
    assert a["status"] == "Accepted" and a["payBy"] == f.c.at + 12 * H and f.ledger() == {}
    f.w.db.document(f"therapists/{f.tid}").update({"profile.sessionFee": 9000})  # the price was fixed when asked
    assert "Rs 3,000" in f.no(f.utok, "pay", amount=9000)
    f.u("pay", amount=3000)
    a = f.a()
    assert a["status"] == "Confirmed" and a["money"]["held"] == 3000 and a["graceUntil"] is None
    assert a["notebookId"] and a["sessionNumber"] == 1 and f.ledger() == {"advance": 3000}
    f.u("pay", amount=3000)  # a second tap changes nothing
    assert f.ledger() == {"advance": 3000} and len(f.told(f.tid, "booking_paid")) == 1


def test_only_the_right_person_can_act(flow):
    f = flow.request(3 * D)
    _, stranger = f.w.client("Stranger")
    _, other = f.w.therapist("Dr. Other")
    for tok, act, body in [(stranger, "pay", {"amount": 3000}), (stranger, "withdraw", {}), (other, "accept", {}),
                           (other, "offer", {"slotIds": ["x"]}), (other, "cancel", {}), (stranger, "cancel", {})]:
        assert f.w.post(tok, f"/appointments/{f.aid}/{act}", **body).status_code == 404
    assert f.w.api.get(f"/appointments/{f.aid}/options", headers=f.w.h(stranger)).status_code == 404
    for tok, act, body in [(f.utok, "accept", {}), (f.utok, "propose", {"slotIds": ["x"]}), (f.ttok, "pay", {"amount": 1}),
                           (f.ttok, "pick", {"slotId": "x"})]:
        assert f.w.post(tok, f"/appointments/{f.aid}/{act}", **body).status_code == 403


def test_unanswered_request_closes_after_24_hours(flow):
    f = flow.request(3 * D)
    f.c.go(hours=24, microseconds=-1)
    ap.tick(f.c.at)
    assert f.a()["status"] == "Pending"
    f.c.go(microseconds=1)
    assert ap.tick(f.c.at)["due"] == 1
    assert (f.a()["status"], f.a()["closedReason"], f.held(), f.ledger()) == ("Cancelled", "no_answer", [], {})
    assert f.told(f.uid, "appointment_expired")


def test_a_late_ticker_doesnt_extend_a_deadline(flow):
    f = flow.request(3 * D)
    f.c.go(hours=25)  # no tick has run
    assert "already answered" in f.no(f.ttok, "accept")
    assert f.a()["closedReason"] == "no_answer"
    f.request(3 * D)
    f.t("accept")
    f.c.go(hours=12)
    assert "Nothing was charged" in f.no(f.utok, "pay", amount=3000)
    assert f.a()["closedReason"] == "unpaid" and f.held() == [] and f.ledger() == {}


def test_declined_and_withdrawn_requests_cost_nothing(flow):
    f = flow.request(3 * D)
    f.t("reject", message="Fully booked")
    assert f.a()["status"] == "Rejected" and f.held() == []
    for accepted in (False, True):
        f.request(3 * D)
        if accepted:
            f.t("accept")
        f.u("withdraw")
        assert f.a()["closedReason"] == "withdrawn" and f.held() == []
    f.request(3 * D)
    f.t("accept")
    f.t("withdraw")
    assert f.a()["closedReason"] == "acceptance_withdrawn" and f.ledger() == {} and f.a()["broken"] == []


# ------------------------------------------------------------ section 2
def test_offer_holds_slots_and_the_client_picks(flow):
    f = flow.request(3 * D)
    ids = [f.slot(x) for x in (4 * D, 5 * D, 6 * D)]
    f.t("offer", slotIds=ids, note="Can we do evening instead?")
    assert f.a()["status"] == "Offered" and f.held() == [4 * D, 5 * D, 6 * D]  # the asked time is free again
    f.c.go(days=2)  # no deadline for the client
    ap.tick(f.c.at)
    assert f.a()["status"] == "Offered"
    f.u("pick", slotId=ids[1])
    a = f.a()
    assert a["status"] == "Accepted" and a["start"] == f.c.at + 3 * D and a["payBy"] == f.c.at + 12 * H
    assert f.held() == [3 * D]
    f.u("pay", amount=3000)
    assert f.a()["status"] == "Confirmed"


def test_offer_limits(flow):
    f = flow.request(3 * D)
    ids = [f.slot(x) for x in (4 * D, 5 * D, 6 * D, 7 * D)]
    url = f"/appointments/{f.aid}/offer"
    assert f.w.post(f.ttok, url, slotIds=ids).status_code == 422  # up to 3
    assert f.w.post(f.ttok, url, slotIds=[]).status_code == 422
    assert f.w.post(f.ttok, url, slotIds=[ids[0], ids[0]]).status_code == 422
    assert f.w.post(f.ttok, url, slotIds=ids[:1], note="x" * 201).status_code == 422
    f.no(f.ttok, "offer", slotIds=[f.sid])
    _, other = f.w.client("Bilal")
    f.w.ok(other, "/appointments", therapistId=f.tid, slotId=ids[0])
    assert "Someone just booked" in f.no(f.ttok, "offer", slotIds=ids[:2])
    assert f.a()["status"] == "Pending" and f.held() == [3 * D]  # nothing half done


def test_offered_slots_drop_off_then_the_offer_ends(flow):
    f = flow.request(3 * D)
    f.t("offer", slotIds=[f.slot(1 * D), f.slot(2 * D)])
    f.c.go(days=1)
    ap.tick(f.c.at)
    assert f.a()["status"] == "Offered" and f.held() == [1 * D]
    f.c.go(days=1)
    ap.tick(f.c.at)
    assert f.a()["closedReason"] == "offer_ended" and f.held() == [] and f.ledger() == {}


@pytest.mark.parametrize("who, act, reason", [("t", "withdraw", "offer_withdrawn"), ("u", "decline-offer", "none_fit")])
def test_offer_ends_without_a_pick(flow, who, act, reason):
    f = flow.request(3 * D)
    f.t("offer", slotIds=[f.slot(4 * D)])
    getattr(f, who)(act)
    assert f.a()["status"] == "Cancelled" and f.a()["closedReason"] == reason and f.held() == []


# ------------------------------------------------------------ section 4
@pytest.mark.parametrize("before, refund", [(25 * H, 3000), (5 * H, 1500), (90 * M, 0)])
def test_client_cancels(flow, before, refund):
    f = flow.book(5 * D)
    f.c.go(f.a()["start"] - before)
    o = f.options(f.utok)
    assert o["refund"] == refund and o["canCancel"] and o["timeline"][0]["refund"] == refund
    assert f.u("cancel", expect=refund)["refund"] == refund
    a = f.a()
    assert a["status"] == "Cancelled" and a["cancelledBy"] == "user" and f.held() == []
    assert (a["money"]["refund"], a["money"]["payout"], a["money"]["held"]) == (refund, 3000 - refund, 0)
    assert f.ledger() == {"advance": 3000, **({"refund": refund} if refund else {}),
                          **({"payout": 3000 - refund} if refund < 3000 else {})}
    assert f.no(f.utok, "cancel") and f.w.db.raw(f"notebooks/{a['notebookId']}/pages/{f.aid}") is None


def test_the_amount_shown_is_the_amount_applied(flow):
    f = flow.book(5 * D)
    f.c.go(f.a()["start"] - 24 * H - M)
    shown = f.options(f.utok)["refund"]
    f.c.go(minutes=2)  # crossed into the 50% zone while deciding
    assert shown == 3000 and "Rs 1,500" in f.no(f.utok, "cancel", expect=shown)
    assert f.a()["status"] == "Confirmed"


def test_grace_period_after_a_short_notice_booking(flow):
    f = flow.book(5 * H)
    assert f.a()["graceUntil"] == f.c.at + H
    f.c.go(minutes=59)
    assert (f.options(f.utok)["refund"], f.options(f.utok)["why"]) == (3000, "grace")
    f.c.go(minutes=1)
    assert f.options(f.utok)["refund"] == 1500


def test_nothing_can_be_cancelled_after_the_start(flow):
    f = flow.book(5 * H)
    f.c.go(hours=5)
    f.no(f.utok, "cancel")
    f.no(f.ttok, "cancel")
    assert f.options(f.utok)["canCancel"] is False


# ------------------------------------------------------------ section 5
def test_client_reschedule_accepted(flow):
    f = flow.book(5 * D)
    new = f.slot(8 * D)
    r = f.u("reschedule", slotId=new)
    assert r["lockedPercent"] == 100 and f.a()["change"]["replyBy"] == f.c.at + 12 * H
    assert f.a()["start"] == f.c.at + 5 * D and f.held() == [5 * D, 8 * D]  # the original stays
    assert "already an open" in f.no(f.utok, "reschedule", slotId=f.slot(9 * D))
    assert "already an open" in f.no(f.ttok, "propose", slotIds=[f.slot(9 * D)])
    nid = f.a()["notebookId"]
    f.t("accept")
    a = f.a()
    assert a["status"] == "Confirmed" and a["start"] == f.c.at + 8 * D and f.held() == [8 * D]
    assert a["userRescheduled"] and not a["therapistRescheduled"] and a["change"] is None
    assert f.ledger() == {"advance": 3000} and a["broken"] == []
    assert f.w.db.raw(f"notebooks/{nid}/pages/{f.aid}")["sessionStart"] == a["start"]
    assert "once" in f.no(f.utok, "reschedule", slotId=f.slot(10 * D))


def test_under_two_hours_the_client_can_only_cancel(flow):
    f = flow.book(5 * D)
    f.c.go(f.a()["start"] - 2 * H)
    assert f.options(f.utok)["canReschedule"] is False
    assert "less than 2 hours" in f.no(f.utok, "reschedule", slotId=f.slot(5 * D))


def test_rejected_reschedule_gives_two_hours_at_the_locked_rate(flow):
    """The policy's example: asked 10 hrs before, rejected 2 hrs 5 min before."""
    f = flow.book(5 * D)
    start = f.a()["start"]
    f.c.go(start - 10 * H)
    f.u("reschedule", slotId=f.slot(5 * D))
    f.c.go(start - 2 * H - 5 * M)
    f.t("reject", message="Sorry")
    assert f.a()["status"] == "Confirmed" and f.a()["lockedRefund"] == {"percent": 50, "until": start - 5 * M}
    f.c.go(start - 5 * M - TICK)
    assert (f.options(f.utok)["refund"], f.options(f.utok)["why"]) == (1500, "locked")
    f.c.go(start - 5 * M)
    assert f.options(f.utok)["refund"] == 0
    assert not f.a()["userRescheduled"]  # only an accepted one is used up


def test_full_refund_window_even_if_rejected_just_before_24_hours(flow):
    """The prototype loses this one: the locked rate didn't beat the rate at the
    moment of rejection, but it does an hour later."""
    f = flow.book(5 * D)
    start = f.a()["start"]
    f.c.go(start - 30 * H)
    f.u("reschedule", slotId=f.slot(5 * D))
    f.c.go(start - 24 * H - 30 * M)
    f.t("reject")
    f.c.go(start - 23 * H)
    assert f.options(f.utok)["refund"] == 3000
    f.c.go(start - 22 * H)
    assert f.options(f.utok)["refund"] == 1500


def test_unanswered_reschedule_counts_from_the_deadline(flow):
    f = flow.book(5 * D)
    start = f.a()["start"]
    f.c.go(start - 30 * H)
    f.u("reschedule", slotId=f.slot(5 * D))
    f.c.go(start - 17 * H)  # an hour after the 12-hr deadline, and the ticker is late
    ap.tick(f.c.at)
    assert f.a()["change"] is None and f.a()["lockedRefund"] == {"percent": 100, "until": start - 16 * H}
    assert f.told(f.uid, "move_rejected")[0]["timeout"] is True and len(f.held()) == 1
    assert f.no(f.ttok, "accept")


def test_rate_stays_locked_while_the_request_is_open_and_client_can_withdraw_it(flow):
    f = flow.book(5 * D)
    start = f.a()["start"]
    f.c.go(start - 25 * H)
    f.u("reschedule", slotId=f.slot(5 * D))
    f.c.go(start - 20 * H)
    assert f.options(f.utok)["refund"] == 3000
    f.u("withdraw")
    assert f.options(f.utok)["refund"] == 1500 and f.options(f.utok)["canReschedule"] and len(f.held()) == 1


def test_therapist_offers_other_times_for_a_reschedule(flow):
    f = flow.book(5 * D)
    asked, o1, o2 = f.slot(8 * D), f.slot(9 * D), f.slot(10 * D)
    f.u("reschedule", slotId=asked)
    f.no(f.ttok, "offer", slotIds=[asked])
    f.t("offer", slotIds=[o1, o2], note="Evening?")
    assert f.held() == [5 * D, 9 * D, 10 * D]
    f.u("pick", slotId=o2)
    a = f.a()
    assert a["start"] == f.c.at + 10 * D and a["userRescheduled"] and not a["therapistRescheduled"]
    assert f.held() == [10 * D] and a["broken"] == []


def test_counter_offer_declined_or_withdrawn_keeps_the_original(flow):
    f = flow.book(5 * D)
    start = f.a()["start"]
    f.c.go(start - 25 * H)
    f.u("reschedule", slotId=f.slot(5 * D))
    f.t("offer", slotIds=[f.slot(6 * D)])
    f.u("decline-offer")  # the client chose to keep it: normal rates again
    assert f.a()["status"] == "Confirmed" and f.a()["lockedRefund"] is None and len(f.held()) == 1
    f.u("reschedule", slotId=f.slot(5 * D))
    f.t("offer", slotIds=[f.slot(6 * D)])
    f.c.go(start - 20 * H)
    f.t("withdraw")  # the therapist's doing: 2 hrs at the locked rate
    assert f.a()["lockedRefund"] == {"percent": 100, "until": start - 18 * H} and f.a()["start"] == start


def test_counter_offer_ends_when_the_original_session_starts(flow):
    f = flow.book(5 * D)
    start = f.a()["start"]
    f.c.go(start - 10 * H)
    f.u("reschedule", slotId=f.slot(5 * D))
    late = f.slot(6 * D)
    f.t("offer", slotIds=[late])
    f.c.go(start)
    ap.tick(f.c.at)
    assert f.a()["change"] is None and f.a()["start"] == start and f.held() == [timedelta(0)]
    assert "no longer on offer" in f.no(f.utok, "pick", slotId=late)


def _moved_by_client(f, before, to=8 * D, offer=False):
    """Booked, then moved at the client's request `before` the session."""
    f.book(5 * D)
    f.c.go(f.a()["start"] - before)
    f.u("reschedule", slotId=f.slot(to), expect=f.options(f.utok)["percent"])
    if offer:
        other = f.slot(to + D)
        f.t("offer", slotIds=[other])
        f.u("pick", slotId=other)
    else:
        f.t("accept")
    return f


@pytest.mark.parametrize("asked, cancelled, refund, why", [
    (25 * H, 5 * D, 3000, "over_24h"),
    (25 * H, 5 * H, 1500, "24h_to_2h"),
    (3 * H, 5 * D, 1500, "capped"),  # rescheduling late doesn't bring back a full refund
    (3 * H, 5 * H, 1500, "24h_to_2h"),  # and isn't halved again
    (3 * H, 1 * H, 0, "under_2h"),
])
@pytest.mark.parametrize("offer", [False, True])
def test_refund_after_an_accepted_reschedule(flow, asked, cancelled, refund, why, offer):
    f = _moved_by_client(flow, asked, offer=offer)
    f.c.go(f.a()["start"] - cancelled)
    o = f.options(f.utok)
    assert (o["refund"], o["why"], o["timeline"][0]["refund"]) == (refund, why, refund)
    assert max(s["refund"] for s in o["timeline"]) == refund
    assert f.u("cancel", expect=refund)["refund"] == refund
    assert f.a()["money"]["payout"] == 3000 - refund


def test_no_cap_when_they_asked_in_the_short_notice_window(flow):
    f = flow.book(5 * H)
    f.u("reschedule", slotId=f.slot(8 * D), expect=100)
    f.t("accept")
    assert (f.options(f.utok)["percent"], f.a().get("refundCap")) == (100, None)


def test_the_cap_never_applies_to_what_the_therapist_does(flow):
    f = _moved_by_client(flow, 3 * H)
    new = f.slot(10 * D)
    f.t("propose", slotIds=[new])
    assert (f.options(f.utok)["percent"], f.options(f.utok)["why"]) == (100, "therapist_asked")
    f.u("pick", slotId=new)
    assert f.options(f.utok)["percent"] == 50  # the client's own late reschedule still counts
    f.t("cancel")
    assert f.a()["money"]["refund"] == 3000


def test_a_reschedule_isnt_sent_at_a_rate_they_werent_shown(flow):
    f = flow.book(5 * D)
    f.c.go(f.a()["start"] - 24 * H - M)
    new = f.slot(8 * D)
    f.c.go(minutes=2)
    assert "refund has changed" in f.no(f.utok, "reschedule", slotId=new, expect=100)
    assert f.a()["change"] is None and len(f.held()) == 1
    assert f.u("reschedule", slotId=new, expect=50)["lockedPercent"] == 50


# ------------------------------------------------------------ section 6
@pytest.mark.parametrize("before, moved, declined", [(4 * D, 0, 0.25), (2 * D, 0, 0.5), (5 * H, 0.5, 1)])
def test_therapist_reschedules(flow, before, moved, declined):
    for accept in (True, False):
        f = flow.book(6 * D + (H if accept else 0 * H))
        f.c.go(f.a()["start"] - before)
        o = f.options(f.ttok)
        assert (o["moved"]["weight"], o["cancel"]["weight"]) == (moved, declined)
        new = f.slot(9 * D)
        f.t("propose", slotIds=[new, f.slot(10 * D)], note="I'm travelling", expect=declined)
        assert (f.options(f.utok)["refund"], f.options(f.utok)["percent"]) == (3000, 100)
        f.c.go(hours=1)  # judged when the therapist asked, not when the client answers
        if accept:
            f.u("pick", slotId=new)
            a = f.a()
            assert a["status"] == "Confirmed" and a["therapistRescheduled"] and not a["userRescheduled"]
            assert sum(b["weight"] for b in a["broken"]) == moved and f.ledger() == {"advance": 3000}
            assert "once" in f.no(f.ttok, "propose", slotIds=[f.slot(11 * D)])
            assert f.options(f.utok)["canReschedule"]  # the client still has their own
        else:
            assert f.u("decline-offer")["refund"] == 3000
            a = f.a()
            assert a["status"] == "Cancelled" and a["cancelledBy"] == "therapist" and f.held() == []
            assert [b["weight"] for b in a["broken"]] == [declined] and f.ledger() == {"advance": 3000, "refund": 3000}


def test_therapist_reschedule_ignored_until_the_session_starts(flow):
    f = flow.book(5 * H)
    start = f.a()["start"]
    f.t("propose", slotIds=[f.slot(3 * D)])
    f.c.go(start - 5 * M)
    ap.tick(f.c.at)
    assert f.a()["status"] == "Ready" and f.a()["change"]
    f.c.go(start)
    ap.tick(f.c.at)
    a = f.a()
    assert a["status"] == "Ready" and a["change"] is None and a["broken"] == [] and not a["therapistRescheduled"]


def test_client_cancelling_while_the_therapist_wants_to_move_is_a_decline(flow):
    f = flow.book(5 * D)
    f.c.go(f.a()["start"] - 5 * H)
    f.t("propose", slotIds=[f.slot(3 * D)])
    assert f.u("cancel", expect=3000)["refund"] == 3000
    assert f.a()["closedReason"] == "move_declined" and f.a()["broken"][0]["weight"] == 1


def test_moving_from_the_waiting_room_starts_clean(flow):
    f = flow.book(5 * H)
    f.t("propose", slotIds=[new := f.slot(3 * D)])
    f.c.go(f.a()["start"] - 5 * M)
    f.t("join")
    f.w.lk.connect(f.aid, f"therapist-{f.tid}")
    f.t("presence")
    assert f.a()["therapistJoinedAt"]
    f.u("pick", slotId=new)
    a = f.a()
    assert a["status"] == "Confirmed" and not a["therapistJoinedAt"] and not a["roomName"] and not f.w.lk.rooms


# ------------------------------------------------------------ section 7
@pytest.mark.parametrize("before, weight", [(4 * D, 0.25), (2 * D, 0.5), (5 * H, 1)])
def test_therapist_cancels(flow, before, weight):
    f = flow.book(6 * D)
    f.c.go(f.a()["start"] - before)
    f.no(f.ttok, "cancel", expect=weight + 1)
    f.t("cancel", reason="Unwell", expect=weight)
    a = f.a()
    assert a["money"]["refund"] == 3000 and f.ledger() == {"advance": 3000, "refund": 3000}
    assert [(b["what"], b["weight"]) for b in a["broken"]] == [("cancelled", weight)] and f.held() == []
    assert f.told(f.uid, "appointment_cancelled")[0]["amount"] == 3000


def _run_no_show(f, joined):
    f.c.go(f.a()["start"] - 5 * M)
    ap.tick(f.c.at)
    for side in joined:
        (f.u if side == "user" else f.t)("join")
        f.w.lk.connect(f.aid, f"{side}-{f.uid if side == 'user' else f.tid}")
    for _ in range(21):
        f.c.go(minutes=1)
        ap.tick(f.c.at)
    return f.a()


@pytest.mark.parametrize("joined, by, refund, weight, counts", [
    (["therapist"], "user", 0, 0, True), (["user"], "therapist", 3000, 2, True), ([], "both", 3000, 0, False)])
def test_no_shows(flow, joined, by, refund, weight, counts):
    a = _run_no_show(flow.book(5 * H), joined)
    assert (a["status"], a["noShowBy"], a["money"]["refund"]) == ("No-show", by, refund)
    assert a["money"]["payout"] == 3000 - refund and sum(b["weight"] for b in a["broken"]) == weight
    assert flow.w.db.raw(f"therapists/{flow.tid}")["reliability"]["sessions"] == int(counts)


def test_our_own_outage_is_nobodys_fault(flow):
    f = flow.book(5 * H)
    ap.tick(f.c.at)  # running now; then the server is down until after the session
    f.c.go(hours=7)
    ap.tick(f.c.at)
    f.c.go(minutes=1)
    ap.tick(f.c.at)
    a = f.a()
    assert (a["status"], a["noShowBy"], a["money"]["refund"], a["broken"]) == ("No-show", "unknown", 3000, [])
    assert a["uncounted"] is True


def test_video_service_down_waits_before_judging(flow):
    f = flow.book(5 * H)
    f.c.go(f.a()["start"] - 5 * M)
    f.t("join")
    f.w.lk.fail = True
    for _ in range(40):
        f.c.go(minutes=1)
        ap.tick(f.c.at)
    assert f.a()["status"] == "Ready"
    for _ in range(40):
        f.c.go(minutes=1)
        ap.tick(f.c.at)
    assert f.a()["noShowBy"] == "unknown" and f.a()["money"]["refund"] == 3000


def test_other_therapists_free_around_the_time(world, clock):
    uid, utok = world.client()
    t0, _ = world.therapist("Dr. Gone")
    near, _ = world.therapist("Dr. Near", fee=2500)
    far, _ = world.therapist("Dr. Far")
    paused, _ = world.therapist("Dr. Paused")
    when = clock.at + 2 * D
    world.db.document(f"therapists/{paused}").update({"bookingsPausedUntil": clock.at + D})
    for t, d in [(t0, 0 * H), (near, 2 * H), (near, 5 * H), (far, 3 * D), (paused, H)]:
        world.slot(t, when + d)
    world.slot(near, when + H, booked=True, appointment_id="x")
    r = world.api.get("/therapists/free-around", headers=world.h(utok),
                      params={"at": when.isoformat(), "exclude": t0})
    assert [(t["name"], t["fee"]) for t in r.json()["therapists"]] == [("Dr. Near", 2500)], r.text
    assert datetime.fromisoformat(r.json()["therapists"][0]["start"]) == when + 2 * H


# ------------------------------------------------------------ section 3: money after the session
def _hold_session(f, early=0):
    f.c.go(f.a()["start"] - early * M)
    f.t("join")
    f.u("join")
    f.w.lk.connect(f.aid, f"therapist-{f.tid}")
    f.w.lk.connect(f.aid, f"user-{f.uid}")
    f.t("presence")


def test_money_is_released_when_the_session_ends(flow):
    f = flow.book(5 * H)
    _hold_session(f)
    assert f.ledger() == {"advance": 3000}
    f.c.go(f.a()["end"] - 5 * M)  # a few minutes early is normal
    assert f.t("end")["early"] is None and f.a().get("earlyEnd") is None
    assert f.a()["money"]["payout"] == 3000 and f.ledger() == {"advance": 3000, "payout": 3000}


def test_a_session_nobody_ends_closes_15_minutes_after_its_end(flow):
    f = flow.book(5 * H)
    _hold_session(f)
    end = f.a()["end"]
    f.c.go(end + 15 * M - M)
    ap.tick(f.c.at)
    assert f.a()["status"] == "In progress" and f.ledger() == {"advance": 3000}
    f.c.go(minutes=1)
    ap.tick(f.c.at)
    a = f.a()
    assert (a["status"], a["endedBy"], a["endedAt"]) == ("Completed", "system", end + 15 * M)
    assert a["presence"] == {"user": False, "therapist": False} and a.get("earlyEnd") is None
    assert f.ledger() == {"advance": 3000, "payout": 3000} and a["broken"] == []
    assert video.room_name(f.aid) not in f.w.lk.rooms  # everyone is taken out of the call
    assert f.told(f.uid, "session_ended")[-1]["early"] is None
    assert f.told(f.tid, "payout_released")[-1]["amount"] == 3000
    assert f.w.post(f.ttok, f"/appointments/{f.aid}/end").status_code == 409  # already over


def test_a_late_tick_still_ends_at_the_limit(flow):
    f = flow.book(5 * H)
    _hold_session(f)
    end = f.a()["end"]
    f.c.go(end + 2 * H)  # the ticker was down for a while
    ap.tick(f.c.at)
    assert (f.a()["status"], f.a()["endedAt"]) == ("Completed", end + 15 * M)


def _leave(f, side):
    f.w.lk.disconnect(f.aid, f"{side}-{f.uid if side == 'user' else f.tid}")
    f.t("presence")


def _back(f, side):
    f.w.lk.connect(f.aid, f"{side}-{f.uid if side == 'user' else f.tid}")
    f.t("presence")


def test_a_demo_booking_is_joined_and_ended_at_any_time(flow):
    f = flow.book(2 * D)
    assert "You can join from" in f.no(f.utok, "join")
    f.w.db.document(f"appointments/{f.aid}").update({"joinAnytime": True})
    _hold_session(f, early=24 * 60)
    f.c.go(f.a()["start"] - 23 * H)
    _leave(f, "therapist")
    f.c.go(f.a()["end"] + 5 * H)  # no walking out, no automatic end
    ap.tick(f.c.at)
    assert f.a()["status"] == "In progress"
    assert f.t("end")["status"] == "Completed" and f.ledger()["payout"] == 3000


def test_a_demo_booking_nobody_joined_is_not_a_no_show(flow):
    f = flow.book(5 * H)
    f.w.db.document(f"appointments/{f.aid}").update({"joinAnytime": True})
    for at in (f.a()["start"], f.a()["end"] + 5 * H):
        f.c.go(at)
        ap.tick(at)
    assert f.a()["status"] == "Ready"
    f.u("join")


# ------------------------------------------------------------ ending early (DEVIATIONS.md, Booking)
def test_nobody_can_end_in_the_first_15_minutes(flow):
    f = flow.book(5 * H)
    _hold_session(f)
    f.c.go(f.a()["start"] + 14 * M)
    assert "can't be ended in the first 15 minutes" in f.no(f.ttok, "end")
    assert f.a()["status"] == "In progress" and not f.a().get("endRequest")


def test_an_early_start_moves_the_ending_rules_with_it(flow):
    f = flow.book(5 * H)
    start, end = f.a()["start"], f.a()["end"]
    _hold_session(f, early=10)
    assert f.a()["togetherAt"] == start - 10 * M
    f.c.go(start + 4 * M)  # 14 minutes in
    assert "can't be ended in the first 15 minutes" in f.no(f.ttok, "end")
    f.c.go(start + 5 * M)
    assert f.t("end")["status"] == "asked"
    f.u("end-answer", agreed=False)
    f.c.go(end - 10 * M)  # the full 50 minutes are over: nobody has to be asked
    assert f.t("end") == {"status": "Completed", "roomClosed": True, "early": None}


def test_an_early_start_still_closes_by_the_booked_end(flow):
    f = flow.book(5 * H)
    _hold_session(f, early=10)
    end = f.a()["end"]
    f.c.go(end + 14 * M)
    ap.tick(f.c.at)
    assert f.a()["status"] == "In progress"
    f.c.go(end + 15 * M)
    ap.tick(f.c.at)
    assert (f.a()["status"], f.a()["endedAt"], f.ledger()["payout"]) == ("Completed", end + 15 * M, 3000)


def test_walking_out_after_an_early_start_counts_the_time_really_missed(flow):
    f = flow.book(5 * H)
    _hold_session(f, early=10)
    end = f.a()["end"] - 10 * M  # 50 minutes after they began
    f.c.go(end - 20 * M)
    _leave(f, "therapist")
    f.c.go(end)
    ap.tick(f.c.at)
    a = f.a()
    assert (a["status"], a["earlyEnd"]["minutes"], a["money"]["refund"]) == ("Completed", 20, 1200)


def test_one_side_waiting_early_is_not_an_early_start(flow):
    f = flow.book(5 * H)
    start = f.a()["start"]
    f.c.go(start - 10 * M)
    f.t("join"), f.u("join")
    _back(f, "therapist")
    f.c.go(start - 8 * M)
    _leave(f, "therapist")  # looked in and left before the client came
    _back(f, "user")
    assert f.a()["status"] == "In progress" and not f.a().get("togetherAt")
    f.c.go(start)
    _back(f, "therapist")
    f.c.go(start + 10 * M)
    assert "can't be ended in the first 15 minutes" in f.no(f.ttok, "end")


def test_the_reason_for_declining_a_reschedule_stays_on_the_appointment(flow):
    f = flow.book(5 * D)
    f.u("reschedule", slotId=f.slot(6 * D))
    f.t("reject", message="I'm away that week")
    assert f.a()["moveRejectMessage"] == "I'm away that week" and f.a()["status"] == "Confirmed"
    assert f.told(f.uid, "move_rejected")[0]["message"] == "I'm away that week"
    f.u("reschedule", slotId=f.slot(7 * D))
    f.u("withdraw")
    assert f.a()["moveRejectMessage"] is None  # an old reason doesn't linger


def test_ending_early_asks_the_client_in_the_call_and_yes_ends_it(flow):
    f = flow.book(5 * H)
    _hold_session(f)
    f.c.go(f.a()["start"] + 20 * M)
    r = f.t("end")
    assert r["status"] == "asked" and f.a()["status"] == "In progress"
    assert f.a()["endRequest"] == {"state": "asked", "at": f.c.at, "until": f.c.at + M}
    f.c.go(seconds=20)
    assert f.t("end")["status"] == "asked" and f.a()["endRequest"]["at"] == f.c.at - timedelta(seconds=20)  # same question
    assert f.w.post(f.ttok, f"/appointments/{f.aid}/end-answer", agreed=True).status_code == 403
    assert f.u("end-answer", agreed=True) == {"state": "agreed", "status": "Completed"}
    a = f.a()
    assert (a["status"], a["endedBy"], a["endRequest"]["state"]) == ("Completed", "therapist", "agreed")
    assert a["earlyEnd"] == {"minutes": 30, "state": "agreed", "at": f.c.at}
    assert f.ledger() == {"advance": 3000, "payout": 3000} and a["broken"] == []  # nothing to claim later
    assert video.room_name(f.aid) not in f.w.lk.rooms
    assert [n["early"] for n in f.told(f.uid, "session_ended")] == [None]  # "How did it go?", as any other end
    f.no(f.utok, "end-answer", agreed=False)  # once only


def test_no_or_no_answer_keeps_the_session_going(flow):
    f = flow.book(5 * H)
    _hold_session(f)
    f.c.go(f.a()["start"] + 20 * M)
    f.t("end")
    assert f.u("end-answer", agreed=False) == {"state": "declined"}
    assert f.a()["status"] == "In progress" and f.ledger() == {"advance": 3000}
    assert "would like to continue. You can ask again at" in f.no(f.ttok, "end")
    f.c.go(minutes=2)
    assert f.t("end")["status"] == "asked"  # asking again after 2 minutes
    f.c.go(minutes=1, seconds=16)  # no answer in time counts as no
    assert "has closed" in f.no(f.utok, "end-answer", agreed=True)
    assert "didn't answer" in f.no(f.ttok, "end")
    f.c.go(minutes=2)
    assert f.t("end")["status"] == "asked"
    f.c.go(seconds=70)  # an answer sent just as time ran out still counts
    assert f.u("end-answer", agreed=True)["state"] == "agreed"


def test_ending_after_the_client_has_been_gone_5_minutes(flow):
    f = flow.book(5 * H)
    _hold_session(f)
    f.c.go(f.a()["start"] + 20 * M)
    _leave(f, "user")
    f.c.go(minutes=4)
    assert "left the call at" in f.no(f.ttok, "end")
    f.c.go(minutes=1)
    r = f.t("end")
    assert r["status"] == "Completed" and r["early"] == 25
    a = f.a()
    assert a["earlyEnd"]["state"] == "client_left" and a["broken"] == []
    assert f.ledger() == {"advance": 3000, "payout": 3000}


def test_a_dropped_connection_that_comes_back_is_still_asked(flow):
    f = flow.book(5 * H)
    _hold_session(f)
    f.c.go(f.a()["start"] + 20 * M)
    _leave(f, "user")
    f.c.go(minutes=1)
    _back(f, "user")
    f.c.go(minutes=5)
    assert f.t("end")["status"] == "asked"


def test_ending_early_waits_when_the_video_service_cant_be_reached(flow):
    f = flow.book(5 * H)
    _hold_session(f)
    f.c.go(f.a()["start"] + 20 * M)
    f.w.lk.fail = True
    assert "can't check who is in the call" in f.no(f.ttok, "end")
    f.c.go(f.a()["end"] - 4 * M)  # near the end it doesn't matter who is there
    assert f.t("end")["status"] == "Completed"


@pytest.mark.parametrize("missed, refund, weight", [(20, 1200, 0.5), (40, 2400, 1.0)])
def test_walking_out_refunds_the_missed_time(flow, missed, refund, weight):
    f = flow.book(5 * H)
    _hold_session(f)
    end = f.a()["end"]
    f.c.go(end - missed * M)
    left = f.c.at
    _leave(f, "therapist")
    f.c.go(end - M)
    ap.tick(f.c.at)
    assert f.a()["status"] == "In progress"  # settled at the planned end
    f.c.go(end)
    ap.tick(f.c.at)
    a = f.a()
    assert (a["status"], a["endedAt"], a["earlyEnd"]["state"]) == ("Completed", left, "walked_out")
    assert (a["money"]["refund"], a["money"]["payout"]) == (refund, 3000 - refund)
    assert [(b["what"], b["weight"]) for b in a["broken"]] == [("ended_early", weight)]
    assert _profile(f)["reliability"]["broken"] == weight
    told = f.told(f.uid, "session_ended")[-1]
    assert (told["early"], told["refund"]) == (missed, refund)
    assert f.told(f.tid, "walked_out")[-1]["amount"] == 3000 - refund


@pytest.mark.parametrize("what", ["back_in_3", "client_left_1_min_later", "client_left_first"])
def test_leaving_that_isnt_a_walk_out(flow, what):
    f = flow.book(5 * H)
    _hold_session(f)
    end = f.a()["end"]
    f.c.go(end - 30 * M)
    if what == "client_left_first":
        _leave(f, "user")
        f.c.go(minutes=2)
        _leave(f, "therapist")
    else:
        _leave(f, "therapist")
        f.c.go(minutes=3 if what == "back_in_3" else 1)
        _back(f, "therapist") if what == "back_in_3" else _leave(f, "user")
    f.c.go(end + 15 * M)
    ap.tick(f.c.at)
    a = f.a()
    assert a["status"] == "Completed" and a.get("earlyEnd") is None and a["broken"] == []
    assert f.ledger() == {"advance": 3000, "payout": 3000}


def test_a_walk_out_during_our_own_outage_costs_nobody(flow):
    f = flow.book(5 * H)
    _hold_session(f)
    end = f.a()["end"]
    f.c.go(end - 20 * M)
    _leave(f, "therapist")
    f.w.db.document("config/heartbeat").set({"at": end, "downFrom": end - 15 * M, "downTo": end - 5 * M})
    f.c.go(end)
    ap.tick(f.c.at)
    a = f.a()
    assert a["status"] == "Completed" and a.get("earlyEnd") is None and a["broken"] == []
    assert f.ledger() == {"advance": 3000, "payout": 3000}


def test_the_old_after_session_question_is_settled_in_full(flow):
    f = flow.book(5 * H)
    _hold_session(f)
    f.c.go(f.a()["end"])
    f.t("end")
    f.w.db.document(f"appointments/{f.aid}").update(
        {"earlyEnd": {"minutes": 20, "state": "asked", "answerBy": f.c.at + D}, "settledAt": None,
         "money": {"paid": 3000, "refund": 0, "payout": 0, "held": 3000}})
    ap.tick(f.c.at)
    a = f.a()
    assert a["earlyEnd"]["state"] == "settled" and a["money"]["payout"] == 3000 and a["broken"] == []


def test_coming_back_after_leaving_counts(flow):
    f = flow.book(5 * H)
    _hold_session(f)
    f.c.go(f.a()["end"] - 30 * M)
    _leave(f, "therapist")
    f.c.go(minutes=3)
    _back(f, "therapist")
    f.c.go(f.a()["end"])
    assert f.t("end")["early"] is None


def test_joining_early_ends_an_open_reschedule(flow):
    f = flow.book(5 * H)
    f.t("propose", slotIds=[f.slot(3 * D)])
    _hold_session(f)
    assert f.a()["status"] == "In progress"
    ap.tick(f.c.at)
    assert f.a()["change"] is None and len(f.held()) == 1
    f.no(f.utok, "decline-offer")


# ------------------------------------------------------------ section 8
def _history(f, sessions, broken=(), days_ago=10):
    for i in range(sessions):
        extra = {}
        if i < len(broken):
            extra["broken"] = [{"what": "cancelled", "weight": broken[i], "at": f.c.at - days_ago * D,
                                "asked": f.c.at - days_ago * D, "start": f.c.at}]
        f.w.appointment(f.tid, f.uid, f.c.at - days_ago * D, status="Completed", paid=True,
                        settledAt=f.c.at - days_ago * D, **extra)


def _profile(f):
    return f.w.db.raw(f"therapists/{f.tid}")


def test_score_counts_paid_sessions_in_the_last_90_days(flow):
    f = flow
    _history(f, 50, [1, 0.5, 0.5])
    _history(f, 5, [1], days_ago=91)
    f.w.appointment(f.tid, f.uid, f.c.at, status="Cancelled", paid=False)  # never paid
    reliability.refresh(f.tid, f.c.at)
    assert {k: _profile(f)["reliability"][k] for k in ("sessions", "broken", "score", "band")} == {
        "sessions": 50, "broken": 2.0, "score": 96.0, "band": "orange"}
    o = f.w.api.get("/therapists/me/reliability", headers=f.w.h(f.ttok)).json()
    assert len(o["items"]) == 3 and o["items"][0]["client"] == "Sara M." and o["suspension"] is None
    f.c.go(days=81)
    reliability.refresh_all(f.c.at)
    assert _profile(f)["reliability"]["band"] == "new"


def test_preview_shows_the_worst_case(flow):
    f = flow
    _history(f, 50, [1])
    f.book(5 * H)
    o = f.options(f.ttok)
    assert o["score"] == 98.0 and o["cancel"] == {"weight": 1, "score": 96.1, "band": "orange"}
    assert o["moved"]["weight"] == 0.5
    f.t("cancel", expect=1)
    assert _profile(f)["reliability"]["score"] == 96.1  # exactly what was shown


def test_warning_then_suspension(flow):
    f = flow
    _history(f, 20, [1])
    reliability.refresh(f.tid, f.c.at)
    assert _profile(f)["reliability"]["band"] == "orange"
    f.book(5 * H)
    f.t("cancel")
    assert _profile(f)["reliability"]["band"] == "red" and f.w.notifications(f.tid, "reliability_warning")
    assert not reliability.paused(_profile(f), f.c.at)
    booked = f.book(4 * D).aid
    offered = f.request(5 * D).aid
    f.t("offer", slotIds=[f.slot(6 * D)])
    accepted = f.request(7 * D).aid
    f.t("accept")
    waiting = f.request(8 * D).aid
    f.book(5 * H)
    f.t("cancel")
    t = _profile(f)
    assert t["bookingsPausedUntil"] == f.c.at + 30 * D and t["verificationStatus"] == "Verified"
    assert [f.w.appt(x)["status"] for x in (booked, offered, accepted, waiting)] == [
        "Confirmed", "Cancelled", "Accepted", "Cancelled"]
    f.aid = accepted
    f.u("pay", amount=3000)
    r = f.w.post(f.utok, "/appointments", therapistId=f.tid, slotId=f.slot(10 * D))
    assert r.status_code == 404 and "right now" in r.json()["detail"]
    o = f.w.api.get("/therapists/me/reliability", headers=f.w.h(f.ttok)).json()
    assert o["suspension"]["nth"] == 1 and o["suspension"]["permanent"] is False
    # when it ends, what caused it stops counting
    f.c.go(days=30)
    reliability.refresh(f.tid, f.c.at)
    assert _profile(f)["reliability"]["broken"] == 0 and not reliability.paused(_profile(f), f.c.at)


def test_suspensions_get_longer_and_follow_the_cnic(world, clock):
    f = Flow(world, clock)
    key = reliability.link_identity(f.tid, "35202-1234567-1")
    world.db.document(f"therapists/{f.tid}").update({"currentCaseId": "c1"})
    world.db.document(f"therapists/{f.tid}/credentials/c1").set({"cnicHash": key})
    for nth, days in [(1, 30), (2, 90), (3, 365), (4, None)]:
        _history(f, 12, [1, 1, 1], days_ago=0)
        reliability.refresh(f.tid, f.c.at)
        until = _profile(f)["bookingsPausedUntil"]
        assert until == (f.c.at + days * D if days else rules.FOREVER)
        reliability.refresh(f.tid, f.c.at)  # already suspended: not again
        assert len(reliability.suspensions(f.tid, _profile(f))) == nth
        if days:
            f.c.go(until + M)
    # the same person opens a new account
    new, _ = world.therapist("Dr. Ayesha Khan")
    assert reliability.link_identity(new, "3520212345671") == key
    world.db.document(f"therapists/{new}").update({"currentCaseId": "c9"})
    world.db.document(f"therapists/{new}/credentials/c9").set({"cnicHash": key})
    reliability.inherit(new)
    assert reliability.paused(world.db.raw(f"therapists/{new}"), f.c.at)
    assert "35202" not in str(world.db.dump("identities/"))


def test_admin_suspension_refunds_and_doesnt_touch_the_score(flow):
    f = flow
    _, admin = f.w.admin()
    ids = [f.book(5 * H).aid, f.request(2 * D).aid]
    r = f.w.post(admin, f"/admin/therapists/{f.tid}/suspend", reason="Licence query")
    assert r.status_code == 200 and r.json()["appointmentsCancelled"] == 2
    paid, unpaid = (f.w.appt(i) for i in ids)
    assert paid["money"]["refund"] == 3000 and paid["uncounted"] and paid["broken"] == []
    assert unpaid["status"] == "Cancelled" and "money" not in unpaid
    assert all(not d["booked"] for d in f.w.db.dump(f"therapists/{f.tid}/availability/").values())


# ------------------------------------------------------------ two people at once
def test_only_one_of_two_simultaneous_actions_wins(flow):
    f = flow.book(5 * D)
    f.t("propose", slotIds=[new := f.slot(8 * D)])
    codes, barrier = [], threading.Barrier(3)

    def go(tok, act, body):
        barrier.wait()
        codes.append(f.w.post(tok, f"/appointments/{f.aid}/{act}", **body).status_code)

    threads = [threading.Thread(target=go, args=x) for x in [
        (f.utok, "pick", {"slotId": new}), (f.ttok, "withdraw", {}), (f.utok, "decline-offer", {})]]
    [t.start() for t in threads]
    [t.join() for t in threads]
    assert sorted(codes) == [200, 409, 409]
    assert len(f.held()) == (1 if f.a()["status"] == "Confirmed" else 0)


def test_client_cant_hold_two_sessions_at_once(flow):
    f = flow.book(5 * D)
    other, _ = f.w.therapist("Dr. Other")
    clash = f.w.slot(other, f.c.at + 5 * D + 20 * M)
    assert f.w.post(f.utok, "/appointments", therapistId=other, slotId=clash).status_code == 409
    first = f.aid
    f.request(7 * D)
    f.t("offer", slotIds=[s := f.w.slot(f.tid, f.c.at + 5 * D + 55 * M), f.slot(9 * D)])
    f.w.db.document(f"appointments/{first}").update({"end": f.c.at + 5 * D + 60 * M})
    assert "already have a session" in f.no(f.utok, "pick", slotId=s)


# ------------------------------------------------------------ reviews
def test_public_review_has_no_trace_of_the_client(world, clock):
    f = Flow(world, clock)
    ids = []
    for stars, text in [(5, "Calm and patient."), (4, "")]:
        aid = world.appointment(f.tid, f.uid, clock.at - D, status="Completed")
        ids.append(aid)
        assert world.post(f.utok, f"/appointments/{aid}/rating", stars=stars, text=text).status_code == 200
    assert _profile(f)["reviews"] == {"stars": [0, 0, 0, 1, 1], "count": 2, "average": 4.5}
    docs = world.db.dump(f"therapists/{f.tid}/reviews/")
    assert all(set(d) == {"stars", "text", "month"} for d in docs.values()) and len(docs) == 2
    assert not any(x in str(docs) for x in [f.uid, *ids, "Sara"])
    assert "Calm" not in str(world.appt(ids[0]))
    assert world.post(f.utok, f"/appointments/{ids[0]}/rating", stars=1).status_code == 409
    long = world.appointment(f.tid, f.uid, clock.at - D, status="Completed")
    assert world.post(f.utok, f"/appointments/{long}/rating", stars=5, text="x" * 501).status_code == 422


def test_one_broken_record_doesnt_stop_the_ticker(flow):
    f = flow
    f.w.db.document("appointments/bad").set({"status": "Accepted", "start": f.c.at + D})  # no payBy
    f.request(3 * D)
    f.c.go(days=1)
    assert ap.tick(f.c.at)["due"] == 1 and f.a()["status"] == "Cancelled"


def test_held_ids_cover_every_state():
    s = lambda i: {"slotId": i}
    assert booking.held_ids({"status": "Pending", "slotId": "a"}) == ["a"]
    assert booking.held_ids({"status": "Offered", "slotId": "a", "offer": {"slots": [s("b"), s("c")]}}) == ["b", "c"]
    assert booking.held_ids({"status": "Confirmed", "slotId": "a", "change": {"slots": [s("d")]}}) == ["a", "d"]
    assert booking.held_ids({"status": "Cancelled", "slotId": "a"}) == []
