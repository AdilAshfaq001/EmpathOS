import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';

import 'api.dart';
import 'models.dart';

/// Journal entries and what the client shares (sections 3.9 and 3.13).
///
/// Every write lands in Firestore's store on the phone straight away and
/// uploads by itself when there's a connection, so nothing here waits for the
/// server (an offline write only completes once it's uploaded). The entry id
/// is made on the phone, so a retried upload is still one entry (FR7.8, FR7.9).
abstract class JournalRepository {
  /// The client's entries, newest first, updated live (also while offline).
  Stream<List<JournalEntry>> watchEntries(String uid);

  /// The client's journal shares, active and stopped.
  Stream<List<JournalShare>> watchShares(String uid);

  /// A new entry id, made on the phone.
  String newId(String uid);

  /// [source] is 'voice' for an entry that was spoken (then checked), else 'text'.
  Future<void> create(
    String uid,
    String id, {
    required String title,
    required String text,
    required DateTime at,
    String source = 'text',
  });
  Future<void> edit(
    String uid,
    JournalEntry entry, {
    required String title,
    required String text,
    required DateTime at,
  });

  /// Deletes the entry (its topics live on it, so they go too) and stops every
  /// active share of it, in one write (FR7.7).
  Future<void> delete(String uid, String id, {Iterable<JournalShare> activeShares = const []});

  /// Shares an entry with a therapist; [previous] is an earlier, stopped share of it.
  Future<void> share(String uid, String therapistId, String jid, {JournalShare? previous});
  Future<void> stopSharing(JournalShare share);
}

class FirestoreJournalRepository implements JournalRepository {
  FirestoreJournalRepository(this._db, this._api);

  final FirebaseFirestore _db;
  final Api _api;

  /// New entries still uploading (id -> the upload). A share of a brand-new
  /// entry can reach the server before the entry is visible to the rules'
  /// exists() check and be refused; it is then sent again once the entry is there.
  final _entryUploads = <String, Future<void>>{};

  CollectionReference<Map<String, dynamic>> _entries(String uid) => _db.collection('users/$uid/journals');

  @override
  Stream<List<JournalEntry>> watchEntries(String uid) => _entries(uid)
      .orderBy('createdAt', descending: true)
      .snapshots(includeMetadataChanges: true)
      .map(
        (s) => s.docs
            .map((d) => JournalEntry.fromMap(d.id, d.data(), pendingUpload: d.metadata.hasPendingWrites))
            .toList(),
      );

  @override
  Stream<List<JournalShare>> watchShares(String uid) => _db
      .collection('shares')
      .where('userId', isEqualTo: uid)
      .snapshots()
      .map(
        (s) => s.docs.map((d) => JournalShare.fromMap(d.id, d.data())).where((x) => x.itemType == 'journal').toList(),
      );

  @override
  String newId(String uid) => _entries(uid).doc().id;

  @override
  Future<void> create(
    String uid,
    String id, {
    required String title,
    required String text,
    required DateTime at,
    String source = 'text',
  }) {
    final write = _entries(uid).doc(id).set({
      'title': title.trim(),
      'text': text.trim(),
      'source': source == 'voice' ? 'voice' : 'text',
      'clientId': id,
      'createdAt': Timestamp.fromDate(at), // when it was written, even if it uploads later
      'editedAt': null,
      'version': 1,
      'analysisStatus': 'pending',
    });
    _entryUploads[id] = write.catchError((_) {});
    _upload(write, then: () => _analyze(id));
    return Future.value();
  }

  @override
  Future<void> edit(
    String uid,
    JournalEntry entry, {
    required String title,
    required String text,
    required DateTime at,
  }) {
    _upload(
      _entries(uid).doc(entry.id).update({
        'title': title.trim(),
        'text': text.trim(),
        'editedAt': Timestamp.fromDate(at),
        'version': FieldValue.increment(1),
        'analysisStatus': 'pending', // old topics now describe an earlier version
      }),
      then: () => _analyze(entry.id),
    );
    return Future.value();
  }

  @override
  Future<void> delete(String uid, String id, {Iterable<JournalShare> activeShares = const []}) {
    final batch = _db.batch();
    for (final s in activeShares) {
      batch.update(_db.doc('shares/${s.id}'), {'revokedAt': FieldValue.serverTimestamp()});
    }
    batch.delete(_entries(uid).doc(id));
    _upload(batch.commit());
    return Future.value();
  }

  @override
  Future<void> share(String uid, String therapistId, String jid, {JournalShare? previous}) {
    final ref = _db.doc('shares/${JournalShare.idFor(uid, therapistId, jid)}');
    if (previous != null) {
      _upload(ref.update({'revokedAt': null, 'sharedAt': FieldValue.serverTimestamp()})); // share again
      return Future.value();
    }
    Future<void> create() => ref.set({
      'userId': uid,
      'therapistId': therapistId,
      'itemType': 'journal',
      'itemRef': jid,
      'sharedAt': FieldValue.serverTimestamp(),
      'revokedAt': null,
    });
    final entryUpload = _entryUploads[jid];
    _upload(
      create().catchError((Object e) async {
        if (entryUpload == null || e is! FirebaseException || e.code != 'permission-denied') throw e;
        await entryUpload; // the entry is on the server now: send the share once more
        await create();
      }),
    );
    return Future.value();
  }

  @override
  Future<void> stopSharing(JournalShare share) {
    _upload(_db.doc('shares/${share.id}').update({'revokedAt': FieldValue.serverTimestamp()}));
    return Future.value();
  }

  /// Lets the write upload in the background; [then] runs once the server has it.
  void _upload(Future<void> write, {FutureOr<void> Function()? then}) {
    unawaited(
      write.then((_) => then?.call()).catchError((Object e) {
        debugPrint('journal upload failed: $e');
      }),
    );
  }

  /// Asks the backend for topics. If it can't be reached, its scheduled sweep
  /// finds the entry later.
  Future<void> _analyze(String id) async {
    try {
      await _api.post('/journals/$id/analyze');
    } on Object catch (e) {
      debugPrint('topics request failed: $e');
    }
  }
}
