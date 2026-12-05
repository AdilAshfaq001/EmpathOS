import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:crypto/crypto.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';

import '../config.dart';
import 'models.dart';

/// The journal lock (Journal spec, "Lock Journal"): a 4–6 digit PIN asked every
/// time the journal opens. Only a salted PBKDF2 hash is stored, in
/// users/{uid}/private/journalLock, so the lock follows the client to a new
/// phone and works offline. Forgot PIN emails a sign-in link to the address
/// the client logs in with; the page it opens turns the lock off.
abstract class JournalLockRepository {
  Stream<JournalLock?> watch(String uid);
  Future<void> setPin(String uid, String pin);
  Future<void> turnOff(String uid);

  /// Whether [pin] opens [lock] (worked out on the phone).
  Future<bool> check(JournalLock lock, String pin);

  /// Emails the reset link. Throws a message for people when it can't.
  Future<void> sendReset(String uid);
}

class FirestoreJournalLockRepository implements JournalLockRepository {
  FirestoreJournalLockRepository(this._db, this._auth);

  final FirebaseFirestore _db;
  final FirebaseAuth _auth;

  static const iterations = 20000;

  DocumentReference<Map<String, dynamic>> _ref(String uid) => _db.doc('users/$uid/private/journalLock');

  @override
  Stream<JournalLock?> watch(String uid) => _ref(uid).snapshots().map((d) => JournalLock.fromMap(d.data()));

  @override
  Future<void> setPin(String uid, String pin) async {
    final salt = _salt();
    final hash = await compute(_hashPin, (pin, salt, iterations));
    _ref(uid)
        .set({
          'salt': salt,
          'hash': hash,
          'iterations': iterations,
          'digits': pin.length,
          'setAt': FieldValue.serverTimestamp(),
          'resetAt': null,
        })
        .catchError((Object e) => debugPrint('journal lock upload failed: $e'));
  }

  @override
  Future<void> turnOff(String uid) async {
    _ref(uid).delete().catchError((Object e) => debugPrint('journal lock upload failed: $e'));
  }

  @override
  Future<bool> check(JournalLock lock, String pin) async {
    if (!lock.on) return true;
    final h = await compute(_hashPin, (pin, lock.salt!, lock.iterations));
    return _same(h, lock.hash!);
  }

  @override
  Future<void> sendReset(String uid) async {
    final email = _auth.currentUser?.email;
    if (email == null || email.isEmpty) throw const LockError("Your account has no email address to send a link to.");
    final url = Uri.parse(pinResetUrl).replace(queryParameters: {'uid': uid, 'email': email}).toString();
    try {
      await _auth.sendSignInLinkToEmail(
        email: email,
        actionCodeSettings: ActionCodeSettings(url: url, handleCodeInApp: true),
      );
    } on FirebaseAuthException catch (e) {
      debugPrint('pin reset email failed: ${e.code}');
      throw LockError(
        e.code == 'network-request-failed'
            ? "Can't send the email without a connection. Try again when you're online."
            : "We couldn't send the email. Please try again in a moment.",
      );
    }
  }

  static String _salt() {
    final r = Random.secure();
    return base64Encode(Uint8List.fromList(List.generate(16, (_) => r.nextInt(256))));
  }

  static bool _same(String a, String b) {
    if (a.length != b.length) return false;
    var d = 0;
    for (var i = 0; i < a.length; i++) {
      d |= a.codeUnitAt(i) ^ b.codeUnitAt(i);
    }
    return d == 0;
  }
}

class LockError implements Exception {
  const LockError(this.message);
  final String message;
  @override
  String toString() => message;
}

/// PBKDF2-HMAC-SHA256, 32 bytes, base64.
String _hashPin((String, String, int) args) {
  final (pin, salt, rounds) = args;
  return base64Encode(pbkdf2(utf8.encode(pin), base64Decode(salt), rounds));
}

@visibleForTesting
Uint8List pbkdf2(List<int> password, List<int> salt, int rounds, {int length = 32}) {
  final mac = Hmac(sha256, password);
  final out = BytesBuilder();
  var block = 1;
  while (out.length < length) {
    var u = mac.convert([...salt, block >> 24 & 0xff, block >> 16 & 0xff, block >> 8 & 0xff, block & 0xff]).bytes;
    final t = Uint8List.fromList(u);
    for (var i = 1; i < rounds; i++) {
      u = mac.convert(u).bytes;
      for (var j = 0; j < t.length; j++) {
        t[j] ^= u[j];
      }
    }
    out.add(t);
    block++;
  }
  return out.toBytes().sublist(0, length);
}

/// Hashes on the current isolate (tests).
@visibleForTesting
String hashPinForTest(String pin, String salt, int rounds) => _hashPin((pin, salt, rounds));
