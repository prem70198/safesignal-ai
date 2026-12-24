import 'dart:async';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../providers/app_state_provider.dart';
import '../core/theme/app_theme.dart';
import '../core/widgets/safe_button.dart';
import '../core/widgets/safe_card.dart';
import '../core/widgets/safesignal_3d_artwork.dart';
import '../services/firebase_auth_service.dart';
import '../services/permissions_service.dart';

/// Shared slim back button in light frosted glass style.
Widget _lightBackButton(VoidCallback onPressed) {
  return IconButton(
    onPressed: onPressed,
    icon: const Icon(Icons.arrow_back_rounded, color: SSColors.ink, size: 20),
    style: IconButton.styleFrom(
      backgroundColor: const Color(0xEAFFFFFF),
      side: const BorderSide(color: Color(0xFFE2E8F0)),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      fixedSize: const Size(40, 40),
    ),
  );
}

/// Screen 1: First Launch Language Choice (Unified Pastel Light & Slim Rows)
class LanguageSelectScreen extends StatelessWidget {
  const LanguageSelectScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppStateProvider>();

    Widget langOption({
      required String title,
      required String subtitle,
      required String langCode,
    }) {
      final isSelected = state.lang == langCode;
      return GestureDetector(
        onTap: () => state.setLanguage(langCode),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
          decoration: BoxDecoration(
            color: isSelected ? Colors.white : const Color(0xCCFFFFFF),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(
              color: isSelected ? SSColors.teal : const Color(0xFFE2E8F0),
              width: isSelected ? 1.8 : 1,
            ),
            boxShadow: [
              BoxShadow(
                color: isSelected ? const Color(0x1E0D9488) : const Color(0x0A0F172A),
                blurRadius: 14,
                offset: const Offset(0, 5),
              ),
            ],
          ),
          child: Row(
            children: [
              Container(
                width: 22,
                height: 22,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: isSelected ? SSColors.teal : AppColors.borderDashed,
                    width: 2,
                  ),
                ),
                child: isSelected
                    ? Center(
                        child: Container(
                          width: 11,
                          height: 11,
                          decoration: const BoxDecoration(
                            shape: BoxShape.circle,
                            color: SSColors.teal,
                          ),
                        ),
                      )
                    : null,
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: const TextStyle(
                        fontSize: 16.5,
                        fontWeight: FontWeight.w700,
                        color: SSColors.ink,
                      ),
                    ),
                    const SizedBox(height: 1),
                    Text(
                      subtitle,
                      style: const TextStyle(
                        fontSize: 13,
                        color: AppColors.textMuted,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      );
    }

    return SingleChildScrollView(
      physics: const BouncingScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(22, 32, 22, 28),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Center(
            child: Container(
              width: 72,
              height: 72,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                gradient: const LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [Colors.white, Color(0xFFD5FAF4), Color(0xFFEDE9FE)],
                ),
                border: Border.all(color: SSColors.teal.withValues(alpha: 0.4), width: 1.5),
                boxShadow: const [
                  BoxShadow(
                    color: Color(0x1E0D9488),
                    blurRadius: 20,
                    offset: Offset(0, 8),
                  ),
                ],
              ),
              child: const Icon(
                Icons.language_rounded,
                size: 36,
                color: SSColors.teal,
              ),
            ),
          ),
          const SizedBox(height: 22),
          Text(
            state.tr('chooseLang'),
            style: Theme.of(context).textTheme.displayMedium,
          ),
          const SizedBox(height: 6),
          Text(
            state.tr('chooseLangSub'),
            style: const TextStyle(fontSize: 14.5, color: AppColors.textMuted, height: 1.4),
          ),
          const SizedBox(height: 22),
          langOption(
            title: 'English',
            subtitle: 'Default language',
            langCode: 'en',
          ),
          const SizedBox(height: 10),
          langOption(
            title: 'हिन्दी',
            subtitle: 'सरल और स्पष्ट हिंदी',
            langCode: 'hi',
          ),
          const SizedBox(height: 26),
          SafeButton(
            label: state.tr('cont'),
            height: 48,
            onPressed: () => state.navigateTo(AppScreen.v2Intro),
          ),
        ],
      ),
    );
  }
}

/// Screen 2: Single-Screen Onboarding Promise (3D Crystal Shield + Pastel Light)
class SingleIntroScreen extends StatelessWidget {
  const SingleIntroScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppStateProvider>();

    return SingleChildScrollView(
      physics: const BouncingScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(22, 24, 22, 28),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              TextButton(
                onPressed: () => state.navigateTo(AppScreen.login),
                style: TextButton.styleFrom(
                  backgroundColor: const Color(0xCCFFFFFF),
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(999)),
                ),
                child: Text(
                  state.tr('skip'),
                  style: const TextStyle(
                    color: AppColors.textMuted,
                    fontSize: 13.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          const Center(
            child: SafeSignal3DArtwork(
              size: 162,
              variant: ShieldHeroVariant.splash,
            ),
          ),
          const SizedBox(height: 18),
          const Text(
            'SafeSignal',
            style: TextStyle(
              fontSize: 30,
              fontWeight: FontWeight.w800,
              letterSpacing: -0.6,
              color: SSColors.ink,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            state.tr('v2IntroPromise'),
            style: const TextStyle(
              fontSize: 17,
              fontWeight: FontWeight.w700,
              color: SSColors.teal,
              height: 1.38,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            state.tr('ob1d'),
            style: const TextStyle(
              fontSize: 14,
              color: AppColors.textMuted,
              height: 1.45,
            ),
          ),
          const SizedBox(height: 26),
          SafeButton(
            label: state.tr('getStarted'),
            height: 48,
            onPressed: () => state.navigateTo(AppScreen.login),
          ),
        ],
      ),
    );
  }
}

class _AuthInlineBanner extends StatelessWidget {
  final String message;
  final bool isError;

  const _AuthInlineBanner({required this.message, this.isError = true});

  @override
  Widget build(BuildContext context) {
    final borderColor = isError ? SSColors.emergency : SSColors.teal;
    final bgColor = isError ? const Color(0x14E11D48) : const Color(0x140D9488);
    final textColor = isError ? const Color(0xFFBE123C) : const Color(0xFF0F766E);
    return Container(
      margin: const EdgeInsets.only(top: 8),
      padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 8),
      decoration: BoxDecoration(
        color: bgColor,
        borderRadius: BorderRadius.circular(11),
        border: Border.all(color: borderColor.withValues(alpha: 0.55), width: 1.2),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            isError ? Icons.error_outline_rounded : Icons.check_circle_outline_rounded,
            color: borderColor,
            size: 16,
          ),
          const SizedBox(width: 7),
          Expanded(
            child: Text(
              message,
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w700,
                color: textColor,
                height: 1.35,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Screen 3: Attractive Illustrated Login (Live Firebase Mobile OTP + Email Verify)
class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key});

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  late final TextEditingController _dialCtrl;
  late final TextEditingController _phoneCtrl;
  late final TextEditingController _emailCtrl;
  late final TextEditingController _passwordCtrl;
  late final TextEditingController _serverCtrl;
  bool _obscurePassword = true;
  bool _showServerSettings = false;
  String? _localError;
  String? _serverFeedback;
  bool _serverFeedbackIsError = false;

  @override
  void initState() {
    super.initState();
    final state = context.read<AppStateProvider>();
    _dialCtrl = TextEditingController(text: state.dialCode);
    _phoneCtrl = TextEditingController(text: state.userPhone);
    _emailCtrl = TextEditingController(text: state.userEmail);
    _passwordCtrl = TextEditingController();
    _serverCtrl = TextEditingController(text: state.apiClient.baseUrl);
  }

  @override
  void dispose() {
    _dialCtrl.dispose();
    _phoneCtrl.dispose();
    _emailCtrl.dispose();
    _passwordCtrl.dispose();
    _serverCtrl.dispose();
    super.dispose();
  }

  void _clearFieldErrors() {
    if (_localError != null) {
      setState(() => _localError = null);
    }
    final state = context.read<AppStateProvider>();
    if (state.authErrorMessage != null || state.authInfoMessage != null) {
      state.clearAuthFeedback();
    }
  }

  Future<void> _submitPrimary(AppStateProvider state) async {
    if (state.authBusy) return;
    FocusScope.of(context).unfocus();

    if (state.selectedAuthChannel == AuthChannel.phone) {
      final rawPhone = _phoneCtrl.text.trim();
      final digits = rawPhone.replaceAll(RegExp(r'[^\d]'), '');
      if (digits.length < 10 || digits.length > 15) {
        setState(() => _localError = 'Enter a valid 10-digit mobile number.');
        return;
      }
      setState(() => _localError = null);
      final res = await state.submitPhoneOtpRequest(
        dial: _dialCtrl.text.trim(),
        rawPhone: rawPhone,
      );
      if (!mounted) return;
      if (res.autoVerified) {
        state.navigateTo(AppScreen.perms);
      } else if (res.requiresVerification || res.success) {
        state.navigateTo(AppScreen.otp);
      }
      return;
    }

    final email = _emailCtrl.text.trim();
    final pass = _passwordCtrl.text;
    if (!RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(email)) {
      setState(() => _localError = 'Enter a valid email address (for example, name@example.com).');
      return;
    }
    if (pass.length < 6) {
      setState(() => _localError = 'Password must be at least 6 characters.');
      return;
    }
    setState(() => _localError = null);
    final res = await state.submitEmailAuthRequest(email: email, password: pass);
    if (!mounted) return;
    if (res.autoVerified) {
      state.navigateTo(AppScreen.perms);
    } else if (res.requiresVerification || res.success) {
      state.navigateTo(AppScreen.otp);
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppStateProvider>();
    final isPhone = state.selectedAuthChannel == AuthChannel.phone;
    final activeError = _localError ?? state.authErrorMessage;
    final activeInfo = activeError == null ? state.authInfoMessage : null;

    Widget channelTab({
      required String label,
      required IconData icon,
      required AuthChannel channel,
    }) {
      final selected = state.selectedAuthChannel == channel;
      return Expanded(
        child: InkWell(
          borderRadius: BorderRadius.circular(11),
          onTap: state.authBusy
              ? null
              : () {
                  setState(() => _localError = null);
                  state.setAuthChannel(channel);
                },
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 180),
            padding: const EdgeInsets.symmetric(vertical: 8.5, horizontal: 8),
            decoration: BoxDecoration(
              color: selected ? Colors.white : Colors.transparent,
              borderRadius: BorderRadius.circular(11),
              boxShadow: selected
                  ? const [
                      BoxShadow(
                        color: Color(0x140F172A),
                        blurRadius: 8,
                        offset: Offset(0, 2),
                      ),
                    ]
                  : null,
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(
                  icon,
                  size: 16,
                  color: selected ? SSColors.teal : AppColors.textSubtle,
                ),
                const SizedBox(width: 6),
                Flexible(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: selected ? SSColors.ink : AppColors.textMuted,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    return SingleChildScrollView(
      physics: const BouncingScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(22, 18, 22, 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Clean 3D Illustrated Safety Header
          const Center(
            child: SafeSignal3DArtwork(
              size: 132,
              variant: ShieldHeroVariant.loginLocation,
            ),
          ),
          const SizedBox(height: 6),
          Center(
            child: Text(
              state.tr('logT'),
              style: Theme.of(context).textTheme.displayMedium,
              textAlign: TextAlign.center,
            ),
          ),
          const SizedBox(height: 4),
          Center(
            child: Text(
              state.tr('logD'),
              style: const TextStyle(
                fontSize: 13.5,
                color: AppColors.textMuted,
                height: 1.35,
              ),
              textAlign: TextAlign.center,
            ),
          ),
          const SizedBox(height: 16),
          Container(
            padding: const EdgeInsets.all(4),
            decoration: BoxDecoration(
              color: const Color(0xCCE2E8F0),
              borderRadius: BorderRadius.circular(14),
            ),
            child: Row(
              children: [
                channelTab(
                  label: 'Mobile OTP',
                  icon: Icons.sms_rounded,
                  channel: AuthChannel.phone,
                ),
                channelTab(
                  label: 'Email Verify',
                  icon: Icons.mark_email_read_rounded,
                  channel: AuthChannel.email,
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          if (isPhone) ...[
            Text(
              state.tr('mob'),
              style: const TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: AppColors.textPrimaryLight,
              ),
            ),
            const SizedBox(height: 7),
            Row(
              children: [
                Container(
                  height: 48,
                  width: 74,
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.92),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(
                      color: activeError != null ? SSColors.emergency : AppColors.borderMedium,
                      width: 1.2,
                    ),
                    boxShadow: const [
                      BoxShadow(color: Color(0x0A0F172A), blurRadius: 8, offset: Offset(0, 3)),
                    ],
                  ),
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  child: Center(
                    child: TextField(
                      controller: _dialCtrl,
                      keyboardType: TextInputType.phone,
                      textAlign: TextAlign.center,
                      style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: SSColors.ink),
                      decoration: const InputDecoration(
                        border: InputBorder.none,
                        isDense: true,
                        hintText: '+91',
                        hintStyle: TextStyle(color: AppColors.textSubtle),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Container(
                    height: 48,
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.92),
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(
                        color: activeError != null ? SSColors.emergency : AppColors.borderMedium,
                        width: 1.2,
                      ),
                      boxShadow: const [
                        BoxShadow(color: Color(0x0A0F172A), blurRadius: 8, offset: Offset(0, 3)),
                      ],
                    ),
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                    child: Center(
                      child: TextField(
                        controller: _phoneCtrl,
                        keyboardType: TextInputType.phone,
                        textInputAction: TextInputAction.done,
                        style: const TextStyle(fontSize: 15.5, color: SSColors.ink, fontWeight: FontWeight.w600),
                        decoration: const InputDecoration(
                          border: InputBorder.none,
                          isDense: true,
                          hintText: 'Enter your mobile number',
                          hintStyle: TextStyle(color: AppColors.textSubtle, fontWeight: FontWeight.w400, fontSize: 14.5),
                        ),
                        onChanged: (_) => _clearFieldErrors(),
                        onSubmitted: (_) => _submitPrimary(state),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ] else ...[
            const Text(
              'Email address',
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: AppColors.textPrimaryLight,
              ),
            ),
            const SizedBox(height: 6),
            Container(
              height: 48,
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.92),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(
                  color: activeError != null ? SSColors.emergency : AppColors.borderMedium,
                  width: 1.2,
                ),
              ),
              padding: const EdgeInsets.symmetric(horizontal: 14),
              child: Center(
                child: TextField(
                  controller: _emailCtrl,
                  keyboardType: TextInputType.emailAddress,
                  autocorrect: false,
                  textInputAction: TextInputAction.next,
                  style: const TextStyle(fontSize: 15, color: SSColors.ink, fontWeight: FontWeight.w600),
                  decoration: const InputDecoration(
                    border: InputBorder.none,
                    isDense: true,
                    hintText: 'Enter your email address',
                    hintStyle: TextStyle(color: AppColors.textSubtle, fontWeight: FontWeight.w400),
                  ),
                  onChanged: (_) => _clearFieldErrors(),
                ),
              ),
            ),
            const SizedBox(height: 12),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                const Text(
                  'Account password',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: AppColors.textPrimaryLight,
                  ),
                ),
                InkWell(
                  onTap: state.authBusy
                      ? null
                      : () async {
                          final ok = await state.sendEmailPasswordReset(_emailCtrl.text);
                          if (ok && mounted) setState(() => _localError = null);
                        },
                  child: const Text(
                    'Forgot password?',
                    style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: SSColors.teal),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Container(
              height: 48,
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.92),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(
                  color: activeError != null ? SSColors.emergency : AppColors.borderMedium,
                  width: 1.2,
                ),
              ),
              padding: const EdgeInsets.only(left: 14, right: 4),
              child: Center(
                child: TextField(
                  controller: _passwordCtrl,
                  obscureText: _obscurePassword,
                  textInputAction: TextInputAction.done,
                  style: const TextStyle(fontSize: 15, color: SSColors.ink, fontWeight: FontWeight.w600),
                  decoration: InputDecoration(
                    border: InputBorder.none,
                    isDense: true,
                    hintText: 'Password (min 6 characters)',
                    hintStyle: const TextStyle(color: AppColors.textSubtle, fontWeight: FontWeight.w400),
                    suffixIcon: IconButton(
                      icon: Icon(
                        _obscurePassword ? Icons.visibility_off_outlined : Icons.visibility_outlined,
                        color: AppColors.textSubtle,
                        size: 19,
                      ),
                      onPressed: () => setState(() => _obscurePassword = !_obscurePassword),
                    ),
                  ),
                  onChanged: (_) => _clearFieldErrors(),
                  onSubmitted: (_) => _submitPrimary(state),
                ),
              ),
            ),
          ],
          if (activeError != null) _AuthInlineBanner(message: activeError, isError: true),
          if (activeInfo != null) _AuthInlineBanner(message: activeInfo, isError: false),
          const SizedBox(height: 18),
          SafeButton(
            height: 48,
            label: state.authBusy
                ? (isPhone ? 'Sending OTP...' : 'Sending email...')
                : (isPhone ? state.tr('sendCode') : 'Send verification email'),
            icon: state.authBusy
                ? const SizedBox(
                    width: 17,
                    height: 17,
                    child: CircularProgressIndicator(strokeWidth: 2.2, color: Colors.white),
                  )
                : null,
            onPressed: () => _submitPrimary(state),
          ),
          const SizedBox(height: 8),
          Center(
            child: TextButton(
              onPressed: state.authBusy ? null : () => state.navigateTo(AppScreen.perms),
              child: const Text(
                'Continue offline (local preview)',
                style: TextStyle(color: AppColors.textMuted, fontSize: 13, fontWeight: FontWeight.w600),
              ),
            ),
          ),
          Text(
            state.tr('logFoot'),
            style: const TextStyle(
              fontSize: 11.5,
              color: AppColors.textSubtle,
              height: 1.35,
            ),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 6),
          Center(
            child: TextButton.icon(
              onPressed: () => setState(() => _showServerSettings = !_showServerSettings),
              icon: Icon(
                _showServerSettings ? Icons.expand_less_rounded : Icons.dns_outlined,
                size: 15,
                color: AppColors.textSubtle,
              ),
              label: Text(
                'Backend server URL (${state.apiClient.baseUrl})',
                style: const TextStyle(fontSize: 11.5, color: AppColors.textSubtle),
              ),
            ),
          ),
          if (_showServerSettings)
            SafeCard(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'FastAPI Server URL (set your PC LAN IP on physical phones)',
                    style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: AppColors.textMuted),
                  ),
                  const SizedBox(height: 7),
                  Row(
                    children: [
                      Expanded(
                        child: Container(
                          height: 42,
                          padding: const EdgeInsets.symmetric(horizontal: 10),
                          decoration: BoxDecoration(
                            color: Colors.white,
                            borderRadius: BorderRadius.circular(11),
                            border: Border.all(color: AppColors.borderMedium),
                          ),
                          child: TextField(
                            controller: _serverCtrl,
                            style: const TextStyle(fontSize: 13, color: SSColors.ink),
                            decoration: const InputDecoration(
                              border: InputBorder.none,
                              isDense: true,
                              hintText: 'http://192.168.1.10:8000',
                              hintStyle: TextStyle(color: AppColors.textSubtle),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      ElevatedButton(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: SSColors.teal,
                          foregroundColor: Colors.white,
                          minimumSize: const Size(0, 42),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(11)),
                        ),
                        onPressed: () {
                          final err = state.updateBackendBaseUrl(_serverCtrl.text);
                          setState(() {
                            _serverFeedbackIsError = err != null;
                            _serverFeedback = err ?? 'Saved server URL: ${state.apiClient.baseUrl}';
                          });
                        },
                        child: const Text('Save', style: TextStyle(fontWeight: FontWeight.w700)),
                      ),
                    ],
                  ),
                  if (_serverFeedback != null)
                    _AuthInlineBanner(message: _serverFeedback!, isError: _serverFeedbackIsError),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

/// Screen 4: Live OTP Verification & Email Link Pending Screen
class OtpScreen extends StatefulWidget {
  const OtpScreen({super.key});

  @override
  State<OtpScreen> createState() => _OtpScreenState();
}

class _OtpScreenState extends State<OtpScreen> {
  final TextEditingController _otpCtrl = TextEditingController();
  Timer? _emailPollTimer;
  String? _localOtpError;
  bool _pollingInFlight = false;

  @override
  void initState() {
    super.initState();
    final state = context.read<AppStateProvider>();
    if (state.selectedAuthChannel == AuthChannel.email) {
      _emailPollTimer = Timer.periodic(const Duration(seconds: 4), (_) async {
        if (!mounted || _pollingInFlight) return;
        final current = context.read<AppStateProvider>();
        if (current.selectedAuthChannel != AuthChannel.email || current.authBusy) return;
        _pollingInFlight = true;
        try {
          final verified = await current.checkEmailVerificationStatus(silent: true);
          if (verified && mounted) {
            current.navigateTo(AppScreen.perms);
          }
        } finally {
          _pollingInFlight = false;
        }
      });
    }
  }

  @override
  void dispose() {
    _emailPollTimer?.cancel();
    _otpCtrl.dispose();
    super.dispose();
  }

  Future<void> _submitOtp(AppStateProvider state) async {
    if (state.authBusy) return;
    FocusScope.of(context).unfocus();
    final digits = _otpCtrl.text.replaceAll(RegExp(r'\s+'), '').trim();
    if (digits.length != 6 || !RegExp(r'^\d{6}$').hasMatch(digits)) {
      setState(() => _localOtpError = 'Enter the exact 6-digit code sent to your mobile.');
      return;
    }
    setState(() => _localOtpError = null);
    final ok = await state.submitPhoneOtpVerification(digits);
    if (!mounted) return;
    if (ok) {
      state.navigateTo(AppScreen.perms);
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppStateProvider>();
    final isEmailMode = state.selectedAuthChannel == AuthChannel.email;
    final activeError = _localOtpError ?? state.authErrorMessage;
    final activeInfo = activeError == null ? state.authInfoMessage : null;
    final cooldown = state.resendCooldownSeconds;

    return SingleChildScrollView(
      physics: const BouncingScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(22, 26, 22, 28),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _lightBackButton(() {
            state.clearAuthFeedback();
            state.navigateTo(AppScreen.login);
          }),
          const SizedBox(height: 18),
          Text(
            isEmailMode ? 'Verify your email' : state.tr('otpT'),
            style: Theme.of(context).textTheme.displayMedium,
          ),
          const SizedBox(height: 8),
          Text(
            isEmailMode
                ? 'Verification link sent to ${state.userEmail}'
                : '${state.tr('otpD')} ${state.dialCode} ${state.userPhone.trim()}',
            style: const TextStyle(
              fontSize: 14.5,
              color: AppColors.textMuted,
              height: 1.4,
            ),
          ),
          const SizedBox(height: 20),
          if (isEmailMode) ...[
            SafeCard(
              padding: const EdgeInsets.all(14),
              borderColor: SSColors.teal.withValues(alpha: 0.4),
              child: const Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(Icons.mark_email_unread_rounded, color: SSColors.teal, size: 24),
                  SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Open your inbox & tap the link',
                          style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700, color: SSColors.ink),
                        ),
                        SizedBox(height: 3),
                        Text(
                          'Check your Inbox or Spam folder for the verification link from SafeSignal. Once clicked, this screen updates automatically or tap below.',
                          style: TextStyle(fontSize: 12.5, color: AppColors.textMuted, height: 1.4),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ] else ...[
            Container(
              height: 54,
              padding: const EdgeInsets.symmetric(horizontal: 14),
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.94),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(
                  color: activeError != null ? SSColors.emergency : AppColors.borderMedium,
                  width: 1.3,
                ),
                boxShadow: const [
                  BoxShadow(color: Color(0x0A0F172A), blurRadius: 8, offset: Offset(0, 3)),
                ],
              ),
              child: Center(
                child: TextField(
                  controller: _otpCtrl,
                  keyboardType: TextInputType.number,
                  maxLength: 6,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontSize: 22,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 12,
                    color: SSColors.ink,
                  ),
                  decoration: const InputDecoration(
                    border: InputBorder.none,
                    isDense: true,
                    counterText: '',
                    hintText: '• • • • • •',
                    hintStyle: TextStyle(color: AppColors.textSubtle),
                  ),
                  onChanged: (_) {
                    if (_localOtpError != null) setState(() => _localOtpError = null);
                    if (state.authErrorMessage != null) state.clearAuthFeedback();
                  },
                  onSubmitted: (_) => _submitOtp(state),
                ),
              ),
            ),
          ],
          if (activeError != null) _AuthInlineBanner(message: activeError, isError: true),
          if (activeInfo != null) _AuthInlineBanner(message: activeInfo, isError: false),
          const SizedBox(height: 10),
          Row(
            children: [
              TextButton.icon(
                onPressed: (cooldown > 0 || state.authBusy)
                    ? null
                    : () => state.resendOtpOrEmail(),
                icon: const Icon(Icons.refresh_rounded, size: 17),
                label: Text(
                  cooldown > 0
                      ? 'Resend in ${cooldown}s'
                      : (isEmailMode ? 'Resend verification email' : state.tr('resend')),
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w700,
                    color: cooldown > 0 ? AppColors.textSubtle : SSColors.teal,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 18),
          SafeButton(
            height: 48,
            label: state.authBusy
                ? 'Verifying...'
                : (isEmailMode ? 'I\'ve verified my email' : state.tr('verify')),
            icon: state.authBusy
                ? const SizedBox(
                    width: 17,
                    height: 17,
                    child: CircularProgressIndicator(strokeWidth: 2.2, color: Colors.white),
                  )
                : null,
            onPressed: () async {
              if (state.authBusy) return;
              if (isEmailMode) {
                final ok = await state.checkEmailVerificationStatus();
                if (ok && context.mounted) {
                  state.navigateTo(AppScreen.perms);
                }
              } else {
                await _submitOtp(state);
              }
            },
          ),
          const SizedBox(height: 8),
          Center(
            child: TextButton(
              onPressed: state.authBusy ? null : () => state.navigateTo(AppScreen.perms),
              child: const Text(
                'Continue offline (local preview)',
                style: TextStyle(color: AppColors.textMuted, fontSize: 13, fontWeight: FontWeight.w600),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Screen 5: Permissions Screen (Slim Pastel Cards + Inline Consent Notice, F-02)
class PermissionsScreen extends StatefulWidget {
  const PermissionsScreen({super.key});

  @override
  State<PermissionsScreen> createState() => _PermissionsScreenState();
}

class _PermissionsScreenState extends State<PermissionsScreen> {
  String? _consentError;

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppStateProvider>();

    Widget permRow({
      required IconData icon,
      required String titleKey,
      required String descKey,
      required SafePermissionKind kind,
    }) {
      final status = state.statusOf(kind);
      final isGranted = status == SafePermissionStatus.granted;
      final isPermDenied = status == SafePermissionStatus.permanentlyDenied;

      return SafeCard(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        borderColor: isGranted
            ? SSColors.teal.withValues(alpha: 0.45)
            : (isPermDenied ? SSColors.amber.withValues(alpha: 0.65) : null),
        child: Row(
          children: [
            Container(
              width: 38,
              height: 38,
              decoration: BoxDecoration(
                color: isGranted ? AppColors.tealSoftBg : AppColors.amberSoftBg,
                borderRadius: BorderRadius.circular(11),
              ),
              child: Icon(icon, color: isGranted ? SSColors.teal : SSColors.amberText, size: 20),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    state.tr(titleKey),
                    style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700, color: SSColors.ink),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    state.tr(descKey),
                    style: const TextStyle(fontSize: 12, color: AppColors.textMuted, height: 1.3),
                  ),
                  if (isPermDenied)
                    const Padding(
                      padding: EdgeInsets.only(top: 3),
                      child: Text(
                        'Denied permanently — open system settings to allow.',
                        style: TextStyle(fontSize: 11, color: SSColors.amberText, fontWeight: FontWeight.w700),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            if (isGranted)
              const Icon(Icons.check_circle_rounded, color: SSColors.teal, size: 24)
            else if (isPermDenied)
              ElevatedButton(
                style: ElevatedButton.styleFrom(
                  backgroundColor: SSColors.amber,
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  minimumSize: const Size(0, 32),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                ),
                onPressed: () => state.openSystemAppSettings(),
                child: const Text('Settings', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700)),
              )
            else
              ElevatedButton(
                style: ElevatedButton.styleFrom(
                  backgroundColor: SSColors.teal,
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                  minimumSize: const Size(0, 32),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                ),
                onPressed: () => state.requestPermissionStep(kind),
                child: const Text('Allow', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700)),
              ),
          ],
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 24, 20, 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            state.tr('pT'),
            style: Theme.of(context).textTheme.displayMedium,
          ),
          const SizedBox(height: 4),
          Text(
            state.tr('pD'),
            style: const TextStyle(fontSize: 14, color: AppColors.textMuted),
          ),
          const SizedBox(height: 14),
          Expanded(
            child: ListView(
              physics: const BouncingScrollPhysics(),
              children: [
                permRow(
                  icon: Icons.location_on_rounded,
                  titleKey: 'pLoc',
                  descKey: 'pLocD',
                  kind: SafePermissionKind.location,
                ),
                const SizedBox(height: 8),
                permRow(
                  icon: Icons.notifications_rounded,
                  titleKey: 'pNo',
                  descKey: 'pNoD',
                  kind: SafePermissionKind.notifications,
                ),
                const SizedBox(height: 8),
                permRow(
                  icon: Icons.mic_rounded,
                  titleKey: 'pMic',
                  descKey: 'pMicD',
                  kind: SafePermissionKind.microphone,
                ),
                const SizedBox(height: 8),
                permRow(
                  icon: Icons.bluetooth_rounded,
                  titleKey: 'pBt',
                  descKey: 'pBtD',
                  kind: SafePermissionKind.bluetooth,
                ),
                if (!state.permLoc) ...[
                  const SizedBox(height: 10),
                  Container(
                    padding: const EdgeInsets.all(11),
                    decoration: BoxDecoration(
                      color: AppColors.amberSoftBg,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: SSColors.amber.withValues(alpha: 0.45)),
                    ),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Icon(Icons.warning_amber_rounded, color: SSColors.amberText, size: 18),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            state.tr('locOff'),
                            style: const TextStyle(fontSize: 12, color: SSColors.inkSecondary, height: 1.35),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
                const SizedBox(height: 10),
                SafeCard(
                  padding: const EdgeInsets.all(12),
                  borderColor: state.consentBystanderNoticeAccepted
                      ? SSColors.teal.withValues(alpha: 0.45)
                      : SSColors.amber.withValues(alpha: 0.55),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        state.tr('consentNoticeT'),
                        style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: SSColors.teal),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        state.tr('consentNoticeD'),
                        style: const TextStyle(fontSize: 12, color: AppColors.textMuted, height: 1.35),
                      ),
                      const SizedBox(height: 6),
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              state.tr('consentAgree'),
                              style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: SSColors.ink),
                            ),
                          ),
                          Switch(
                            value: state.consentBystanderNoticeAccepted && state.consentAdult18Plus,
                            onChanged: (val) {
                              state.setAdultBystanderConsent(val);
                              if (val && _consentError != null) {
                                setState(() => _consentError = null);
                              }
                            },
                            activeThumbColor: SSColors.teal,
                            activeTrackColor: AppColors.tealSoftBg,
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          if (_consentError != null) ...[
            _AuthInlineBanner(message: _consentError!, isError: true),
            const SizedBox(height: 8),
          ],
          SafeButton(
            label: state.tr('allowAll'),
            type: SafeButtonType.secondary,
            height: 44,
            onPressed: state.allowAllPermissions,
          ),
          const SizedBox(height: 8),
          SafeButton(
            label: state.tr('cont'),
            height: 48,
            onPressed: () {
              if (!state.consentBystanderNoticeAccepted || !state.consentAdult18Plus) {
                setState(() => _consentError = 'Please confirm 18+ eligibility & bystander privacy notice above.');
                return;
              }
              setState(() => _consentError = null);
              state.navigateTo(AppScreen.profile);
            },
          ),
        ],
      ),
    );
  }
}

/// Screen 6: Profile Setup (Slim Pastel Form)
class ProfileSetupScreen extends StatefulWidget {
  const ProfileSetupScreen({super.key});

  @override
  State<ProfileSetupScreen> createState() => _ProfileSetupScreenState();
}

class _ProfileSetupScreenState extends State<ProfileSetupScreen> {
  late TextEditingController _nameController;
  String? _nameError;

  @override
  void initState() {
    super.initState();
    final state = context.read<AppStateProvider>();
    _nameController = TextEditingController(
      text: state.userName == 'Ananya Sharma' ? '' : state.userName,
    );
  }

  @override
  void dispose() {
    _nameController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppStateProvider>();
    return Padding(
      padding: const EdgeInsets.fromLTRB(22, 26, 22, 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _lightBackButton(() => state.navigateTo(AppScreen.perms)),
          const SizedBox(height: 18),
          Text(
            state.tr('prT'),
            style: Theme.of(context).textTheme.displayMedium,
          ),
          const SizedBox(height: 6),
          Text(
            state.tr('prD'),
            style: const TextStyle(fontSize: 14.5, color: AppColors.textMuted),
          ),
          const SizedBox(height: 24),
          Text(
            state.tr('name'),
            style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600, color: AppColors.textPrimaryLight),
          ),
          const SizedBox(height: 7),
          Container(
            height: 50,
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.94),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(
                color: _nameError != null ? SSColors.emergency : AppColors.borderMedium,
                width: 1.3,
              ),
              boxShadow: const [
                BoxShadow(color: Color(0x0A0F172A), blurRadius: 8, offset: Offset(0, 3)),
              ],
            ),
            padding: const EdgeInsets.symmetric(horizontal: 14),
            child: Center(
              child: TextField(
                controller: _nameController,
                style: const TextStyle(fontSize: 16, color: SSColors.ink, fontWeight: FontWeight.w600),
                decoration: const InputDecoration(
                  border: InputBorder.none,
                  isDense: true,
                  hintText: 'Enter your full name',
                  hintStyle: TextStyle(color: AppColors.textSubtle, fontWeight: FontWeight.w400),
                ),
                onChanged: (_) {
                  if (_nameError != null) setState(() => _nameError = null);
                },
              ),
            ),
          ),
          if (_nameError != null) _AuthInlineBanner(message: _nameError!, isError: true),
          const SizedBox(height: 10),
          const Text(
            'Other profile preferences & safety PIN can be customized later in the Me tab.',
            style: TextStyle(fontSize: 12.5, color: AppColors.textSubtle, height: 1.4),
          ),
          const Spacer(),
          SafeButton(
            label: state.tr('saveCont'),
            height: 48,
            onPressed: () {
              final trimmed = _nameController.text.trim();
              if (trimmed.length < 2) {
                setState(() => _nameError = 'Enter your full name so contacts recognize your SOS alert.');
                return;
              }
              setState(() => _nameError = null);
              state.updateProfile(name: trimmed);
              state.navigateTo(AppScreen.contacts);
            },
          ),
        ],
      ),
    );
  }
}
