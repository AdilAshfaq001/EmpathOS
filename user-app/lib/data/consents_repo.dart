import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';

abstract class ConsentsRepository {
  /// Whether the client accepted "This call is not recorded" for this therapist.
  Future<bool> hasCallNotice(String uid, String therapistId);
  Future<void> acceptCallNotice(String uid, String therapistId);

  /// Whether the client has read the journal privacy notice (section 3.1,
  /// FR2.9: before the first journal capture), live and offline.
  Stream<bool> watchJournalNotice(String uid);

  /// Records it on the phone at once; it uploads when there's a connection.
  Future<void> acceptJournalNotice(String uid);

  /// Whether the client accepted the one-time Generate prompt notice (the
  /// entry's title, text and photos go to Gemini), live and offline.
  Stream<bool> watchPromptsNotice(String uid);
  Future<void> acceptPromptsNotice(String uid);

  /// Whether the client has spoken an entry before (then the speech model is
  /// loaded as soon as the editor opens).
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
