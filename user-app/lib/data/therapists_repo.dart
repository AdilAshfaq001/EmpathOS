import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';

import 'models.dart';

abstract class TherapistsRepository {
  /// Verified therapists with a published profile, by name.
  Stream<List<Therapist>> watchPublished();

  /// One profile; null once it is hidden (unpublished, suspended or expired).
  Stream<Therapist?> watchOne(String tid);

  /// Times from now on, earliest first, also the taken ones ([Slot.booked]).
  /// Updates live, so a time someone else books is crossed out.
  Stream<List<Slot>> watchSlots(String tid);

  /// The next free time, for the discovery cards.
  Stream<Slot?> watchNextFree(String tid);

  /// Written reviews, newest month first.
  Stream<List<Review>> watchReviews(String tid);

  /// The therapist's photo; null when there is none or it can't be read
  /// (the profile is hidden).
  Future<TherapistPhoto?> photo(String tid);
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

  List<Slot> _coming(QuerySnapshot<Map<String, dynamic>> s) {
    final now = _now();
    return s.docs.map((d) => Slot.fromMap(d.id, d.data())).whereType<Slot>().where((x) => x.start.isAfter(now)).toList();
  }

  @override
  Stream<List<Slot>> watchSlots(String tid) =>
      _upcoming(tid, 800).snapshots().map(_coming).transform(_hiddenAsEmpty());

  @override
  Stream<Slot?> watchNextFree(String tid) => _upcoming(tid, 25)
      .snapshots()
      .map((s) => _coming(s).where((x) => !x.booked).firstOrNull)
      .transform(_hiddenAsNull());

  @override
  Stream<List<Review>> watchReviews(String tid) => _db
      .collection('therapists/$tid/reviews')
      .orderBy('month', descending: true)
      .limit(100)
      .snapshots()
      .map((s) => s.docs.map((d) => Review.fromMap(d.id, d.data())).where((r) => r.text.isNotEmpty).toList())
      .transform(_hiddenAsEmpty());

  @override
  Future<TherapistPhoto?> photo(String tid) async {
    try {
      final d = (await _db.doc('therapists/$tid/public/photo').get()).data();
      final data = d?['data'];
      if (data is! Blob) return null;
      return TherapistPhoto((d?['version'] as num?)?.toInt() ?? 0, data.bytes);
    } on FirebaseException {
      return null;
    }
  }
}

/// Once a profile is hidden the rules refuse the read: treat it as gone.
StreamTransformer<T?, T?> _hiddenAsNull<T>() => StreamTransformer.fromHandlers(
      handleError: (e, st, sink) =>
          e is FirebaseException && e.code == 'permission-denied' ? sink.add(null) : sink.addError(e, st),
    );

StreamTransformer<List<T>, List<T>> _hiddenAsEmpty<T>() => StreamTransformer.fromHandlers(
      handleError: (e, st, sink) =>
          e is FirebaseException && e.code == 'permission-denied' ? sink.add(<T>[]) : sink.addError(e, st),
    );
