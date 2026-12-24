import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'core/theme/app_theme.dart';
import 'core/widgets/app_update_dialog.dart';
import 'core/widgets/bottom_nav_bar.dart';
import 'core/widgets/safesignal_3d_artwork.dart';
import 'providers/app_state_provider.dart';
import 'services/app_update_service.dart';
import 'features/onboarding_screens.dart';
import 'features/contacts_screen.dart';
import 'features/hardware_screens.dart';
import 'features/home_screen.dart';
import 'features/distress_detect_screen.dart';
import 'features/sos_flow_screens.dart';
import 'features/history_screen.dart';
import 'features/settings_screen.dart';
import 'features/practice_mode_screen.dart';
import 'features/ai_monitor_screen.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  SystemChrome.setSystemUIOverlayStyle(
    const SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
      statusBarIconBrightness: Brightness.dark,
      statusBarBrightness: Brightness.light,
      systemNavigationBarColor: Color(0xFFF3F8FC),
      systemNavigationBarIconBrightness: Brightness.dark,
    ),
  );
  runApp(const SafeSignalApp(enableColdStartGate: true, showAnimatedSplash: true));
}

class SafeSignalApp extends StatelessWidget {
  final Map<String, dynamic>? preloadedState;
  final bool enableColdStartGate;
  final bool showAnimatedSplash;
  const SafeSignalApp({
    super.key,
    this.preloadedState,
    this.enableColdStartGate = false,
    this.showAnimatedSplash = false,
  });

  @override
  Widget build(BuildContext context) {
    return ChangeNotifierProvider(
      create: (_) => AppStateProvider(preloadedState: preloadedState),
      child: MaterialApp(
        title: 'SafeSignal',
        debugShowCheckedModeBanner: false,
        theme: AppTheme.lightTheme,
        home: SafeSignalMainView(
          enableColdStartGate: enableColdStartGate,
          showAnimatedSplash: showAnimatedSplash,
        ),
      ),
    );
  }
}

class SafeSignalMainView extends StatefulWidget {
  final bool enableColdStartGate;
  final bool showAnimatedSplash;
  const SafeSignalMainView({
    super.key,
    this.enableColdStartGate = false,
    this.showAnimatedSplash = false,
  });

  @override
  State<SafeSignalMainView> createState() => _SafeSignalMainViewState();
}

class _SafeSignalMainViewState extends State<SafeSignalMainView> with WidgetsBindingObserver {
  bool _splashActive = false;
  bool _autoUpdateCheckScheduled = false;
  Timer? _splashTimer;
  final AppUpdateService _updateService = AppUpdateService();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _splashActive = widget.showAnimatedSplash;
    if (_splashActive) {
      _splashTimer = Timer(const Duration(milliseconds: 1450), () {
        if (mounted) {
          setState(() => _splashActive = false);
          _scheduleSilentUpdateCheck();
        }
      });
    } else if (widget.enableColdStartGate) {
      _scheduleSilentUpdateCheck();
    }
  }

  void _scheduleSilentUpdateCheck() {
    if (_autoUpdateCheckScheduled || !widget.enableColdStartGate) return;
    _autoUpdateCheckScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _runSilentUpdateCheck();
    });
  }

  Future<void> _runSilentUpdateCheck() async {
    if (!mounted) return;
    final state = context.read<AppStateProvider>();
    // Never interrupt onboarding or active emergency/practice flows.
    if (!state.isOnboarded ||
        state.isHydratingSnapshot ||
        state.isPracticeMode ||
        state.currentScreen == AppScreen.detect ||
        state.currentScreen == AppScreen.countdown ||
        state.currentScreen == AppScreen.sos ||
        state.currentScreen == AppScreen.resolved) {
      return;
    }

    if (!await _updateService.shouldRunAutoCheck()) return;
    final result = await _updateService.checkForUpdates(
      respectSkippedVersion: true,
    );
    if (!mounted ||
        result.status != AppUpdateCheckStatus.updateAvailable ||
        result.update == null) {
      return;
    }

    final current = context.read<AppStateProvider>();
    if (current.currentScreen == AppScreen.detect ||
        current.currentScreen == AppScreen.countdown ||
        current.currentScreen == AppScreen.sos) {
      return;
    }

    final update = result.update!;
    final messenger = ScaffoldMessenger.maybeOf(context);
    messenger?.showSnackBar(
      SnackBar(
        behavior: SnackBarBehavior.floating,
        duration: const Duration(seconds: 8),
        content: Text(
          current.lang == 'hi'
              ? 'नया SafeSignal अपडेट उपलब्ध है (${update.version.displayLabel})'
              : 'SafeSignal ${update.version.displayLabel} is available',
        ),
        action: SnackBarAction(
          label: current.lang == 'hi' ? 'अपडेट करें' : 'Update',
          textColor: SSColors.teal,
          onPressed: () {
            if (!mounted) return;
            showAppUpdateDialog(
              context,
              update: update,
              installedVersion: result.installedVersion,
              service: _updateService,
              lang: current.lang,
            );
          },
        ),
      ),
    );
  }

  @override
  void dispose() {
    _splashTimer?.cancel();
    _updateService.dispose();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && mounted) {
      context.read<AppStateProvider>().onAppResumed();
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      resizeToAvoidBottomInset: false,
      backgroundColor: SSColors.canvas,
      body: Container(
        decoration: const BoxDecoration(gradient: AppColors.screenBgGradient),
        child: SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 480),
              child: AnimatedSwitcher(
                duration: const Duration(milliseconds: 280),
                switchInCurve: Curves.easeOutCubic,
                child: _splashActive
                    ? const _Animated3DSplashView(key: ValueKey('splash_3d'))
                    : _PhoneScreenRouter(
                        key: const ValueKey('main_router'),
                        enableColdStartGate: widget.enableColdStartGate,
                      ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _Animated3DSplashView extends StatefulWidget {
  const _Animated3DSplashView({super.key});

  @override
  State<_Animated3DSplashView> createState() => _Animated3DSplashViewState();
}

class _Animated3DSplashViewState extends State<_Animated3DSplashView> with SingleTickerProviderStateMixin {
  late final AnimationController _entranceCtrl;

  @override
  void initState() {
    super.initState();
    _entranceCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1100),
    )..forward();
  }

  @override
  void dispose() {
    _entranceCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final fade = CurvedAnimation(parent: _entranceCtrl, curve: Curves.easeOutCubic);
    final slide = Tween<Offset>(begin: const Offset(0, 0.08), end: Offset.zero).animate(fade);

    return FadeTransition(
      opacity: fade,
      child: SlideTransition(
        position: slide,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 36),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              const Spacer(flex: 2),
              const SafeSignal3DArtwork(
                size: 172,
                variant: ShieldHeroVariant.splash,
              ),
              const SizedBox(height: 20),
              const Text(
                'SafeSignal',
                style: TextStyle(
                  fontSize: 32,
                  fontWeight: FontWeight.w800,
                  letterSpacing: -0.7,
                  color: SSColors.ink,
                ),
              ),
              const SizedBox(height: 6),
              const Text(
                'Smart Personal Protection',
                style: TextStyle(
                  fontSize: 14.5,
                  fontWeight: FontWeight.w500,
                  color: AppColors.textMuted,
                ),
              ),
              const Spacer(flex: 2),
              SizedBox(
                width: 96,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(999),
                  child: const LinearProgressIndicator(
                    minHeight: 4,
                    backgroundColor: Color(0xFFD6E4F0),
                    valueColor: AlwaysStoppedAnimation<Color>(SSColors.teal),
                  ),
                ),
              ),
              const SizedBox(height: 20),
            ],
          ),
        ),
      ),
    );
  }
}

class _PhoneScreenRouter extends StatelessWidget {
  final bool enableColdStartGate;
  const _PhoneScreenRouter({super.key, required this.enableColdStartGate});

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppStateProvider>();
    if (enableColdStartGate && state.isHydratingSnapshot) {
      return const Center(
        child: SafeSignal3DArtwork(size: 112, variant: ShieldHeroVariant.splash),
      );
    }

    // 1. Full-screen emergency & specialized routes
    switch (state.currentScreen) {
      case AppScreen.detect:
        return const DistressDetectScreen();
      case AppScreen.countdown:
        return const CountdownScreen();
      case AppScreen.sos:
        return const ActiveSosScreen();
      case AppScreen.resolved:
        return const ResolvedScreen();
      case AppScreen.practice:
        return const PracticeModeScreen();
      case AppScreen.monitor:
        return const AiMonitorScreen();
      case AppScreen.pair:
        return const BadgePairingScreen();
      case AppScreen.diag:
        return const HardwareDiagnosticScreen();
      default:
        break;
    }

    // 2. Initial Onboarding Flow (if not yet completed)
    if (!state.isOnboarded) {
      switch (state.currentScreen) {
        case AppScreen.langSelect:
          return const LanguageSelectScreen();
        case AppScreen.v2Intro:
        case AppScreen.ob1:
        case AppScreen.ob2:
        case AppScreen.ob3:
        case AppScreen.splash:
          return const SingleIntroScreen();
        case AppScreen.login:
          return const LoginScreen();
        case AppScreen.otp:
          return const OtpScreen();
        case AppScreen.perms:
          return const PermissionsScreen();
        case AppScreen.profile:
          return const ProfileSetupScreen();
        case AppScreen.contacts:
          return const ContactsScreen();
        default:
          return const LanguageSelectScreen();
      }
    }

    // 3. Main 4-Tab Interface (Home, Contacts, Activity, Me)
    return Scaffold(
      resizeToAvoidBottomInset: false,
      backgroundColor: Colors.transparent,
      body: AnimatedSwitcher(
        duration: const Duration(milliseconds: 200),
        switchInCurve: Curves.easeOutCubic,
        child: KeyedSubtree(
          key: ValueKey<AppTab>(state.currentTab),
          child: _buildCurrentTab(state.currentTab),
        ),
      ),
      bottomNavigationBar: const BottomNavBar(),
    );
  }

  Widget _buildCurrentTab(AppTab tab) {
    switch (tab) {
      case AppTab.home:
        return const HomeScreen();
      case AppTab.contacts:
        return const ContactsScreen();
      case AppTab.activity:
        return const HistoryScreen();
      case AppTab.me:
        return const SettingsScreen();
    }
  }
}
