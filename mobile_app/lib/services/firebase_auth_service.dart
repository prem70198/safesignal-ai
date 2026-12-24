import 'dart:async';
import 'dart:io' show Platform;
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart';

enum AuthChannel { phone, email }

class AuthActionResult {
  final bool success;
  final bool autoVerified;
  final bool requiresVerification;
  final String? idToken;
  final String? uid;
  final String? phoneNumber;
  final String? email;
  final String? errorCode;
  final String? errorMessage;

  const AuthActionResult({
    this.success = false,
    this.autoVerified = false,
    this.requiresVerification = false,
    this.idToken,
    this.uid,
    this.phoneNumber,
    this.email,
    this.errorCode,
    this.errorMessage,
  });

  factory AuthActionResult.error(String message, {String? code}) {
    return AuthActionResult(
      success: false,
      errorCode: code,
      errorMessage: message,
    );
  }
}

abstract class AuthGateway {
  void Function(AuthActionResult result)? onAutoVerified;

  Future<bool> ensureInitialized();

  Future<AuthActionResult> sendPhoneOtp({
    required String e164Phone,
    bool isResend = false,
  });

  Future<AuthActionResult> verifyPhoneOtp({required String smsCode});

  Future<AuthActionResult> startEmailVerification({
    required String email,
    required String password,
  });

  Future<AuthActionResult> checkEmailVerifiedAndGetToken();

  Future<AuthActionResult> resendVerificationEmail();

  Future<AuthActionResult> sendPasswordResetEmail({required String email});

  Future<void> signOut();
}

/// Live Firebase Authentication wrapper supporting both Phone SMS OTP
/// (`verifyPhoneNumber`) and Email Link verification (`sendEmailVerification`).
class FirebaseAuthService implements AuthGateway {
  @override
  void Function(AuthActionResult result)? onAutoVerified;

  FirebaseAuth? _cachedAuth;
  String? _verificationId;
  int? _forceResendingToken;
  String? _lastInitError;

  FirebaseAuth? get _auth {
    if (_cachedAuth != null) return _cachedAuth;
    if (Firebase.apps.isEmpty) return null;
    _cachedAuth = FirebaseAuth.instance;
    return _cachedAuth;
  }

  @override
  Future<bool> ensureInitialized() async {
    if (Firebase.apps.isNotEmpty) return true;
    try {
      // Never block unit/widget test processes without native platform plugins.
      if (!kIsWeb && Platform.environment.containsKey('FLUTTER_TEST')) {
        _lastInitError = 'Firebase native runtime is disabled in unit tests.';
        return false;
      }
    } catch (_) {}

    try {
      await Firebase.initializeApp();
      _lastInitError = null;
      return Firebase.apps.isNotEmpty;
    } catch (e) {
      _lastInitError = e.toString();
      return false;
    }
  }

  @override
  Future<AuthActionResult> sendPhoneOtp({
    required String e164Phone,
    bool isResend = false,
  }) async {
    if (!await ensureInitialized() || _auth == null) {
      return AuthActionResult.error(
        'Firebase Auth is not initialized on this build (${_lastInitError ?? 'no native app'}).',
        code: 'firebase-not-initialized',
      );
    }

    final completer = Completer<AuthActionResult>();
    void completeOnce(AuthActionResult res) {
      if (!completer.isCompleted) {
        completer.complete(res);
      }
    }

    try {
      await _auth!.verifyPhoneNumber(
        phoneNumber: e164Phone,
        timeout: const Duration(seconds: 60),
        forceResendingToken: isResend ? _forceResendingToken : null,
        verificationCompleted: (PhoneAuthCredential credential) async {
          try {
            final userCred = await _auth!.signInWithCredential(credential);
            final user = userCred.user;
            final token = await user?.getIdToken(true);
            final res = AuthActionResult(
              success: true,
              autoVerified: true,
              idToken: token,
              uid: user?.uid,
              phoneNumber: user?.phoneNumber ?? e164Phone,
              email: user?.email,
            );
            if (!completer.isCompleted) {
              completeOnce(res);
            } else {
              onAutoVerified?.call(res);
            }
          } on FirebaseAuthException catch (e) {
            completeOnce(AuthActionResult.error(_friendlyFirebaseError(e), code: e.code));
          } catch (e) {
            completeOnce(AuthActionResult.error('Auto-verification failed: $e'));
          }
        },
        verificationFailed: (FirebaseAuthException e) {
          completeOnce(AuthActionResult.error(_friendlyFirebaseError(e), code: e.code));
        },
        codeSent: (String verificationId, int? resendToken) {
          _verificationId = verificationId;
          _forceResendingToken = resendToken;
          completeOnce(
            AuthActionResult(
              success: true,
              requiresVerification: true,
              phoneNumber: e164Phone,
            ),
          );
        },
        codeAutoRetrievalTimeout: (String verificationId) {
          _verificationId = verificationId;
        },
      );
    } on FirebaseAuthException catch (e) {
      completeOnce(AuthActionResult.error(_friendlyFirebaseError(e), code: e.code));
    } catch (e) {
      completeOnce(AuthActionResult.error('Unable to request OTP: $e'));
    }

    return completer.future.timeout(
      const Duration(seconds: 35),
      onTimeout: () => AuthActionResult.error(
        'OTP request timed out. Check internet connection or try Email Verify.',
        code: 'timeout',
      ),
    );
  }

  @override
  Future<AuthActionResult> verifyPhoneOtp({required String smsCode}) async {
    if (!await ensureInitialized() || _auth == null) {
      return AuthActionResult.error(
        'Firebase Auth is not ready on this device.',
        code: 'firebase-not-initialized',
      );
    }
    final verId = _verificationId;
    if (verId == null || verId.isEmpty) {
      return AuthActionResult.error(
        'OTP session expired or not started. Tap Resend code.',
        code: 'missing-verification-id',
      );
    }

    try {
      final credential = PhoneAuthProvider.credential(
        verificationId: verId,
        smsCode: smsCode.trim(),
      );
      final userCred = await _auth!.signInWithCredential(credential);
      final user = userCred.user;
      final idToken = await user?.getIdToken(true);
      if (idToken == null || idToken.isEmpty) {
        return AuthActionResult.error('Failed to retrieve verified Firebase session token.');
      }
      return AuthActionResult(
        success: true,
        idToken: idToken,
        uid: user?.uid,
        phoneNumber: user?.phoneNumber,
        email: user?.email,
      );
    } on FirebaseAuthException catch (e) {
      return AuthActionResult.error(_friendlyFirebaseError(e), code: e.code);
    } catch (e) {
      return AuthActionResult.error('OTP verification failed: $e');
    }
  }

  @override
  Future<AuthActionResult> startEmailVerification({
    required String email,
    required String password,
  }) async {
    if (!await ensureInitialized() || _auth == null) {
      return AuthActionResult.error(
        'Firebase Auth is not initialized on this build (${_lastInitError ?? 'no native app'}).',
        code: 'firebase-not-initialized',
      );
    }

    final cleanEmail = email.trim();
    try {
      final created = await _auth!.createUserWithEmailAndPassword(
        email: cleanEmail,
        password: password,
      );
      final user = created.user;
      if (user != null) {
        await user.sendEmailVerification();
      }
      return AuthActionResult(
        success: true,
        requiresVerification: true,
        uid: user?.uid,
        email: user?.email ?? cleanEmail,
      );
    } on FirebaseAuthException catch (e) {
      if (e.code == 'email-already-in-use') {
        return _signInExistingEmailAndVerify(email: cleanEmail, password: password);
      }
      return AuthActionResult.error(_friendlyFirebaseError(e), code: e.code);
    } catch (e) {
      return AuthActionResult.error('Unable to start email verification: $e');
    }
  }

  Future<AuthActionResult> _signInExistingEmailAndVerify({
    required String email,
    required String password,
  }) async {
    try {
      final signedIn = await _auth!.signInWithEmailAndPassword(
        email: email,
        password: password,
      );
      final user = signedIn.user;
      if (user == null) {
        return AuthActionResult.error('Unable to load Firebase account.');
      }
      await user.reload();
      final refreshed = _auth!.currentUser ?? user;
      if (refreshed.emailVerified) {
        final token = await refreshed.getIdToken(true);
        return AuthActionResult(
          success: true,
          autoVerified: true,
          idToken: token,
          uid: refreshed.uid,
          email: refreshed.email ?? email,
        );
      }
      await refreshed.sendEmailVerification();
      return AuthActionResult(
        success: true,
        requiresVerification: true,
        uid: refreshed.uid,
        email: refreshed.email ?? email,
      );
    } on FirebaseAuthException catch (e) {
      return AuthActionResult.error(_friendlyFirebaseError(e), code: e.code);
    } catch (e) {
      return AuthActionResult.error('Email sign-in failed: $e');
    }
  }

  @override
  Future<AuthActionResult> checkEmailVerifiedAndGetToken() async {
    if (!await ensureInitialized() || _auth == null) {
      return AuthActionResult.error(
        'Firebase Auth is not initialized.',
        code: 'firebase-not-initialized',
      );
    }
    final user = _auth!.currentUser;
    if (user == null) {
      return AuthActionResult.error(
        'No pending email verification session. Go back and enter your email again.',
        code: 'no-current-user',
      );
    }

    try {
      await user.reload();
      final refreshed = _auth!.currentUser;
      if (refreshed == null || !refreshed.emailVerified) {
        return AuthActionResult.error(
          'Email not verified yet. Open your inbox (check Spam too), tap the Firebase link, then tap again.',
          code: 'email-not-verified',
        );
      }
      final idToken = await refreshed.getIdToken(true);
      if (idToken == null || idToken.isEmpty) {
        return AuthActionResult.error('Could not refresh verified Firebase token.');
      }
      return AuthActionResult(
        success: true,
        idToken: idToken,
        uid: refreshed.uid,
        email: refreshed.email,
        phoneNumber: refreshed.phoneNumber,
      );
    } on FirebaseAuthException catch (e) {
      return AuthActionResult.error(_friendlyFirebaseError(e), code: e.code);
    } catch (e) {
      return AuthActionResult.error('Failed to check email verification: $e');
    }
  }

  @override
  Future<AuthActionResult> resendVerificationEmail() async {
    if (!await ensureInitialized() || _auth == null) {
      return AuthActionResult.error('Firebase Auth is not initialized.');
    }
    final user = _auth!.currentUser;
    if (user == null) {
      return AuthActionResult.error('Go back and submit your email first.');
    }
    try {
      await user.sendEmailVerification();
      return AuthActionResult(
        success: true,
        requiresVerification: true,
        uid: user.uid,
        email: user.email,
      );
    } on FirebaseAuthException catch (e) {
      return AuthActionResult.error(_friendlyFirebaseError(e), code: e.code);
    } catch (e) {
      return AuthActionResult.error('Failed to resend verification email: $e');
    }
  }

  @override
  Future<AuthActionResult> sendPasswordResetEmail({required String email}) async {
    if (!await ensureInitialized() || _auth == null) {
      return AuthActionResult.error('Firebase Auth is not initialized.');
    }
    try {
      await _auth!.sendPasswordResetEmail(email: email.trim());
      return AuthActionResult(success: true, email: email.trim());
    } on FirebaseAuthException catch (e) {
      return AuthActionResult.error(_friendlyFirebaseError(e), code: e.code);
    } catch (e) {
      return AuthActionResult.error('Could not send password reset email: $e');
    }
  }

  @override
  Future<void> signOut() async {
    try {
      if (_auth != null) {
        await _auth!.signOut();
      }
    } catch (_) {}
  }

  static String _friendlyFirebaseError(FirebaseAuthException e) {
    final msg = (e.message ?? '').toLowerCase();
    switch (e.code) {
      case 'invalid-phone-number':
        return 'Enter a valid mobile number with country code (e.g. +91 9876543210).';
      case 'invalid-verification-code':
      case 'session-expired':
        return 'Invalid or expired 6-digit OTP. Check the SMS or tap Resend code.';
      case 'too-many-requests':
        return 'Too many attempts from this device. Wait a moment before retrying.';
      case 'quota-exceeded':
        return 'Firebase SMS quota reached for this project. Use Email Verify or try later.';
      case 'app-not-authorized':
      case 'missing-client-identifier':
        return 'Android app SHA-1/SHA-256 is missing in Firebase Console for com.example.safesignal. Use Email Verify or register SHA-1/SHA-256.';
      case 'operation-not-allowed':
        return 'Enable this sign-in method (Phone or Email/Password) in Firebase Console → Authentication → Sign-in method.';
      case 'invalid-email':
        return 'Enter a valid email address (for example, name@example.com).';
      case 'weak-password':
        return 'Password is too weak — use at least 6 characters.';
      case 'wrong-password':
      case 'invalid-credential':
        return 'Incorrect password for this registered email. Re-enter it or tap Forgot password.';
      case 'user-disabled':
        return 'This account has been disabled in Firebase Authentication.';
      case 'network-request-failed':
        return 'No internet connection. Check your network and try again.';
      default:
        if (msg.contains('billing') || msg.contains('blaze') || msg.contains('sms')) {
          return 'Firebase Phone SMS requires Blaze billing in Firebase Console (or Email Verify for free on Spark).';
        }
        return e.message?.trim().isNotEmpty == true
            ? e.message!.trim()
            : 'Authentication failed (${e.code}).';
    }
  }
}
