import 'package:firebase_auth/firebase_auth.dart';

import 'api.dart';
import 'models.dart';

/// A sign-in or sign-up problem, worded for the person using the app.
class AuthFailure implements Exception {
  const AuthFailure(this.message);
  final String message;

  @override
  String toString() => message;
}

abstract class AuthRepository {
  /// The signed-in person, again whenever their token (and so their role) changes.
  Stream<AppUser?> watch();
  Future<void> signIn(String email, String password);
  Future<void> signUp(String name, String email, String password);

  /// Always succeeds from the caller's point of view (FR1.4).
  Future<void> sendPasswordReset(String email);
  Future<void> signOut();
}

/// Section 3.1: users sign up with email and password; the backend gives the
/// account role=user (POST /users/me/init), which the app then reads from a
/// refreshed ID token. Therapist and admin emails can't use the app.
class FirebaseAuthRepository implements AuthRepository {
  FirebaseAuthRepository(this._auth, this._api);

  final FirebaseAuth _auth;
  final Api _api;

  static const wrongApp =
      'This email is for the EmpathOS therapist portal. Sign in there, or use a different email for the app.';

  @override
  Stream<AppUser?> watch() => _auth.idTokenChanges().asyncMap((u) async {
        if (u == null) return null;
        final t = await u.getIdTokenResult();
        return AppUser(
          uid: u.uid,
          email: u.email ?? '',
          role: (t.claims?['role'] as String?) ?? '',
          displayName: u.displayName ?? '',
        );
      });

  @override
  Future<void> signIn(String email, String password) async {
    try {
      await _auth.signInWithEmailAndPassword(email: email.trim(), password: password);
    } on FirebaseAuthException catch (e) {
      throw AuthFailure(signInMessage(e.code));
    }
    await _finishSetup();
  }

  @override
  Future<void> signUp(String name, String email, String password) async {
    try {
      final cred = await _auth.createUserWithEmailAndPassword(email: email.trim(), password: password);
      await cred.user?.updateDisplayName(name.trim());
    } on FirebaseAuthException catch (e) {
      throw AuthFailure(signUpMessage(e.code));
    }
    await _finishSetup(name: name.trim());
  }

  /// Give a new account its role (or finish a sign-up that was interrupted),
  /// and keep therapist and admin accounts out of the app.
  Future<void> _finishSetup({String? name}) async {
    final u = _auth.currentUser;
    if (u == null) throw const AuthFailure('Sign-in didn\'t finish. Please try again.');
    try {
      var role = (await u.getIdTokenResult(true)).claims?['role'] as String? ?? '';
      if (role.isEmpty) {
        var display = (name ?? u.displayName ?? '').trim();
        if (display.isEmpty) display = (u.email ?? 'Me').split('@').first;
        if (display.length > 40) display = display.substring(0, 40);
        await _api.post('/users/me/init', {'displayName': display});
        role = (await u.getIdTokenResult(true)).claims?['role'] as String? ?? '';
      }
      if (role != 'user') {
        await _auth.signOut();
        throw const AuthFailure(wrongApp);
      }
    } on ApiError catch (e) {
      if (e.status == 409) {
        await _auth.signOut();
        throw const AuthFailure(wrongApp);
      }
      throw AuthFailure(e.message);
    } on FirebaseAuthException catch (e) {
      throw AuthFailure(signInMessage(e.code));
    }
  }

  @override
  Future<void> sendPasswordReset(String email) async {
    try {
      await _auth.sendPasswordResetEmail(email: email.trim());
    } on FirebaseAuthException catch (e) {
      // The reply never says whether the email has an account (FR1.4).
      if (e.code == 'network-request-failed') throw AuthFailure(signInMessage(e.code));
    }
  }

  @override
  Future<void> signOut() => _auth.signOut();

  /// Never says which of email or password was wrong (FR1.2).
  static String signInMessage(String code) => switch (code) {
        'invalid-credential' ||
        'wrong-password' ||
        'user-not-found' ||
        'invalid-email' ||
        'INVALID_LOGIN_CREDENTIALS' =>
          "That email and password don't match an account.",
        'too-many-requests' => 'Too many attempts. Please wait a few minutes and try again.',
        'network-request-failed' => "Can't reach EmpathOS. Check your connection and try again.",
        'user-disabled' => 'This account has been turned off.',
        _ => "Sign-in didn't work. Please try again.",
      };

  static String signUpMessage(String code) => switch (code) {
        'email-already-in-use' => 'An account with this email already exists. Try signing in instead.',
        'invalid-email' => 'Enter a valid email address.',
        'weak-password' => 'Choose a stronger password: at least 8 characters.',
        'network-request-failed' => "Can't reach EmpathOS. Check your connection and try again.",
        'too-many-requests' => 'Too many attempts. Please wait a few minutes and try again.',
        _ => "We couldn't create your account. Please try again.",
      };
}
