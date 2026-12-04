import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';

import 'models.dart';

abstract class TherapistsRepository {
  /// Verified therapists with a published profile, by name.
  Stream<List<Therapist>> watchPublished();

  /// One profile; null once it is hidden (unpublished, suspended or expired).
  Stream<Therapist?> watchOne(String tid);

  /// Free times from now on, earliest first. Updates live, so a time someone
  /// else books disappears.
  Stream<List<Slot>> watchFreeSlots(String tid);

  /// The next free time, for the discovery cards.
  Stream<Slot?> watchNextFree(String tid);
}

/// Reads therapists straight from Firestore; the security rules only let
/// anyone read Verified, published profiles and their slots (section 6).
class FirestoreTherapistsRepository implements TherapistsRepository {
  FirestoreTherapistsRepository(this._db, {DateTime Function()? now}) : _now = now ?? DateTime.now;

  final FirebaseFirestore _db;
  final DateTime Function() _now;

  @override
  Stream<List<Therapist>> watchPublished() => _db
      .collection('therapists')
      .where('verificationStatus', isEqualTo: 'Verified')
      .where('published', isEqualTo: true)
      .snapshots()
      .map((s) => s.docs.map((d) => Therapist.fromMap(d.id, d.data())).where((t) => t.fullName.isNotEmpty).toList()
        ..sort((a, b) => a.fullName.toLowerCase().compareTo(b.fullName.toLowerCase())));

  @override
  Stream<Therapist?> watchOne(String tid) => _db
      .doc('therapists/$tid')
      .snapshots()
      .map((d) => d.exists ? Therapist.fromMap(d.id, d.data()!) : null)
      .transform(_hiddenAsNull());

  Query<Map<String, dynamic>> _upcoming(String tid, int limit) => _db
      .collection('therapists/$tid/availability')
      .where('start', isGreaterThanOrEqualTo: Timestamp.fromDate(_now()))
      .orderBy('start')
      .limit(limit);

  List<Slot> _free(QuerySnapshot<Map<String, dynamic>> s) {
    final now = _now();
    return s.docs
        .map((d) => Slot.fromMap(d.id, d.data()))
        .whereType<Slot>()
        .where((x) => !x.booked && x.start.isAfter(now))
        .toList();
  }

  @override
  Stream<List<Slot>> watchFreeSlots(String tid) =>
      _upcoming(tid, 400).snapshots().map(_free).transform(_hiddenAsEmpty());

  @override
  Stream<Slot?> watchNextFree(String tid) => _upcoming(tid, 25)
      .snapshots()
      .map((s) {
        final free = _free(s);
        return free.isEmpty ? null : free.first;
      })
      .transform(_hiddenAsNull());
}

/// Once a profile is hidden the rules refuse the read: treat it as gone.
StreamTransformer<T?, T?> _hiddenAsNull<T>() => StreamTransformer.fromHandlers(
      handleError: (e, st, sink) =>
          e is FirebaseException && e.code == 'permission-denied' ? sink.add(null) : sink.addError(e, st),
    );

StreamTransformer<List<Slot>, List<Slot>> _hiddenAsEmpty() => StreamTransformer.fromHandlers(
      handleError: (e, st, sink) =>
          e is FirebaseException && e.code == 'permission-denied' ? sink.add(const []) : sink.addError(e, st),
    );
