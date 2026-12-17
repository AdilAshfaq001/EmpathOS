import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';

import 'api.dart';
import 'models.dart';

abstract class ConsentsRepository {
  /// Whether the client accepted "This call is not recorded" for this therapist.
  Future<bool> hasCallNotice(String uid, String therapistId);
  Future<void> acceptCallNotice(String uid, String therapistId);

  /// Whether the client ticked "I understand" on how booking works (booking
  /// policy, section 9), for the current version of the rules.
  Stream<bool> watchBookingRules(String uid);

  /// Waits until the server has it, because the backend checks it on the first request.
  Future<void> acceptBookingRules(String uid);

  /// Whether the client has read the journal privacy notice (section 3.1,
  /// FR2.9: before the first journal capture), live and offline.
  Stream<bool> watchJournalNotice(String uid);

  /// Records it on the phone at once; it uploads when there's a connection.
  Future<void> acceptJournalNotice(String uid);

  /// Whether the client accepted the one-time Generate prompt notice (the
  /// entry's title, text and photos go to Gemini), live and offline.
  Stream<bool> watchPromptsNotice(String uid);
  Future<void> acceptPromptsNotice(String uid);

  /// Whether the client has spoken an entry before.
  Stream<bool> watchUsedVoice(String uid);
  Future<void> markUsedVoice(String uid);
}

/// users/{uid}/consents/{type} (section 6); the notice is accepted once per
/// therapist (section 3.15 step 3).
class FirestoreConsentsRepository implements ConsentsRepository {
  FirestoreConsentsRepository(this._db);

  final FirebaseFirestore _db;

  static const noticeVersion = 1;

  DocumentReference<Map<String, dynamic>> _ref(String uid, String tid) =>
      _db.doc('users/$uid/consents/callNotice_$tid');

  @override
  Future<bool> hasCallNotice(String uid, String therapistId) async {
    try {
      final d = await _ref(uid, therapistId).get();
      return d.exists && d.data()?['granted'] == true;
    } on FirebaseException {
      return false;
    }
  }

  @override
  Future<void> acceptCallNotice(String uid, String therapistId) => _ref(uid, therapistId).set({
        'type': 'callNotice',
        'therapistId': therapistId,
        'granted': true,
        'grantedAt': FieldValue.serverTimestamp(),
        'revokedAt': null,
        'noticeVersion': noticeVersion,
      });

  DocumentReference<Map<String, dynamic>> _booking(String uid) => _db.doc('users/$uid/consents/bookingRules');

  @override
  Stream<bool> watchBookingRules(String uid) => _booking(uid)
      .snapshots()
      .map((d) => d.data()?['granted'] == true && d.data()?['noticeVersion'] == bookingRulesVersion);

  @override
  Future<void> acceptBookingRules(String uid) => _booking(uid).set({
        'type': 'bookingRules',
        'granted': true,
        'grantedAt': FieldValue.serverTimestamp(),
        'revokedAt': null,
        'noticeVersion': bookingRulesVersion,
      }).timeout(
        const Duration(seconds: 20),
        onTimeout: () => throw const ApiError(0, "Can't reach EmpathOS. Check your connection and try again."),
      );

  static const journalNoticeVersion = 1;

  DocumentReference<Map<String, dynamic>> _journal(String uid) => _db.doc('users/$uid/consents/journal');

  @override
  Stream<bool> watchJournalNotice(String uid) => _journal(uid)
      .snapshots()
      .map((d) => d.exists && d.data()?['granted'] == true && d.data()?['revokedAt'] == null);

  @override
  Future<void> acceptJournalNotice(String uid) => _accept(_journal(uid), 'journal', journalNoticeVersion);

  static const promptsNoticeVersion = 1;

  DocumentReference<Map<String, dynamic>> _prompts(String uid) => _db.doc('users/$uid/consents/journalPrompts');

  @override
  Stream<bool> watchPromptsNotice(String uid) => _prompts(uid)
      .snapshots()
      .map((d) => d.exists && d.data()?['granted'] == true && d.data()?['revokedAt'] == null);

  @override
  Future<void> acceptPromptsNotice(String uid) => _accept(_prompts(uid), 'journalPrompts', promptsNoticeVersion);

  DocumentReference<Map<String, dynamic>> _prefs(String uid) => _db.doc('users/$uid/private/journalPrefs');

  @override
  Stream<bool> watchUsedVoice(String uid) => _prefs(uid).snapshots().map((d) => d.data()?['usedVoice'] == true);

  @override
  Future<void> markUsedVoice(String uid) {
    unawaited(
      _prefs(uid)
          .set({'usedVoice': true}, SetOptions(merge: true))
          .catchError((Object e) => debugPrint('journal prefs upload failed: $e')),
    );
    return Future.value();
  }

  /// Written to the phone's store straight away; uploads by itself.
  Future<void> _accept(DocumentReference<Map<String, dynamic>> ref, String type, int version) {
    unawaited(ref
        .set({
          'type': type,
          'granted': true,
          'grantedAt': FieldValue.serverTimestamp(),
          'revokedAt': null,
          'noticeVersion': version,
        })
        .catchError((Object e) => debugPrint('$type notice upload failed: $e')));
    return Future.value();
  }
}

/// Consent for the face check (Me > Face check): users/{uid}/consents/faceCheck.
/// Kept apart from [ConsentsRepository] so its other implementations don't change.
class FaceCheckConsent {
  FaceCheckConsent(this._db);

  final FirebaseFirestore _db;

  static const noticeVersion = 1;

  DocumentReference<Map<String, dynamic>> _ref(String uid) => _db.doc('users/$uid/consents/faceCheck');

  /// Accepted, not withdrawn, for the current wording; live and offline.
  Stream<bool> watch(String uid) => _ref(uid).snapshots().map((d) =>
      d.data()?['granted'] == true && d.data()?['revokedAt'] == null && d.data()?['noticeVersion'] == noticeVersion);

  /// Written to the phone's store straight away; uploads by itself.
  Future<void> accept(String uid) {
    unawaited(_ref(uid)
        .set({
          'type': 'faceCheck',
          'granted': true,
          'grantedAt': FieldValue.serverTimestamp(),
          'revokedAt': null,
          'noticeVersion': noticeVersion,
        })
        .catchError((Object e) => debugPrint('faceCheck consent upload failed: $e')));
    return Future.value();
  }

  Future<void> withdraw(String uid) {
    unawaited(_ref(uid)
        .set({'granted': false, 'revokedAt': FieldValue.serverTimestamp()}, SetOptions(merge: true))
        .catchError((Object e) => debugPrint('faceCheck consent upload failed: $e')));
    return Future.value();
  }
}
