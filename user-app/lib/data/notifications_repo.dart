import 'package:cloud_firestore/cloud_firestore.dart';

import 'models.dart';

abstract class NotificationsRepository {
  /// The newest notifications for this person (in-app; push comes later).
  Stream<List<AppNotification>> watch(String uid);
  Future<void> markRead(String id);
}

class FirestoreNotificationsRepository implements NotificationsRepository {
  FirestoreNotificationsRepository(this._db);

  final FirebaseFirestore _db;

  @override
  Stream<List<AppNotification>> watch(String uid) => _db
      .collection('notifications')
      .where('recipientId', isEqualTo: uid)
      .orderBy('createdAt', descending: true) // index in firebase/firestore.indexes.json
      .limit(50)
      .snapshots()
      .map((s) => s.docs.map((d) => AppNotification.fromMap(d.id, d.data())).toList());

  /// The rules allow the recipient to change readAt only.
  @override
  Future<void> markRead(String id) => _db.doc('notifications/$id').update({'readAt': FieldValue.serverTimestamp()});
}
