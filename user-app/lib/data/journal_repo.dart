import 'dart:async';
import 'dart:convert';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';

import '../features/journal/rich/rich_doc.dart';
import 'api.dart';
import 'journal_photos.dart';
import 'models.dart';

/// What Generate prompt came back with.
class PromptResult {
  const PromptResult(this.prompts);

  /// 2–3 questions to write more about; empty when there was nothing to go on.
  final List<String> prompts;
}

/// "Something that seemed to help" on the Insights screen, with the entries it
/// came from.
class HelpedNote {
  const HelpedNote(this.note, this.entryIds);

  final String note;
  final List<String> entryIds;
}

/// Journal entries and what the client shares (Journal spec).
///
/// Every write lands in Firestore's store on the phone straight away and
/// uploads by itself when there's a connection, so nothing here waits for the
/// server (an offline write only completes once it's uploaded). Entry and
/// photo ids are made on the phone, so a retried upload is still one entry
/// (FR7.8, FR7.9); photos saved offline upload with their entry.
abstract class JournalRepository {
  /// The client's entries, newest first, updated live (also while offline).
  Stream<List<JournalEntry>> watchEntries(String uid);

  /// The client's journal shares, active and stopped.
  Stream<List<JournalShare>> watchShares(String uid);

  /// A new entry id, made on the phone.
  String newId(String uid);

  /// A new photo id, made on the phone.
  String newPhotoId(String uid);

  /// [source] is 'voice' when the whole entry was spoken, else 'text'.
  Future<void> create(
    String uid,
    String id, {
    required String title,
    required RichDoc doc,
    required DateTime at,
    String source = 'text',
    List<PreparedPhoto> photos = const [],
  });

  Future<void> edit(
    String uid,
    JournalEntry entry, {
    required String title,
    required RichDoc doc,
    required DateTime at,
    List<PreparedPhoto> addPhotos = const [],
    Set<String> removePhotos = const {},
  });

  Future<void> setBookmarked(String uid, String id, bool on);

  /// Deletes the entry with its photos (its topics live on it, so they go too)
  /// and stops every active share of it, in one write (FR7.7).
  Future<void> delete(String uid, JournalEntry entry, {Iterable<JournalShare> activeShares = const []});

  /// One photo, from the phone's store when it's there.
  Future<Uint8List?> photo(String uid, String jid, String photoId);

  /// Shares an entry with a therapist; [previous] is an earlier, stopped share of it.
  Future<void> share(String uid, String therapistId, String jid, {JournalShare? previous});
  Future<void> stopSharing(JournalShare share);

  /// Generate prompt: Gemini reads the title, text and photos and suggests
  /// questions (needs a connection).
  Future<PromptResult> prompts({required String title, required String text, List<Uint8List> photos = const []});

  /// Gemini's note on what seemed to help in a week (null: nothing stood out).
  Future<HelpedNote?> helpedNote(DateTime weekStart);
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

  DocumentReference<Map<String, dynamic>> _photo(String uid, String jid, String pid) =>
      _db.doc('users/$uid/journals/$jid/photos/$pid');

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
  String newPhotoId(String uid) => _db.collection('users/$uid/journals').doc().id;

  /// The stored fields of [doc]: plain text always, the formatted body only
  /// when there is formatting.
  static Map<String, dynamic> textFields(String title, RichDoc doc) {
    final d = doc.trimmed();
    return {
      'title': title.trim(),
      'text': d.text,
      'body': d.hasFormatting ? d.encode() : null,
    };
  }

  static Map<String, dynamic> photoDoc(PreparedPhoto p, DateTime at) => {
    'data': Blob(p.bytes),
    'createdAt': Timestamp.fromDate(at),
  };

  static JournalPhotoRef photoRef(PreparedPhoto p) =>
      JournalPhotoRef(id: p.id, thumb: p.thumb, width: p.width, height: p.height);

  @override
  Future<void> create(
    String uid,
    String id, {
    required String title,
    required RichDoc doc,
    required DateTime at,
    String source = 'text',
    List<PreparedPhoto> photos = const [],
  }) {
    final batch = _db.batch();
    for (final p in photos.take(JournalEntry.maxPhotos)) {
      batch.set(_photo(uid, id, p.id), photoDoc(p, at));
    }
    batch.set(_entries(uid).doc(id), {
      ...textFields(title, doc),
      'source': source == 'voice' ? 'voice' : 'text',
      'clientId': id,
      'createdAt': Timestamp.fromDate(at), // when it was written, even if it uploads later
      'editedAt': null,
      'version': 1,
      'analysisStatus': 'pending',
      'bookmarked': false,
      'photos': [for (final p in photos.take(JournalEntry.maxPhotos)) photoRef(p).toMap()],
    });
    final write = batch.commit();
    _entryUploads[id] = write.catchError((_) {});
    _upload(write, then: () => _analyze(id));
    return Future.value();
  }

  @override
  Future<void> edit(
    String uid,
    JournalEntry entry, {
    required String title,
    required RichDoc doc,
    required DateTime at,
    List<PreparedPhoto> addPhotos = const [],
    Set<String> removePhotos = const {},
  }) {
    final batch = _db.batch();
    for (final pid in removePhotos) {
      batch.delete(_photo(uid, entry.id, pid));
    }
    final kept = entry.photos.where((p) => !removePhotos.contains(p.id)).toList();
    final added = addPhotos.take(JournalEntry.maxPhotos - kept.length).toList();
    for (final p in added) {
      batch.set(_photo(uid, entry.id, p.id), photoDoc(p, at));
    }
    batch.update(_entries(uid).doc(entry.id), {
      ...textFields(title, doc),
      'photos': [...kept.map((p) => p.toMap()), ...added.map((p) => photoRef(p).toMap())],
      'editedAt': Timestamp.fromDate(at),
      'version': FieldValue.increment(1),
      'analysisStatus': 'pending', // old topics now describe an earlier version
    });
    _upload(batch.commit(), then: () => _analyze(entry.id));
    return Future.value();
  }

  @override
  Future<void> setBookmarked(String uid, String id, bool on) {
    _upload(_entries(uid).doc(id).update({'bookmarked': on}));
    return Future.value();
  }

  @override
  Future<void> delete(String uid, JournalEntry entry, {Iterable<JournalShare> activeShares = const []}) {
    final batch = _db.batch();
    for (final s in activeShares) {
      batch.update(_db.doc('shares/${s.id}'), {'revokedAt': FieldValue.serverTimestamp()});
    }
    for (final p in entry.photos) {
      batch.delete(_photo(uid, entry.id, p.id));
    }
    batch.delete(_entries(uid).doc(entry.id));
    _upload(batch.commit());
    return Future.value();
  }

  @override
  Future<Uint8List?> photo(String uid, String jid, String photoId) async {
    final ref = _photo(uid, jid, photoId);
    DocumentSnapshot<Map<String, dynamic>>? snap;
    try {
      snap = await ref.get(const GetOptions(source: Source.cache));
    } on FirebaseException {
      snap = null;
    }
    if (snap == null || !snap.exists) snap = await ref.get();
    final d = snap.data()?['data'];
    return d is Blob ? d.bytes : null;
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

  @override
  Future<PromptResult> prompts({required String title, required String text, List<Uint8List> photos = const []}) async {
    final r = await _api.post('/journals/prompts', {
      'title': title,
      'text': text,
      'photos': [for (final p in photos.take(JournalEntry.maxPhotos)) base64Encode(p)],
    });
    final list = r['prompts'];
    return PromptResult(list is List ? list.whereType<String>().where((s) => s.trim().isNotEmpty).toList() : const []);
  }

  @override
  Future<HelpedNote?> helpedNote(DateTime weekStart) async {
    final start = DateTime(weekStart.year, weekStart.month, weekStart.day);
    final end = start.add(const Duration(days: 7));
    final r = await _api.post('/journals/insights/helped', {
      'start': start.toUtc().toIso8601String(),
      'end': end.toUtc().toIso8601String(),
    });
    final note = r['note'];
    if (note is! String || note.trim().isEmpty) return null;
    final ids = r['entryIds'];
    return HelpedNote(note.trim(), ids is List ? ids.whereType<String>().toList() : const []);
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
