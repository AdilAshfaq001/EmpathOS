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

  /// Whether the client has read the notice about speaking an entry (FR2.9:
  /// consent per kind of capture), live and offline.
  Stream<bool> watchVoiceNotice(String uid);
  Future<void> acceptVoiceNotice(String uid);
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

  static const voiceNoticeVersion = 1;

  DocumentReference<Map<String, dynamic>> _voice(String uid) => _db.doc('users/$uid/consents/journalVoice');

  @override
  Stream<bool> watchVoiceNotice(String uid) => _voice(uid)
      .snapshots()
      .map((d) => d.exists && d.data()?['granted'] == true && d.data()?['revokedAt'] == null);

  @override
  Future<void> acceptVoiceNotice(String uid) => _accept(_voice(uid), 'journalVoice', voiceNoticeVersion);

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
