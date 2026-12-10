import 'package:cloud_firestore/cloud_firestore.dart';

import '../config.dart';
import 'api.dart';
import 'models.dart';

abstract class AppointmentsRepository {
  /// The client's appointments, updated live (the rules let them read their own).
  Stream<List<Appointment>> watchMine(String uid);
  Stream<Appointment?> watchOne(String aid);

  /// Minutes before the start when "Join" opens (config/app, section 3.12).
  Stream<int> watchJoinWindowMin();

  /// Request a time; nothing is paid until the therapist accepts. Returns the appointment id.
  Future<String> book({required String therapistId, required String slotId, String note = ''});

  /// Choose one of the times the therapist offered, for a request or a reschedule.
  Future<void> pick(String aid, String slotId);

  /// None of the offered times work.
  Future<void> declineOffer(String aid);

  /// The demo payment; [amount] is what the screen showed.
  Future<void> pay(String aid, int amount);

  /// Ask the therapist for another time. The booking stays until they agree.
  /// [percent] is the refund rate the client was shown: the most they can get
  /// back after the move. If it changed, the backend refuses (409).
  Future<void> reschedule(String aid, String slotId, {required int percent});

  /// Take back a request, an unpaid booking or a reschedule request. Costs nothing.
  Future<void> withdraw(String aid);

  /// What cancelling or rescheduling would do right now.
  Future<ChangeOptions> options(String aid);

  /// Cancel a booked session. [refund] is the amount the client was shown: if
  /// it isn't that any more, the backend refuses (409) and nothing happens.
  Future<void> cancel(String aid, {required int refund});

  /// Other therapists with an open time close to this one.
  Future<List<FreeAround>> freeAround(DateTime at, {String exclude = ''});

  /// Checks the rules on the backend and returns a LiveKit URL and token.
  Future<JoinInfo> join(String aid);

  /// Asks the backend to read who is in the room from LiveKit (attendance).
  Future<void> syncPresence(String aid);

  /// One public review per completed session; the words are optional.
  Future<void> rate(String aid, int stars, {String text = ''});

  /// The client's answer, in the call, when the therapist asks to end early.
  Future<void> answerEndRequest(String aid, {required bool agreed});
}

/// Reads from Firestore; every change goes through the backend, because the
/// rules give clients read-only access to appointments.
class ApiAppointmentsRepository implements AppointmentsRepository {
  ApiAppointmentsRepository(this._db, this._api);

  final FirebaseFirestore _db;
  final Api _api;

  @override
  Stream<List<Appointment>> watchMine(String uid) => _db
      .collection('appointments')
      .where('userId', isEqualTo: uid)
      .snapshots()
      .map((s) => s.docs.map((d) => Appointment.fromMap(d.id, d.data())).whereType<Appointment>().toList());

  @override
  Stream<Appointment?> watchOne(String aid) =>
      _db.doc('appointments/$aid').snapshots().map((d) => d.exists ? Appointment.fromMap(d.id, d.data()!) : null);

  @override
  Stream<int> watchJoinWindowMin() => _db
      .doc('config/app')
      .snapshots()
      .map((d) => (d.data()?['joinWindowMin'] as num?)?.toInt() ?? defaultJoinWindowMin)
      .handleError((_) {});

  @override
  Future<String> book({required String therapistId, required String slotId, String note = ''}) async {
    final r = await _api.post('/appointments', {'therapistId': therapistId, 'slotId': slotId, 'note': note.trim()});
    return r['appointmentId'] as String;
  }

  @override
  Future<void> pick(String aid, String slotId) => _api.post('/appointments/$aid/pick', {'slotId': slotId});

  @override
  Future<void> declineOffer(String aid) => _api.post('/appointments/$aid/decline-offer');

  @override
  Future<void> pay(String aid, int amount) => _api.post('/appointments/$aid/pay', {'amount': amount});

  @override
  Future<void> reschedule(String aid, String slotId, {required int percent}) =>
      _api.post('/appointments/$aid/reschedule', {'slotId': slotId, 'expect': percent});

  @override
  Future<void> withdraw(String aid) => _api.post('/appointments/$aid/withdraw');

  @override
  Future<ChangeOptions> options(String aid) async =>
      ChangeOptions.fromJson(await _api.get('/appointments/$aid/options'));

  @override
  Future<void> cancel(String aid, {required int refund}) =>
      _api.post('/appointments/$aid/cancel', {'expect': refund});

  @override
  Future<List<FreeAround>> freeAround(DateTime at, {String exclude = ''}) async {
    final r = await _api.get('/therapists/free-around', {'at': at.toUtc().toIso8601String(), 'exclude': exclude});
    return [
      for (final t in (r['therapists'] as List? ?? const [])) ?FreeAround.fromJson((t as Map).cast<String, dynamic>()),
    ];
  }

  @override
  Future<JoinInfo> join(String aid) async => JoinInfo.fromJson(await _api.post('/appointments/$aid/join'));

  @override
  Future<void> syncPresence(String aid) => _api.post('/appointments/$aid/presence');

  @override
  Future<void> rate(String aid, int stars, {String text = ''}) =>
      _api.post('/appointments/$aid/rating', {'stars': stars, 'text': text.trim()});

  @override
  Future<void> answerEndRequest(String aid, {required bool agreed}) =>
      _api.post('/appointments/$aid/end-answer', {'agreed': agreed});
}
