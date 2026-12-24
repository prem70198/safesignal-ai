import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mobile_app/core/theme/app_theme.dart';
import 'package:mobile_app/features/onboarding_screens.dart';
import 'package:mobile_app/providers/app_state_provider.dart';
import 'package:mobile_app/services/api_client.dart';
import 'package:mobile_app/services/app_persistence_service.dart';
import 'package:mobile_app/services/firebase_auth_service.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class FakeAuthGateway implements AuthGateway {
  @override
  void Function(AuthActionResult result)? onAutoVerified;

  String? lastSentPhone;
  String? lastStartedEmail;
  bool emailIsVerified = false;
  bool signedOut = false;

  @override
  Future<bool> ensureInitialized() async => true;

  @override
  Future<AuthActionResult> sendPhoneOtp({required String e164Phone, bool isResend = false}) async {
    lastSentPhone = e164Phone;
    return AuthActionResult(
      success: true,
      requiresVerification: true,
      phoneNumber: e164Phone,
    );
  }

  @override
  Future<AuthActionResult> verifyPhoneOtp({required String smsCode}) async {
    if (smsCode == '654321') {
      return AuthActionResult(
        success: true,
        idToken: 'fake_firebase_phone_jwt_token',
        uid: 'fb_uid_phone',
        phoneNumber: lastSentPhone ?? '+919876543210',
      );
    }
    return AuthActionResult.error('Invalid or expired 6-digit OTP.', code: 'invalid-verification-code');
  }

  @override
  Future<AuthActionResult> startEmailVerification({required String email, required String password}) async {
    lastStartedEmail = email;
    return AuthActionResult(
      success: true,
      requiresVerification: true,
      uid: 'fb_uid_email',
      email: email,
    );
  }

  @override
  Future<AuthActionResult> checkEmailVerifiedAndGetToken() async {
    if (!emailIsVerified) {
      return AuthActionResult.error(
        'Email not verified yet. Open your inbox (check Spam too), tap the Firebase link, then tap again.',
        code: 'email-not-verified',
      );
    }
    return AuthActionResult(
      success: true,
      idToken: 'fake_firebase_email_jwt_token',
      uid: 'fb_uid_email',
      email: lastStartedEmail,
    );
  }

  @override
  Future<AuthActionResult> resendVerificationEmail() async {
    return AuthActionResult(success: true, requiresVerification: true, email: lastStartedEmail);
  }

  @override
  Future<AuthActionResult> sendPasswordResetEmail({required String email}) async {
    return AuthActionResult(success: true, email: email);
  }

  @override
  Future<void> signOut() async {
    signedOut = true;
  }
}

Widget _wrapAuthRouter(AppStateProvider state) {
  return ChangeNotifierProvider<AppStateProvider>.value(
    value: state,
    child: MaterialApp(
      theme: AppTheme.darkTheme,
      home: Scaffold(
        body: Consumer<AppStateProvider>(
          builder: (_, s, _) {
            switch (s.currentScreen) {
              case AppScreen.otp:
                return const OtpScreen();
              case AppScreen.perms:
                return const PermissionsScreen();
              default:
                return const LoginScreen();
            }
          },
        ),
      ),
    ),
  );
}

void main() {
  testWidgets('Phone OTP flow shows hint text, inline bold error, verifies Firebase OTP + exchanges JWT',
      (WidgetTester tester) async {
    SharedPreferences.setMockInitialValues({});
    final fakeAuth = FakeAuthGateway();
    final mockHttp = MockClient((req) async {
      if (req.url.path == '/v1/auth/firebase') {
        final payload = jsonDecode(req.body) as Map<String, dynamic>;
        expect(payload['id_token'], 'fake_firebase_phone_jwt_token');
        return http.Response(
          jsonEncode({
            'access_token': 'ss_access_phone',
            'refresh_token': 'ss_refresh_phone',
            'token_type': 'bearer',
            'expires_in': 900,
            'user': {'id': 'usr_p1', 'phone': '+919988776655', 'name': 'Test Wearer', 'language': 'en'},
          }),
          200,
        );
      }
      return http.Response('{}', 404);
    });

    final state = AppStateProvider(
      persistenceService: AppPersistenceService(),
      apiClient: SafeSignalApiClient(httpClient: mockHttp),
      authGateway: fakeAuth,
    );
    state.navigateTo(AppScreen.login);

    await tester.pumpWidget(_wrapAuthRouter(state));
    await tester.pumpAndSettle();

    expect(find.text('Enter your mobile number'), findsOneWidget);
    expect(find.text('98765 43210'), findsNothing);

    // Invalid short mobile shows bold inline error directly under field (NOT SnackBar)
    await tester.enterText(find.byType(TextField).at(1), '1234');
    await tester.ensureVisible(find.text('Send code'));
    await tester.tap(find.text('Send code'));
    await tester.pumpAndSettle();

    expect(find.text('Enter a valid 10-digit mobile number.'), findsOneWidget);
    expect(find.byType(SnackBar), findsNothing);

    // Valid mobile sends Firebase OTP & moves to OtpScreen
    await tester.enterText(find.byType(TextField).at(1), '9988776655');
    await tester.ensureVisible(find.text('Send code'));
    await tester.tap(find.text('Send code'));
    await tester.pumpAndSettle();

    expect(fakeAuth.lastSentPhone, '+919988776655');
    expect(find.byType(OtpScreen), findsOneWidget);

    // Wrong 6-digit OTP shows bold inline error directly below OTP box (NOT SnackBar)
    await tester.enterText(find.byType(TextField).first, '111111');
    await tester.ensureVisible(find.text('Verify and continue'));
    await tester.tap(find.text('Verify and continue'));
    await tester.pumpAndSettle();

    expect(find.text('Invalid or expired 6-digit OTP.'), findsOneWidget);
    expect(find.byType(SnackBar), findsNothing);

    // Valid 6-digit OTP completes verification & backend JWT exchange -> lands on PermissionsScreen
    await tester.enterText(find.byType(TextField).first, '654321');
    await tester.ensureVisible(find.text('Verify and continue'));
    await tester.tap(find.text('Verify and continue'));
    await tester.pumpAndSettle();

    expect(state.isAuthVerified, isTrue);
    expect(state.apiClient.accessToken, 'ss_access_phone');
    expect(find.byType(PermissionsScreen), findsOneWidget);
    state.dispose();
  });

  testWidgets('Email verification flow sends link, blocks until verified, and exchanges verified Firebase token',
      (WidgetTester tester) async {
    SharedPreferences.setMockInitialValues({});
    final fakeAuth = FakeAuthGateway();
    final mockHttp = MockClient((req) async {
      if (req.url.path == '/v1/auth/firebase') {
        final payload = jsonDecode(req.body) as Map<String, dynamic>;
        expect(payload['id_token'], 'fake_firebase_email_jwt_token');
        return http.Response(
          jsonEncode({
            'access_token': 'ss_access_email',
            'refresh_token': 'ss_refresh_email',
            'token_type': 'bearer',
            'expires_in': 900,
            'user': {'id': 'usr_e1', 'email': 'ananya@college.edu', 'name': 'Ananya', 'language': 'en'},
          }),
          200,
        );
      }
      return http.Response('{}', 404);
    });

    final state = AppStateProvider(
      persistenceService: AppPersistenceService(),
      apiClient: SafeSignalApiClient(httpClient: mockHttp),
      authGateway: fakeAuth,
    );
    state.navigateTo(AppScreen.login);

    await tester.pumpWidget(_wrapAuthRouter(state));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Email Verify'));
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField).at(0), 'ananya@college.edu');
    await tester.enterText(find.byType(TextField).at(1), 'SafePass@123');
    await tester.ensureVisible(find.text('Send verification email'));
    await tester.tap(find.text('Send verification email'));
    await tester.pumpAndSettle();

    expect(fakeAuth.lastStartedEmail, 'ananya@college.edu');
    expect(find.text('Verify your email'), findsOneWidget);

    // Clicking before email link clicked shows bold inline warning (NOT SnackBar)
    await tester.ensureVisible(find.text('I\'ve verified my email'));
    await tester.tap(find.text('I\'ve verified my email'));
    await tester.pumpAndSettle();

    expect(
      find.text('Email not verified yet. Open your inbox (check Spam too), tap the Firebase link, then tap again.'),
      findsOneWidget,
    );
    expect(find.byType(SnackBar), findsNothing);

    // Simulate user clicking verification link in inbox
    fakeAuth.emailIsVerified = true;
    await tester.ensureVisible(find.text('I\'ve verified my email'));
    await tester.tap(find.text('I\'ve verified my email'));
    await tester.pumpAndSettle();

    expect(state.isAuthVerified, isTrue);
    expect(state.userEmail, 'ananya@college.edu');
    expect(state.apiClient.accessToken, 'ss_access_email');
    expect(find.byType(PermissionsScreen), findsOneWidget);
    state.dispose();
  });
}
