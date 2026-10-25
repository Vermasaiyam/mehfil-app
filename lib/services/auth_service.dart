import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:google_sign_in/google_sign_in.dart';

import '../models/account.dart';
import 'firebase_service.dart';

/// Signing in — Google, or an email and password. The website's `lib/auth.ts`,
/// carried over one-for-one.
///
/// SIGN-IN IS AN UPGRADE, NEVER A GATE. Every feature that works signed-out
/// keeps working; signing in only adds the library following you between
/// devices. With Firebase off, this whole object is inert and [user] is null.
class AuthService extends ChangeNotifier {
  AuthService() {
    _watch();
  }

  Account? _user;
  Account? get user => _user;

  /// False until Firebase has restored a session, so the UI never flashes
  /// "Sign in" at somebody who is already signed in.
  bool ready = false;

  /// Called when the session becomes signed-in (fresh sign-in OR a cold start
  /// that restored one) and when it becomes signed-out. Set by [main] to drive
  /// library sync. Centralised here so both paths are covered by one listener.
  Future<void> Function()? onSignedIn;
  Future<void> Function(String uid)? onSignedOut;

  /// Runs just BEFORE sign-out, while the account is still authenticated, so the
  /// last local changes (playlists added/removed this session) reach the account
  /// before the credentials go away. Set by [main] to a forced push.
  Future<void> Function()? onBeforeSignOut;

  void _watch() {
    if (!FirebaseService.enabled) {
      ready = true;
      return;
    }
    String? prevUid;
    FirebaseAuth.instance.authStateChanges().listen((u) {
      _user = u == null ? null : _toAccount(u);
      ready = true;
      FirebaseService.setSignedIn(u != null); // segment guests vs signed-in
      notifyListeners();

      final newUid = u?.uid;
      if (newUid != null && newUid != prevUid) {
        onSignedIn?.call(); // pull the account down, then push this device up
      } else if (newUid == null && prevUid != null) {
        onSignedOut?.call(prevUid!); // wipe the device copy off a shared phone
      }
      prevUid = newUid;
      // An error on this stream (the SDK failing to refresh a token on a
      // network that eats it) is not a crash: nobody is signed in that second,
      // which `ready` already says, and the next emission fixes it. Unhandled,
      // it would be filed as one.
    }, onError: (_) => ready = true);
  }

  Account _toAccount(User u) => Account(
        uid: u.uid,
        name: (u.displayName?.isNotEmpty ?? false)
            ? u.displayName!
            : (u.email != null ? u.email!.split('@').first : 'friend'),
        email: u.email ?? '',
        photo: u.photoURL,
      );

  // ── routes ─────────────────────────────────────────────────────────────────

  Future<AuthResult> signInWithGoogle() async {
    if (!FirebaseService.enabled) return _off();
    try {
      final gUser = await GoogleSignIn().signIn();
      if (gUser == null) return const AuthResult.cancelled();
      final gAuth = await gUser.authentication;
      final cred = GoogleAuthProvider.credential(
        accessToken: gAuth.accessToken,
        idToken: gAuth.idToken,
      );
      final result = await FirebaseAuth.instance.signInWithCredential(cred);
      return _welcome(result);
    } catch (e) {
      return AuthResult.failure(_message(e));
    }
  }

  Future<AuthResult> signUpWithEmail(String email, String password) async {
    if (!FirebaseService.enabled) return _off();
    try {
      final result = await FirebaseAuth.instance
          .createUserWithEmailAndPassword(email: email.trim(), password: password);
      return _welcome(result);
    } catch (e) {
      return AuthResult.failure(_message(e));
    }
  }

  Future<AuthResult> signInWithEmail(String email, String password) async {
    if (!FirebaseService.enabled) return _off();
    try {
      final result = await FirebaseAuth.instance
          .signInWithEmailAndPassword(email: email.trim(), password: password);
      return _welcome(result);
    } catch (e) {
      return AuthResult.failure(_message(e));
    }
  }

  Future<AuthResult> sendReset(String email) async {
    if (!FirebaseService.enabled) return _off();
    try {
      await FirebaseAuth.instance.sendPasswordResetEmail(email: email.trim());
      // Said the same whether or not the account exists — confirming which
      // emails are registered is exactly what we avoid giving away.
      return const AuthResult.notice(
          'If there is an account with that email, a reset link is on its way.');
    } catch (e) {
      return AuthResult.failure(_message(e));
    }
  }

  /// Whether the signed-in account already has an email+password to sign in with
  /// (vs Google only) — drives the "Set a password" option's visibility.
  bool get hasPassword =>
      FirebaseAuth.instance.currentUser?.providerData
          .any((p) => p.providerId == 'password') ??
      false;

  /// Add an email+password to a Google-signed-in account, so it can ALSO sign in
  /// with email and password. The email is the account's own (Google) email —
  /// this links a credential to the SAME account, it does not make a second one.
  Future<AuthResult> linkPassword(String password) async {
    if (!FirebaseService.enabled) return _off();
    final user = FirebaseAuth.instance.currentUser;
    final email = user?.email;
    if (user == null || email == null || email.isEmpty) {
      return const AuthResult.failure('Sign in first, then set a password.');
    }
    if (password.trim().length < 6) {
      return const AuthResult.failure(
          'Pick a longer password — at least six characters.');
    }
    final cred = EmailAuthProvider.credential(email: email, password: password);
    try {
      await user.linkWithCredential(cred);
      FirebaseService.track('link_password');
      notifyListeners();
      return const AuthResult.success(
          'Password set. You can now sign in with your email too.');
    } on FirebaseAuthException catch (e) {
      // Linking a password needs a recent login — re-auth with Google, retry.
      if (e.code == 'requires-recent-login') {
        if (!await _reauthGoogle(user)) {
          return const AuthResult.failure(
              'Please sign in with Google again, then set your password.');
        }
        try {
          await user.linkWithCredential(cred);
          notifyListeners();
          return const AuthResult.success(
              'Password set. You can now sign in with your email too.');
        } catch (e2) {
          return AuthResult.failure(_message(e2));
        }
      }
      return AuthResult.failure(_message(e));
    } catch (e) {
      return AuthResult.failure(_message(e));
    }
  }

  Future<bool> _reauthGoogle(User user) async {
    try {
      final gUser = await GoogleSignIn().signIn();
      if (gUser == null) return false;
      final gAuth = await gUser.authentication;
      await user.reauthenticateWithCredential(GoogleAuthProvider.credential(
        accessToken: gAuth.accessToken,
        idToken: gAuth.idToken,
      ));
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<void> signOut() async {
    if (!FirebaseService.enabled) return;
    // Send this session's last changes up WHILE still signed in.
    try {
      await onBeforeSignOut?.call();
    } catch (_) {/* a failed final push must not trap someone signed in */}
    try {
      await GoogleSignIn().signOut();
    } catch (_) {/* may not have used Google; ignore */}
    // The auth-state listener fires onSignedOut with the uid once this lands.
    await FirebaseAuth.instance.signOut();
  }

  AuthResult _welcome(UserCredential result) {
    final isNew =
        result.user?.metadata.creationTime == result.user?.metadata.lastSignInTime;
    FirebaseService.track(isNew ? 'sign_up' : 'login');
    final name = result.user == null ? 'friend' : _toAccount(result.user!).name;
    // Sync is driven by the auth-state listener in [_watch], so both a fresh
    // sign-in and a cold start with a session are covered by one path.
    return AuthResult.success(
      isNew
          ? 'Welcome to Mehfil, $name. Your playlists will follow you from now on.'
          : 'Welcome back, $name.',
    );
  }

  AuthResult _off() => const AuthResult.failure('Sign-in is switched off in this copy of Mehfil.');

  /// Human, never technical — Firebase's codes turned into a sentence.
  String _message(Object e) {
    final code = e is FirebaseAuthException ? e.code : '';
    switch (code) {
      case 'invalid-email':
        return 'That does not look like an email address.';
      case 'user-disabled':
        return 'That account has been turned off.';
      case 'user-not-found':
      case 'wrong-password':
      case 'invalid-credential':
        return 'That email and password do not match.';
      case 'email-already-in-use':
      case 'credential-already-in-use':
        return 'That email already has its own password sign-in. Try signing in with it.';
      case 'provider-already-linked':
        return 'This account already has a password.';
      case 'weak-password':
        return 'Pick a longer password — at least six characters.';
      case 'too-many-requests':
        return 'Too many tries. Give it a minute and try again.';
      case 'network-request-failed':
        return 'No connection. Check your internet and try again.';
      case 'account-exists-with-different-credential':
        return 'You have signed in before with a different method for this email.';
      default:
        if (kDebugMode) debugPrint('Mehfil auth: $e');
        return 'Could not sign you in. Try again in a moment.';
    }
  }
}

/// The outcome of a sign-in attempt, for the sheet to show a toast/error.
class AuthResult {
  const AuthResult._(this.ok, this.message, {this.cancelled = false});
  const AuthResult.success(String message) : this._(true, message);
  const AuthResult.failure(String message) : this._(false, message);
  const AuthResult.notice(String message) : this._(true, message);
  const AuthResult.cancelled() : this._(false, null, cancelled: true);

  final bool ok;
  final String? message;
  final bool cancelled;
}
