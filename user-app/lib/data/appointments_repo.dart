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

  /// Request a time; the booking starts as Pending. Returns the appointment id.
  Future<String> book({required String therapistId, required String slotId, String? mode, String note = ''});
  Future<void> reschedule(String aid, {required String slotId, String? mode});
  Future<void> cancel(String aid, {String reason = ''});

  /// Checks the rules on the backend and returns a LiveKit URL and token.
  Future<JoinInfo> join(String aid);

  /// Asks the backend to read who is in the room from LiveKit (attendance).
  Future<void> syncPresence(String aid);
  Future<void> rate(String aid, int stars);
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
  Future<String> book({required String therapistId, required String slotId, String? mode, String note = ''}) async {
    final r = await _api.post('/appointments', {
      'therapistId': therapistId,
      'slotId': slotId,
      'mode': ?mode,
      'note': note.trim(),
    });
    return r['appointmentId'] as String;
  }

  @override
  Future<void> reschedule(String aid, {required String slotId, String? mode}) =>
      _api.post('/appointments/$aid/reschedule', {'slotId': slotId, 'mode': ?mode});

  @override
  Future<void> cancel(String aid, {String reason = ''}) =>
      _api.post('/appointments/$aid/cancel', {'reason': reason.trim()});

  @override
  Future<JoinInfo> join(String aid) async => JoinInfo.fromJson(await _api.post('/appointments/$aid/join'));

  @override
  Future<void> syncPresence(String aid) => _api.post('/appointments/$aid/presence');

  @override
  Future<void> rate(String aid, int stars) => _api.post('/appointments/$aid/rating', {'stars': stars});
}
