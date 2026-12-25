import 'dart:async';
import 'dart:io' show Platform;
import 'package:flutter/foundation.dart';
import 'package:uuid/uuid.dart';
import '../core/models/ai_prompt_event_payload.dart';
import '../core/models/contact.dart';
import '../core/models/audit_item.dart';
import '../core/l10n/app_strings.dart';
import '../services/api_client.dart';
import '../services/app_persistence_service.dart';
import '../services/audio_guard_bridge.dart';
import '../services/ble_badge_service.dart';
import '../services/edge_ai_engine.dart';
import '../services/firebase_auth_service.dart';
import '../services/location_service.dart';
import '../services/model_manager.dart';
import '../services/offline_outbox_service.dart';
import '../services/permissions_service.dart';

enum AppTab { home, contacts, activity, me }

enum AppScreen {
  // Onboarding screens
  langSelect,
  v2Intro,
  login,
  otp,
  perms,
  profile,
  // Main app tab router
  mainTabs,
  // Emergency full-screen routes (no bottom nav)
  detect,
  countdown,
  sos,
  resolved,
  // Modal / sub-screens
  pair,
  diag,
  practice,
  // Legacy alias for compatibility
  home,
  contacts,
  history,
  settings,
  monitor,
  splash,
  ob1,
  ob2,
  ob3,
}

enum ProtectionLevel {
  protected,
  partlyProtected,
  notProtected,
}

class FailureStateInfo {
  final String messageKey;
  final String actionKey;
  final VoidCallback? onAction;

  const FailureStateInfo({
    required this.messageKey,
    required this.actionKey,
    this.onAction,
  });
}

class AppStateProvider extends ChangeNotifier {
  final AppStrings _strings = AppStrings();
  
  AppScreen _currentScreen = AppScreen.langSelect;
  AppTab _currentTab = AppTab.home;
  String _lang = 'en'; // 'en' or 'hi'
  
  // Navigation
  AppScreen get currentScreen => _currentScreen;
  AppTab get currentTab => _currentTab;
  String get lang => _lang;
  AppStrings get strings => _strings;

  // Profile (v2: Name only in initial setup; other fields in Me)
  String userName = 'Ananya Sharma';
  String userCity = 'Pune';
  String dialCode = '+91';
  String userPhone = '';
  String userEmail = '';
  bool isAuthVerified = false;
  String safetyPin = '1234';
  String duressPin = '9876';

  // Live Auth State (Firebase Phone OTP + Email Verification)
  AuthChannel selectedAuthChannel = AuthChannel.phone;
  bool authBusy = false;
  String? authErrorMessage;
  String? authInfoMessage;
  int resendCooldownSeconds = 0;
  Timer? _resendCooldownTimer;

  // State flags
  bool isOnboarded = false;
  bool isPracticeMode = false;
  bool isBadgePaired = false;
  bool isMonitoringPaused = false;
  bool skipBadgeSetup = false;
  bool hasCompletedPracticeDrill = false;

  // Real OS Permissions (F-02) & Phase 2 Core Services (F-10, F-11, F-12, N-07, N-08)
  late final PermissionsService _permissionsService;
  late final ModelManager _modelManager;
  late final AudioGuardBridge _guardBridge;
  late final SafeSignalApiClient _apiClient;
  late final OfflineOutboxService _outboxService;
  late final SafeLocationService _locationService;
  late final BleBadgeService _bleBadgeService;
  late final AppPersistenceService _persistenceService;
  late final AuthGateway _authGateway;
  late final WhisperVerifierGateway? _whisperGateway;
  late final Uuid _uuid;
  EdgeAiEngine? _aiEngine;
  bool _hasHydrated = false;
  bool isHydratingSnapshot = true;
  bool _persistPending = false;
  bool _suppressPersist = false;
  Future<void>? _activePersistFuture;
  Timer? _hydrateTimeoutTimer;

  SafeSignalApiClient get apiClient => _apiClient;
  OfflineOutboxService get outboxService => _outboxService;
  SafeLocationService get locationService => _locationService;
  BleBadgeService get bleBadgeService => _bleBadgeService;

  // Phase 2 Live Incident, Outbox & Location State
  String? activeIncidentId;
  String? activeClientIncidentId;
  String? activeTrackingToken;
  String? activePromptEventId;
  String activeAlertRouteLabel = '';
  String guardAckStatus = '';
  String assignedResponderName = '';
  EvaluatedLocationState? latestLocationState;
  List<OutboxRecord> pendingOutboxAlerts = const [];
  String _pendingTriggerSource = 'manual_sos';
  DateTime? _lastPromptShownAtUtc;

  int get pendingOutboxCount => pendingOutboxAlerts.length;

  Map<SafePermissionKind, SafePermissionStatus> permissionStatuses = {
    SafePermissionKind.location: SafePermissionStatus.denied,
    SafePermissionKind.notifications: SafePermissionStatus.denied,
    SafePermissionKind.microphone: SafePermissionStatus.denied,
    SafePermissionKind.bluetooth: SafePermissionStatus.denied,
  };

  bool get permMic => permissionStatuses[SafePermissionKind.microphone] == SafePermissionStatus.granted && !simMicBlocked;
  bool get permLoc => permissionStatuses[SafePermissionKind.location] == SafePermissionStatus.granted && !simLocationDenied;
  bool get permBluetooth => permissionStatuses[SafePermissionKind.bluetooth] == SafePermissionStatus.granted;
  bool get permNotifications => permissionStatuses[SafePermissionKind.notifications] == SafePermissionStatus.granted && !simNotificationsDenied;

  SafePermissionStatus statusOf(SafePermissionKind kind) => permissionStatuses[kind] ?? SafePermissionStatus.denied;

  // Guard Mode Live AI Audio Runtime (F-01, F-04, F-07, F-08, N-09, F-05, F-03)
  GuardRuntimeState guardState = GuardRuntimeState.off;
  String guardStatusReason = '';
  List<double> liveWaveformBars = const [12.0, 16.0, 12.0, 16.0, 12.0];
  double liveRmsDb = -60.0;
  double ambientNoiseFloorDb = -52.0;
  int aiInferenceCount = 0;
  int aiTotalHops = 0;
  double aiLastInferenceMs = 0.0;
  bool aiGateOpen = false;
  double aiGateThresholdDb = -46.0;
  double aiLastScore = 0.0;
  int aiPositiveVotes = 0;
  int aiVoteRequired = 3;
  double aiLastPeak = 0.0;
  String aiLastClassSummary = '';
  String aiLastTranscript = '';
  int aiWhisperCount = 0;
  double aiLastWhisperMs = 0.0;
  bool aiWhisperActive = false;
  bool aiIndependentVadActive = false;
  int aiCooldownRemainingSeconds = 0;
  String? aiLastError;
  bool aiIsSmokeTestModel = false;
  bool isModelSignatureVerified = false;
  String loadedModelSummary = 'AI model not yet loaded';
  bool isBatteryOptimizationIgnored = false;
  EdgeDetectionEvent? lastDetectionEvent;
  String? bleUiError;
  bool bleIncludeAllNearby = false;
  String? bleLastInfo;

  // Privacy & Versioned DPDP Consents (N-02 / D-04 & N-04)
  static const String privacyNoticeVersion = '2026-12-09.v1';
  bool privOnDeviceOnly = true;
  bool privLocationSharing = true;
  bool privSaveAudioClips = false; // N-02/D-04: optional explicit feedback clip share (default OFF)
  bool privAskAgainIfNoReply = true;
  bool consentAdult18Plus = false;
  bool consentBystanderNoticeAccepted = false;
  final List<Map<String, dynamic>> consentLedger = [];
  bool lastIncidentUnconfirmed = false;

  // Simulations / Fault injection
  bool simBadgeOffline = false;
  bool simMicBlocked = false;
  bool simLocationOff = false;
  bool simLocationDenied = false;
  bool simNotificationsDenied = false;
  bool simBadgeLowBattery = false;
  bool simBadgeFault = false;
  bool simNoInternet = false;
  bool simCellularOnly = false;
  bool simServerUnreachable = false;
  bool simAlertNoReply = false;

  // Contacts
  List<TrustedContact> contacts = [
    const TrustedContact(
      id: '1',
      name: 'Priya Sharma',
      phone: '+91 98xxx 11204',
      relationshipKey: 'mom',
      isPrimary: true,
    ),
    const TrustedContact(
      id: '2',
      name: 'Rahul Sharma',
      phone: '+91 97xxx 30871',
      relationshipKey: 'bro',
    ),
    const TrustedContact(
      id: '3',
      name: 'Campus Security Desk',
      phone: '+91 99xxx 40562',
      relationshipKey: 'campusTag',
      isCampusSecurity: true,
    ),
  ];

  // History Activity Filter
  ActivityType historyFilter = ActivityType.all;

  // Emergency & Countdown
  int countdownSeconds = 10;
  int detectCountdownSeconds = 15;
  int activeSosSeconds = 0;
  Timer? _countdownTimer;
  Timer? _detectTimer;
  Timer? _sosActiveTimer;
  String lastSosDuration = '00:00';
  bool? wasFalseAlarm;

  // SOS hold progress (0.0 to 1.0)
  double sosHoldProgress = 0.0;
  Timer? _holdTimer;

  // Delivery status for SOS contacts
  Map<String, String> contactDeliveryStatus = {};
  bool _disposed = false;

  AppStateProvider({
    PermissionsService? permissionsService,
    ModelManager? modelManager,
    AudioGuardBridge? guardBridge,
    SafeSignalApiClient? apiClient,
    OfflineOutboxService? outboxService,
    SafeLocationService? locationService,
    BleBadgeService? bleBadgeService,
    AppPersistenceService? persistenceService,
    AuthGateway? authGateway,
    WhisperVerifierGateway? whisperGateway,
    Map<String, dynamic>? preloadedState,
    Uuid? uuid,
  }) {
    _permissionsService = permissionsService ?? PermissionsService();
    _modelManager = modelManager ?? ModelManager();
    _guardBridge = guardBridge ?? AudioGuardBridge();
    _apiClient = apiClient ?? SafeSignalApiClient();
    _locationService = locationService ?? SafeLocationService();
    _outboxService = outboxService ??
        OfflineOutboxService(
          apiClient: _apiClient,
          onScheduleBackgroundWorker: () => _guardBridge.scheduleOutboxSync(),
        );
    _bleBadgeService = bleBadgeService ?? BleBadgeService();
    _persistenceService = persistenceService ?? AppPersistenceService();
    _authGateway = authGateway ?? FirebaseAuthService();
    _whisperGateway = whisperGateway ??
        ((!kIsWeb && !Platform.environment.containsKey('FLUTTER_TEST') && Platform.isAndroid)
            ? MethodChannelWhisperGateway()
            : null);
    _uuid = uuid ?? const Uuid();

    _authGateway.onAutoVerified = (AuthActionResult res) {
      if (_disposed || !res.success) return;
      unawaited(_handleAutoVerifiedAuth(res));
    };

    _apiClient.onTokensUpdated = () => unawaited(_persistState());
    _bleBadgeService.onFrameVerified = () => unawaited(_persistState());

    _bleBadgeService.onSosTrigger = () {
      if (_disposed) return;
      if (_currentScreen != AppScreen.countdown && _currentScreen != AppScreen.sos) {
        triggerBadgeSosCountdown();
      }
    };
    _bleBadgeService.onLinkChanged = ({required bool connected, required String reason}) {
      if (_disposed) return;
      isBadgePaired = _bleBadgeService.isBonded;
      simBadgeOffline = !connected && _bleBadgeService.isBonded;
      notifyListeners();
    };

    _initDefaults();
    if (preloadedState != null) {
      _applySnapshot(preloadedState);
      _hasHydrated = true;
      isHydratingSnapshot = false;
    }

    // Defer platform channel / SQLite I/O off frame 1 for fast cold start.
    Future.microtask(() async {
      if (_disposed) return;
      if (!_hasHydrated) {
        await _hydrateFromStorageAsync();
      }
      unawaited(_authGateway.ensureInitialized());
      try {
        await refreshPermissions();
      } catch (_) {}
      try {
        await _refreshOutboxCache();
        await drainOfflineOutbox();
      } catch (_) {}
      if (_disposed) return;
      if (_bleBadgeService.pairedDevice != null) {
        unawaited(reconnectBleBadge());
      }
      if (activeIncidentId != null && _apiClient.hasSession) {
        _connectWearerSocketIfAuthed();
      }
    });
  }

  Future<void> _hydrateFromStorageAsync() async {
    if (_hasHydrated || _disposed) return;
    _hasHydrated = true;
    _hydrateTimeoutTimer = Timer(const Duration(milliseconds: 400), () {
      if (isHydratingSnapshot && !_disposed) {
        isHydratingSnapshot = false;
        notifyListeners();
      }
    });
    try {
      final snap = await _persistenceService.loadSnapshot();
      if (snap != null && !_disposed) {
        _applySnapshot(snap);
      }
    } catch (_) {
      // Fall back safely to default state on platform error
    } finally {
      _hydrateTimeoutTimer?.cancel();
      _hydrateTimeoutTimer = null;
      isHydratingSnapshot = false;
      if (!_disposed) notifyListeners();
    }
  }

  void _applySnapshot(Map<String, dynamic> snap) {
    final storedLang = snap['lang']?.toString();
    if (storedLang == 'en' || storedLang == 'hi') _lang = storedLang!;

    if (snap['userName'] is String && (snap['userName'] as String).isNotEmpty) {
      userName = snap['userName'] as String;
    }
    if (snap['userCity'] is String) userCity = snap['userCity'] as String;
    if (snap['dialCode'] is String && (snap['dialCode'] as String).isNotEmpty) {
      dialCode = snap['dialCode'] as String;
    }
    if (snap['userPhone'] is String && (snap['userPhone'] as String).isNotEmpty) {
      userPhone = snap['userPhone'] as String;
    }
    if (snap['userEmail'] is String && (snap['userEmail'] as String).isNotEmpty) {
      userEmail = snap['userEmail'] as String;
    }
    if (snap['isAuthVerified'] is bool) {
      isAuthVerified = snap['isAuthVerified'] as bool;
    }
    if (snap['safetyPin'] is String && (snap['safetyPin'] as String).isNotEmpty) {
      safetyPin = snap['safetyPin'] as String;
    }

    isOnboarded = snap['isOnboarded'] == true;
    hasCompletedPracticeDrill = snap['hasCompletedPracticeDrill'] == true;
    skipBadgeSetup = snap['skipBadgeSetup'] == true;
    privLocationSharing = snap['privLocationSharing'] is bool ? snap['privLocationSharing'] as bool : privLocationSharing;
    privSaveAudioClips = snap['privSaveAudioClips'] is bool ? snap['privSaveAudioClips'] as bool : privSaveAudioClips;
    privAskAgainIfNoReply = snap['privAskAgainIfNoReply'] is bool ? snap['privAskAgainIfNoReply'] as bool : privAskAgainIfNoReply;
    consentAdult18Plus = snap['consentAdult18Plus'] == true;
    consentBystanderNoticeAccepted = snap['consentBystanderNoticeAccepted'] == true;

    final rawContacts = snap['contacts'];
    if (rawContacts is List) {
      final parsed = rawContacts
          .whereType<Map>()
          .map((m) => TrustedContact.fromJson(Map<String, dynamic>.from(m)))
          .where((c) => c.id.isNotEmpty || c.name.isNotEmpty)
          .toList();
      if (parsed.isNotEmpty) {
        contacts = parsed;
      }
    }

    final rawLedger = snap['consentLedger'];
    if (rawLedger is List) {
      consentLedger
        ..clear()
        ..addAll(rawLedger.whereType<Map>().map((m) => Map<String, dynamic>.from(m)));
    }

    final baseUrl = snap['apiBaseUrl']?.toString();
    if (baseUrl != null && baseUrl.isNotEmpty) {
      _apiClient.baseUrl = baseUrl;
    }
    final accTok = snap['accessToken']?.toString();
    final refTok = snap['refreshToken']?.toString();
    final uid = snap['userId']?.toString();
    if (accTok != null && accTok.isNotEmpty) {
      _apiClient.accessToken = accTok;
      _apiClient.refreshToken = refTok;
      _apiClient.userId = uid;
    }

    final badgeJson = snap['badgeDevice'];
    final badgeSecret = snap['badgeSecret']?.toString();
    if (badgeJson is Map && badgeSecret != null && badgeSecret.isNotEmpty) {
      final dev = DiscoveredBadgeDevice(
        remoteId: badgeJson['remoteId']?.toString() ?? '',
        name: badgeJson['name']?.toString() ?? 'SafeSignal Badge',
        serialNumber: badgeJson['serialNumber']?.toString() ?? '',
        rssi: (badgeJson['rssi'] as num?)?.toInt() ?? -60,
        isBonded: true,
      );
      _bleBadgeService.restorePersistedBond(
        device: dev,
        sharedSecret: badgeSecret,
        lastAcceptedCounter: (snap['badgeLastCounter'] as num?)?.toInt() ?? 0,
        registeredBackendDeviceId: snap['badgeBackendDeviceId']?.toString(),
      );
      isBadgePaired = true;
      simBadgeOffline = true; // Reconnects cleanly in microtask
    }

    activeIncidentId = snap['activeIncidentId']?.toString();
    activeClientIncidentId = snap['activeClientIncidentId']?.toString();
    activeTrackingToken = snap['activeTrackingToken']?.toString();
    lastIncidentUnconfirmed = snap['lastIncidentUnconfirmed'] == true;
    activeAlertRouteLabel = snap['activeAlertRouteLabel']?.toString() ?? '';
    guardAckStatus = snap['guardAckStatus']?.toString() ?? '';
    assignedResponderName = snap['assignedResponderName']?.toString() ?? '';

    if (snap['guardModeWasActive'] == true && guardState == GuardRuntimeState.off) {
      guardStatusReason = 'Guard Mode paused when app closed — tap to resume';
    }

    if (isOnboarded) {
      _currentTab = AppTab.home;
      _currentScreen = (activeIncidentId != null && activeIncidentId!.isNotEmpty)
          ? AppScreen.sos
          : AppScreen.mainTabs;
    }
  }

  Map<String, dynamic> toPersistenceSnapshot() {
    final badge = _bleBadgeService.pairedDevice;
    return {
      'lang': _lang,
      'userName': userName,
      'userCity': userCity,
      'dialCode': dialCode,
      'userPhone': userPhone,
      'userEmail': userEmail,
      'isAuthVerified': isAuthVerified,
      'safetyPin': safetyPin,
      'isOnboarded': isOnboarded,
      'hasCompletedPracticeDrill': hasCompletedPracticeDrill,
      'skipBadgeSetup': skipBadgeSetup,
      'privLocationSharing': privLocationSharing,
      'privSaveAudioClips': privSaveAudioClips,
      'privAskAgainIfNoReply': privAskAgainIfNoReply,
      'consentAdult18Plus': consentAdult18Plus,
      'consentBystanderNoticeAccepted': consentBystanderNoticeAccepted,
      'consentLedger': consentLedger,
      'contacts': contacts.map((c) => c.toJson()).toList(),
      'apiBaseUrl': _apiClient.baseUrl,
      'accessToken': _apiClient.accessToken,
      'refreshToken': _apiClient.refreshToken,
      'userId': _apiClient.userId,
      'badgeDevice': badge != null
          ? {
              'remoteId': badge.remoteId,
              'name': badge.name,
              'serialNumber': badge.serialNumber,
              'rssi': badge.rssi,
            }
          : null,
      'badgeSecret': _bleBadgeService.pairedSecretCode,
      'badgeLastCounter': _bleBadgeService.lastAcceptedCounter,
      'badgeBackendDeviceId': _bleBadgeService.registeredBackendDeviceId,
      'activeIncidentId': activeIncidentId,
      'activeClientIncidentId': activeClientIncidentId,
      'activeTrackingToken': activeTrackingToken,
      'lastIncidentUnconfirmed': lastIncidentUnconfirmed,
      'activeAlertRouteLabel': activeAlertRouteLabel,
      'guardAckStatus': guardAckStatus,
      'assignedResponderName': assignedResponderName,
      'guardModeWasActive':
          guardState == GuardRuntimeState.listening || guardState == GuardRuntimeState.pausedForCall,
    };
  }

  Future<void> _persistState() {
    if (_suppressPersist) return Future.value();
    _persistPending = true;
    return _activePersistFuture ??= _flushPersistLoop();
  }

  Future<void> _flushPersistLoop() async {
    try {
      while (_persistPending && !_disposed && !_suppressPersist) {
        _persistPending = false;
        await _persistenceService.saveSnapshot(toPersistenceSnapshot());
      }
    } finally {
      _activePersistFuture = null;
    }
  }

  Future<void> flushPersistence() => _persistState();

  Future<void> deleteMyDataAndReset() async {
    _suppressPersist = true;
    _persistPending = false;
    await (_activePersistFuture ?? Future.value());
    try {
      await stopGuardMode();
      if (_apiClient.hasSession) {
        try {
          await _apiClient.deleteMyAccount();
        } catch (_) {}
      }
      _apiClient.clearSession();
      await _authGateway.signOut();
      await _bleBadgeService.unpair();
      await _persistenceService.clearSnapshot();
      userPhone = '';
      userEmail = '';
      isAuthVerified = false;
      authErrorMessage = null;
      authInfoMessage = null;
      isOnboarded = false;
      hasCompletedPracticeDrill = false;
      skipBadgeSetup = false;
      isBadgePaired = false;
      consentAdult18Plus = false;
      consentBystanderNoticeAccepted = false;
      privSaveAudioClips = false;
      consentLedger.clear();
      activeIncidentId = null;
      activeClientIncidentId = null;
      activeTrackingToken = null;
      _currentScreen = AppScreen.langSelect;
      _currentTab = AppTab.home;
      notifyListeners();
    } finally {
      _suppressPersist = false;
    }
  }

  @override
  void notifyListeners() {
    if (_disposed) return;
    super.notifyListeners();
  }

  void _initDefaults() {
    contactDeliveryStatus = {
      '1': 'Delivered',
      '2': 'Delivered',
      '3': 'Delivered',
    };
  }

  String tr(String key) => _strings.get(key, _lang);

  void setLanguage(String langCode) {
    if (_lang != langCode) {
      _lang = langCode;
      unawaited(_persistState());
      notifyListeners();
    }
  }

  void switchTab(AppTab tab) {
    _currentTab = tab;
    _currentScreen = AppScreen.mainTabs;
    notifyListeners();
  }

  void navigateTo(AppScreen screen) {
    _currentScreen = screen;
    if (isOnboarded) {
      if (screen == AppScreen.home) {
        _currentTab = AppTab.home;
        _currentScreen = AppScreen.mainTabs;
      } else if (screen == AppScreen.contacts) {
        _currentTab = AppTab.contacts;
        _currentScreen = AppScreen.mainTabs;
      } else if (screen == AppScreen.history) {
        _currentTab = AppTab.activity;
        _currentScreen = AppScreen.mainTabs;
      } else if (screen == AppScreen.settings) {
        _currentTab = AppTab.me;
        _currentScreen = AppScreen.mainTabs;
      }
    }

    if (screen != AppScreen.countdown && screen != AppScreen.sos && screen != AppScreen.resolved && screen != AppScreen.detect) {
      isPracticeMode = false;
    }

    // Auto-start 15s timer if navigating to Distress Detect
    if (screen == AppScreen.detect) {
      _lastPromptShownAtUtc = DateTime.now().toUtc();
      _startDetectCountdown();
    } else {
      _detectTimer?.cancel();
    }

    notifyListeners();
  }

  // --- v2 Protection Level Computation ---
  ProtectionLevel get protectionLevel {
    if (simMicBlocked || !permMic || contacts.isEmpty || simLocationDenied) {
      return ProtectionLevel.notProtected;
    }
    if (simBadgeOffline || !isBadgePaired || simLocationOff || !permLoc ||
        simNoInternet || simCellularOnly || isMonitoringPaused || simBadgeLowBattery ||
        simBadgeFault || simServerUnreachable) {
      return ProtectionLevel.partlyProtected;
    }
    return ProtectionLevel.protected;
  }

  // Active failure state banner (at most one amber card on Home)
  FailureStateInfo? get activeFailureState {
    if (contacts.isEmpty) {
      return FailureStateInfo(
        messageKey: 'stNoContacts',
        actionKey: 'actAddContact',
        onAction: () => switchTab(AppTab.contacts),
      );
    }
    if (simLocationDenied || statusOf(SafePermissionKind.location) == SafePermissionStatus.permanentlyDenied) {
      return FailureStateInfo(
        messageKey: 'stLocDenied',
        actionKey: 'actOpenSettings',
        onAction: () => openSystemAppSettings(),
      );
    }
    if (simLocationOff || !permLoc) {
      return FailureStateInfo(
        messageKey: 'stLocOff',
        actionKey: 'actTurnOn',
        onAction: () => fixLocation(),
      );
    }
    if (statusOf(SafePermissionKind.microphone) == SafePermissionStatus.permanentlyDenied) {
      return FailureStateInfo(
        messageKey: 'stMicDenied',
        actionKey: 'actOpenSettings',
        onAction: () => openSystemAppSettings(),
      );
    }
    if (simMicBlocked || !permMic) {
      return FailureStateInfo(
        messageKey: 'stMicDenied',
        actionKey: 'actAllowMic',
        onAction: () => fixAiMonitoring(),
      );
    }
    if (simNotificationsDenied || !permNotifications) {
      return FailureStateInfo(
        messageKey: 'stNotifDenied',
        actionKey: 'actAllowNotif',
        onAction: () => requestPermissionStep(SafePermissionKind.notifications),
      );
    }
    if (guardState == GuardRuntimeState.notListeningWatchdog) {
      return FailureStateInfo(
        messageKey: 'stWatchdogTripped',
        actionKey: 'actResume',
        onAction: () => startGuardMode(),
      );
    }
    if (guardState == GuardRuntimeState.pausedForCall || isMonitoringPaused) {
      return FailureStateInfo(
        messageKey: guardState == GuardRuntimeState.pausedForCall ? 'stPausedCall' : 'stListeningPaused',
        actionKey: guardState == GuardRuntimeState.pausedForCall ? '' : 'actResume',
        onAction: () => togglePauseMonitoring(),
      );
    }
    if ((simBadgeOffline || !isBadgePaired) && !skipBadgeSetup) {
      return FailureStateInfo(
        messageKey: 'stBadgeNotConn',
        actionKey: 'actReconnect',
        onAction: () => fixBadge(),
      );
    }
    if (simBadgeLowBattery) {
      return FailureStateInfo(
        messageKey: 'stBadgeLowBat',
        actionKey: 'actHowToCharge',
        onAction: () => navigateTo(AppScreen.diag),
      );
    }
    if (simBadgeFault) {
      return FailureStateInfo(
        messageKey: 'stBadgeFault',
        actionKey: 'actRunDiag',
        onAction: () => navigateTo(AppScreen.diag),
      );
    }
    if (simNoInternet) {
      return FailureStateInfo(
        messageKey: 'stNoInternet',
        actionKey: 'actDetails',
        onAction: () {},
      );
    }
    if (simCellularOnly) {
      return const FailureStateInfo(
        messageKey: 'stCellularOnly',
        actionKey: '',
      );
    }
    if (simServerUnreachable) {
      return const FailureStateInfo(
        messageKey: 'stServerDown',
        actionKey: '',
      );
    }
    if (simAlertNoReply) {
      return FailureStateInfo(
        messageKey: 'stNoReply',
        actionKey: 'actCallContact',
        onAction: () {},
      );
    }
    if (isPracticeMode) {
      return FailureStateInfo(
        messageKey: 'stPractice',
        actionKey: 'actExitPractice',
        onAction: () => cancelPractice(),
      );
    }
    return null;
  }

  // --- Home "Finish Setup" Checklist Status ---
  bool get setupPermissionsDone => permMic && permLoc && permBluetooth && permNotifications;
  bool get setupFirstContactDone => contacts.isNotEmpty;
  bool get setupBadgeDone => (isBadgePaired && !simBadgeOffline) || skipBadgeSetup;
  bool get setupPracticeDone => hasCompletedPracticeDrill;
  bool get isChecklistComplete =>
      setupPermissionsDone && setupFirstContactDone && setupBadgeDone && setupPracticeDone;

  void dismissBadgeSetup() {
    skipBadgeSetup = true;
    unawaited(_persistState());
    notifyListeners();
  }

  // --- 1-Second SOS Press & Hold ---
  void startSosHold() {
    _holdTimer?.cancel();
    sosHoldProgress = 0.0;
    notifyListeners();

    const tickMs = 50;
    const totalMs = 1000;
    _holdTimer = Timer.periodic(const Duration(milliseconds: tickMs), (timer) {
      sosHoldProgress += (tickMs / totalMs);
      if (sosHoldProgress >= 1.0) {
        sosHoldProgress = 1.0;
        timer.cancel();
        notifyListeners();
        startCountdown();
      } else {
        notifyListeners();
      }
    });
  }

  void cancelSosHold() {
    _holdTimer?.cancel();
    sosHoldProgress = 0.0;
    notifyListeners();
  }

  // --- 15s Possible Distress Auto-Advance (D-02) ---
  void _startDetectCountdown() {
    _detectTimer?.cancel();
    detectCountdownSeconds = 15;
    _detectTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (detectCountdownSeconds > 1) {
        detectCountdownSeconds--;
        notifyListeners();
      } else {
        timer.cancel();
        // D-02: No reply -> alert trusted contacts only, labelled unconfirmed
        triggerUnconfirmedContactAlert();
      }
    });
  }

  // --- Real OS Permissions (F-02) ---
  Future<void> refreshPermissions() async {
    final fresh = await _permissionsService.checkAll();
    if (_disposed) return;
    permissionStatuses = fresh;
    simNotificationsDenied = fresh[SafePermissionKind.notifications] == SafePermissionStatus.permanentlyDenied;
    simLocationDenied = fresh[SafePermissionKind.location] == SafePermissionStatus.permanentlyDenied;
    simMicBlocked = fresh[SafePermissionKind.microphone] == SafePermissionStatus.permanentlyDenied;
    isBatteryOptimizationIgnored = await _guardBridge.isIgnoringBatteryOptimizations();
    if (_disposed) return;
    notifyListeners();
  }

  Future<SafePermissionStatus> requestPermissionStep(SafePermissionKind kind) async {
    final result = await _permissionsService.requestStep(kind);
    if (_disposed) return result;
    permissionStatuses[kind] = result;
    if (kind == SafePermissionKind.microphone) {
      simMicBlocked = result != SafePermissionStatus.granted;
    } else if (kind == SafePermissionKind.location) {
      simLocationDenied = result == SafePermissionStatus.permanentlyDenied;
      simLocationOff = result != SafePermissionStatus.granted;
    } else if (kind == SafePermissionKind.notifications) {
      simNotificationsDenied = result != SafePermissionStatus.granted;
    }
    notifyListeners();
    return result;
  }

  Future<void> allowAllPermissions() async {
    for (final kind in SafePermissionKind.values) {
      await requestPermissionStep(kind);
    }
  }

  Future<bool> openSystemAppSettings() => _permissionsService.openSystemSettings();

  Future<void> requestBatteryOptimizationExemption() async {
    await _guardBridge.requestIgnoreBatteryOptimizations();
    isBatteryOptimizationIgnored = await _guardBridge.isIgnoringBatteryOptimizations();
    notifyListeners();
  }

  // --- Opt-In AI Guard Mode Control (F-01, F-04, F-07, F-08, N-09, F-05) ---
  Future<bool> startGuardMode({String? serverRollbackModelId}) async {
    await refreshPermissions();
    if (_disposed) return false;
    if (!permMic) {
      guardState = GuardRuntimeState.off;
      guardStatusReason = statusOf(SafePermissionKind.microphone) == SafePermissionStatus.permanentlyDenied
          ? 'Microphone blocked in settings. Allow microphone to start Guard Mode.'
          : 'Microphone permission is required to listen on-device.';
      notifyListeners();
      return false;
    }

    try {
      final pkg = await _modelManager.loadFromAssets(serverRollbackModelId: serverRollbackModelId);
      if (pkg == null) {
        isModelSignatureVerified = false;
        loadedModelSummary = _modelManager.lastError ?? 'Model verification failed';
        guardState = GuardRuntimeState.error;
        guardStatusReason = loadedModelSummary;
        notifyListeners();
        return false;
      }

      isModelSignatureVerified = true;
      aiIsSmokeTestModel = pkg.manifest.isSmokeTest;
      aiVoteRequired = pkg.manifest.voteRequired;
      loadedModelSummary = '${pkg.manifest.modelId} · ${pkg.message}';

      TfliteModelRunner? runner;
      try {
        runner = await RealTfliteModelRunner.fromBytes(
          pkg.modelBytes,
          windowSamples: pkg.manifest.windowSamples,
          numClasses: pkg.manifest.labels.length,
          threads: 2,
        );
      } catch (e) {
        final isHostTestOrNonAndroid = kIsWeb ||
            Platform.environment.containsKey('FLUTTER_TEST') ||
            !Platform.isAndroid;
        if (isHostTestOrNonAndroid) {
          // Non-Android / unit-test host fallback without native libtensorflowlite C library
          runner = null;
        } else {
          guardState = GuardRuntimeState.error;
          loadedModelSummary = 'TFLite runtime error: $e';
          guardStatusReason = loadedModelSummary;
          notifyListeners();
          return false;
        }
      }

      _aiEngine?.dispose();
      _aiEngine = EdgeAiEngine(
        manifest: pkg.manifest,
        runner: runner,
        whisperGateway: _whisperGateway,
        onAsyncDetection: _handleEdgeDetectionEvent,
        onAsyncTelemetry: (votes, cooldownSec, whisperCount, whisperMs, transcript, error) {
          if (_disposed) return;
          aiPositiveVotes = votes;
          aiCooldownRemainingSeconds = cooldownSec;
          aiWhisperCount = whisperCount;
          aiLastWhisperMs = whisperMs;
          aiLastTranscript = transcript;
          aiLastError = error;
          notifyListeners();
        },
      );
      await _aiEngine!.initializeDetectors();
      aiWhisperActive = _aiEngine!.isWhisperActive;
      loadedModelSummary = aiWhisperActive
          ? '${pkg.manifest.modelId} + Whisper Hinglish Base · ${pkg.message}'
          : '${pkg.manifest.modelId} · ${pkg.message}';
    } catch (e) {
      guardState = GuardRuntimeState.error;
      guardStatusReason = 'Failed to initialize AI engine: $e';
      notifyListeners();
      return false;
    }

    if (_disposed) return false;

    final started = await _guardBridge.startForegroundGuard(
      getCurrentState: () => guardState,
      onPcmHop: (pcmBytes, silenced) {
        if (silenced || guardState == GuardRuntimeState.pausedForCall) return;
        final floats = EdgeAiEngine.pcm16BytesToFloat32(pcmBytes);
        final res = _aiEngine?.processHop(
          hopSamples: floats,
          motionDeltaG: _guardBridge.latestMotionDeltaG,
        );
        if (res != null) {
          liveWaveformBars = res.telemetry.waveformBars;
          liveRmsDb = res.telemetry.rmsDb;
          ambientNoiseFloorDb = res.telemetry.ambientNoiseFloorDb;
          aiGateThresholdDb = res.telemetry.gateThresholdDb;
          aiGateOpen = res.telemetry.vadWokeModel;
          aiInferenceCount = res.telemetry.inferenceCount;
          aiTotalHops = res.telemetry.totalHops;
          aiLastInferenceMs = res.telemetry.lastInferenceMs;
          aiLastScore = res.telemetry.lastDistressScore;
          aiPositiveVotes = res.telemetry.positiveVotes;
          aiVoteRequired = res.telemetry.voteRequired;
          aiLastPeak = res.telemetry.lastPeak;
          aiLastClassSummary = res.telemetry.lastClassSummary;
          aiLastTranscript = res.telemetry.lastTranscript;
          aiWhisperCount = res.telemetry.whisperInferenceCount;
          aiLastWhisperMs = res.telemetry.lastWhisperMs;
          aiIndependentVadActive = res.telemetry.independentVadActive;
          aiCooldownRemainingSeconds = res.telemetry.cooldownRemainingSeconds;
          aiLastError = res.telemetry.lastInferenceError;

          if (res.detection != null) {
            _handleEdgeDetectionEvent(res.detection!);
            return;
          }
          notifyListeners();
        }
      },
      onStateChange: (newState, reason) {
        guardState = newState;
        guardStatusReason = reason;
        isMonitoringPaused = newState == GuardRuntimeState.pausedForCall;
        if (newState == GuardRuntimeState.off || newState == GuardRuntimeState.notListeningWatchdog) {
          liveWaveformBars = const [12.0, 16.0, 12.0, 16.0, 12.0];
        }
        notifyListeners();
      },
    );

    if (_disposed) {
      await _guardBridge.stopForegroundGuard();
      return false;
    }
    if (started) {
      guardState = GuardRuntimeState.listening;
      isMonitoringPaused = false;
      guardStatusReason = 'Guard Mode listening on-device';
      unawaited(_persistState());
    }
    notifyListeners();
    return started;
  }

  Future<void> stopGuardMode() async {
    await _guardBridge.stopForegroundGuard();
    _aiEngine?.dispose();
    _aiEngine = null;
    guardState = GuardRuntimeState.off;
    isMonitoringPaused = false;
    guardStatusReason = 'Stopped by wearer';
    aiLastClassSummary = '';
    aiLastTranscript = '';
    aiWhisperCount = 0;
    aiLastWhisperMs = 0.0;
    aiWhisperActive = false;
    aiIndependentVadActive = false;
    aiCooldownRemainingSeconds = 0;
    aiLastPeak = 0.0;
    aiLastError = null;
    liveWaveformBars = const [12.0, 16.0, 12.0, 16.0, 12.0];
    unawaited(_persistState());
    notifyListeners();
  }

  void _handleEdgeDetectionEvent(EdgeDetectionEvent event) {
    if (_disposed) return;
    if (_currentScreen != AppScreen.detect &&
        _currentScreen != AppScreen.countdown &&
        _currentScreen != AppScreen.sos) {
      lastDetectionEvent = event;
      navigateTo(AppScreen.detect);
    }
  }

  Future<void> toggleGuardMode() async {
    if (guardState == GuardRuntimeState.listening || guardState == GuardRuntimeState.pausedForCall) {
      await stopGuardMode();
    } else {
      await startGuardMode();
    }
  }

  void triggerSimulatedDistress({bool withMotion = true}) {
    lastDetectionEvent = EdgeDetectionEvent(
      detectedAt: DateTime.now(),
      soundLabel: 'Scream / panic sound (Drill)',
      confidenceBand: withMotion ? DistressConfidenceBand.high : DistressConfidenceBand.medium,
      rawScore: withMotion ? 0.90 : 0.78,
      rmsDb: -18.5,
      hasMotionSpike: withMotion,
    );
    navigateTo(AppScreen.detect);
  }

  // --- Privacy Toggles & Versioned DPDP Consents (N-02 / N-04) ---
  void _appendConsentRecord(String type, bool granted) {
    consentLedger.add({
      'type': type,
      'version': privacyNoticeVersion,
      'granted': granted,
      'at': DateTime.now().toUtc().toIso8601String(),
    });
  }

  void setAdultBystanderConsent(bool accepted) {
    consentAdult18Plus = accepted;
    consentBystanderNoticeAccepted = accepted;
    _appendConsentRecord('age_18_plus_eligibility', accepted);
    _appendConsentRecord('bystander_audio_notice', accepted);
    unawaited(_persistState());
    notifyListeners();
  }

  void setPrivLocationSharing(bool val) {
    privLocationSharing = val;
    _appendConsentRecord('location_sharing', val);
    unawaited(_persistState());
    notifyListeners();
  }

  void setPrivSaveAudioClips(bool val) {
    privSaveAudioClips = val;
    _appendConsentRecord('ai_feedback_clip_share', val);
    unawaited(_persistState());
    notifyListeners();
  }

  void setPrivAskAgainIfNoReply(bool val) {
    privAskAgainIfNoReply = val;
    unawaited(_persistState());
    notifyListeners();
  }

  // --- Profile Update ---
  void updateProfile({String? name, String? city, String? pin}) {
    if (name != null && name.isNotEmpty) userName = name;
    if (city != null) userCity = city;
    if (pin != null && pin.isNotEmpty) safetyPin = pin;
    unawaited(_persistState());
    notifyListeners();
  }

  // --- Contacts ---
  void addContact(TrustedContact contact) {
    contacts.add(contact);
    unawaited(_persistState());
    notifyListeners();
  }

  void removeContact(String id) {
    contacts.removeWhere((c) => c.id == id);
    unawaited(_persistState());
    notifyListeners();
  }

  void setPrimaryContact(String id) {
    contacts = contacts.map((c) => c.copyWith(isPrimary: c.id == id)).toList();
    unawaited(_persistState());
    notifyListeners();
  }

  // --- Fault Injection & Fixes ---
  void toggleSimBadgeOffline() { simBadgeOffline = !simBadgeOffline; notifyListeners(); }
  void toggleSimMicBlocked() { simMicBlocked = !simMicBlocked; notifyListeners(); }
  void toggleSimLocationOff() { simLocationOff = !simLocationOff; notifyListeners(); }
  void toggleSimNoInternet() { simNoInternet = !simNoInternet; notifyListeners(); }

  Future<void> fixAiMonitoring() async {
    simMicBlocked = false;
    isMonitoringPaused = false;
    final st = await requestPermissionStep(SafePermissionKind.microphone);
    if (st == SafePermissionStatus.permanentlyDenied) {
      await openSystemAppSettings();
    } else if (st == SafePermissionStatus.granted) {
      await startGuardMode();
    }
    notifyListeners();
  }

  void fixBadge() {
    if (_bleBadgeService.pairedDevice != null) {
      reconnectBleBadge();
    } else {
      navigateTo(AppScreen.pair);
    }
  }

  void setBleIncludeAllNearby(bool value) {
    bleIncludeAllNearby = value;
    notifyListeners();
  }

  Future<List<DiscoveredBadgeDevice>> scanBleBadges({bool? includeAllNearby}) async {
    bleUiError = null;
    bleLastInfo = null;
    if (includeAllNearby != null) bleIncludeAllNearby = includeAllNearby;

    if (_bleBadgeService.gateway is FlutterBluePlusGateway &&
        statusOf(SafePermissionKind.bluetooth) != SafePermissionStatus.granted) {
      final perm = await requestPermissionStep(SafePermissionKind.bluetooth);
      if (perm != SafePermissionStatus.granted) {
        bleUiError = perm == SafePermissionStatus.permanentlyDenied
            ? 'Bluetooth / Nearby Devices permission is blocked. Open system Settings to allow.'
            : 'Allow Bluetooth & Nearby Devices permission to scan for your badge.';
        notifyListeners();
        return const [];
      }
    }

    final res = await _bleBadgeService.scan(includeAllDevices: bleIncludeAllNearby);
    if (_bleBadgeService.lastError != null) {
      bleUiError = _bleBadgeService.lastError;
    } else if (res.isEmpty) {
      bleLastInfo = bleIncludeAllNearby
          ? 'No BLE devices found nearby. Make sure Bluetooth & badge power are ON.'
          : 'No SafeSignal badge matched. Hold the badge button 3s or toggle "Show all BLE devices".';
    }
    notifyListeners();
    return res;
  }

  Future<bool> pairBleBadge(
    DiscoveredBadgeDevice device, {
    String? sharedSecret,
  }) async {
    bleUiError = null;
    bleLastInfo = null;
    final secret = sharedSecret ?? 'SS-BOND-${_uuid.v4().substring(0, 12)}';
    final ok = await _bleBadgeService.pairAndRegister(
      device: device,
      sharedSecret: secret,
      apiClient: _apiClient,
    );
    isBadgePaired = ok && _bleBadgeService.isBonded;
    simBadgeOffline = !ok;
    if (ok) {
      skipBadgeSetup = false;
      bleLastInfo = 'Paired & bonded with ${device.name}.';
    } else {
      bleUiError = _bleBadgeService.lastError ??
          'Could not pair with ${device.name}. Keep the badge close and accept the pairing popup.';
    }
    unawaited(_persistState());
    notifyListeners();
    return ok;
  }

  Future<bool> reconnectBleBadge() async {
    bleUiError = null;
    final ok = await _bleBadgeService.attemptReconnect();
    isBadgePaired = _bleBadgeService.isBonded;
    simBadgeOffline = !ok;
    if (!ok) {
      bleUiError = _bleBadgeService.lastError ?? 'Badge unreachable nearby. Hold badge button 3s and retry.';
    } else {
      bleLastInfo = 'Badge connected & encrypted bond active.';
    }
    notifyListeners();
    return ok;
  }

  Future<void> unpairBleBadge() async {
    await _bleBadgeService.unpair();
    isBadgePaired = false;
    simBadgeOffline = false;
    unawaited(_persistState());
    notifyListeners();
  }

  String get formattedContactDisplay {
    if (userPhone.trim().isNotEmpty) {
      return '$dialCode ${userPhone.trim()}';
    }
    if (userEmail.trim().isNotEmpty) {
      return userEmail.trim();
    }
    return 'Not verified';
  }

  String _formatE164Phone(String dial, String rawPhone) {
    final cleanedPhone = rawPhone.replaceAll(RegExp(r'[\s\-\(\)]'), '').trim();
    if (cleanedPhone.startsWith('+')) {
      return '+${cleanedPhone.replaceAll(RegExp(r'[^\d]'), '')}';
    }
    final cleanDial = dial.replaceAll(RegExp(r'[^\d]'), '').trim();
    final digits = cleanedPhone.replaceAll(RegExp(r'[^\d]'), '');
    final effectiveDial = cleanDial.isEmpty ? '91' : cleanDial;
    return '+$effectiveDial$digits';
  }

  void setAuthChannel(AuthChannel channel) {
    if (selectedAuthChannel == channel) return;
    selectedAuthChannel = channel;
    authErrorMessage = null;
    authInfoMessage = null;
    notifyListeners();
  }

  void clearAuthFeedback() {
    if (authErrorMessage == null && authInfoMessage == null) return;
    authErrorMessage = null;
    authInfoMessage = null;
    notifyListeners();
  }

  String? updateBackendBaseUrl(String rawUrl) {
    final trimmed = rawUrl.trim().replaceAll(RegExp(r'/+$'), '');
    final parsed = Uri.tryParse(trimmed);
    if (trimmed.isEmpty || parsed == null || !(parsed.scheme == 'http' || parsed.scheme == 'https') || parsed.host.isEmpty) {
      return 'Enter a valid server URL (e.g. http://192.168.1.10:8000)';
    }
    _apiClient.baseUrl = trimmed;
    unawaited(_persistState());
    notifyListeners();
    return null;
  }

  void _startResendCooldown([int seconds = 30]) {
    _resendCooldownTimer?.cancel();
    resendCooldownSeconds = seconds;
    notifyListeners();
    _resendCooldownTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (_disposed) {
        timer.cancel();
        return;
      }
      if (resendCooldownSeconds <= 1) {
        resendCooldownSeconds = 0;
        timer.cancel();
      } else {
        resendCooldownSeconds -= 1;
      }
      notifyListeners();
    });
  }

  Future<void> _handleAutoVerifiedAuth(AuthActionResult res) async {
    final ok = await _completeFirebaseAuthSession(res);
    if (ok && (_currentScreen == AppScreen.login || _currentScreen == AppScreen.otp)) {
      navigateTo(AppScreen.perms);
    }
  }

  Future<bool> _completeFirebaseAuthSession(AuthActionResult res) async {
    if (res.phoneNumber != null && res.phoneNumber!.trim().isNotEmpty) {
      final raw = res.phoneNumber!.trim();
      if (raw.startsWith('+91') && raw.length >= 13) {
        dialCode = '+91';
        userPhone = raw.substring(3);
      } else {
        userPhone = raw;
      }
    }
    if (res.email != null && res.email!.trim().isNotEmpty) {
      userEmail = res.email!.trim();
    }
    isAuthVerified = true;
    authErrorMessage = null;

    final idToken = res.idToken?.trim() ?? '';
    if (idToken.isNotEmpty && !simNoInternet && !simServerUnreachable) {
      try {
        final backendPhone = userPhone.trim().isNotEmpty ? _formatE164Phone(dialCode, userPhone) : null;
        await _apiClient.loginWithFirebase(
          idToken: idToken,
          phone: backendPhone,
        );
        _connectWearerSocketIfAuthed();
        await _refreshOutboxCache();
        await drainOfflineOutbox();
      } on ApiException catch (e) {
        if (!e.isNetworkError) {
          isAuthVerified = false;
          authErrorMessage = e.message;
          notifyListeners();
          return false;
        }
        // Physical device testing away from local LAN FastAPI server: keep verified Firebase session locally.
        authInfoMessage = 'Verified via Firebase (backend offline — local mode ready).';
      } catch (_) {}
    }

    unawaited(_persistState());
    notifyListeners();
    return true;
  }

  Future<AuthActionResult> submitPhoneOtpRequest({
    required String dial,
    required String rawPhone,
  }) async {
    authErrorMessage = null;
    authInfoMessage = null;

    final cleanDial = dial.trim().isEmpty ? '+91' : (dial.trim().startsWith('+') ? dial.trim() : '+${dial.trim()}');
    final digits = rawPhone.replaceAll(RegExp(r'[^\d]'), '');
    if (digits.length < 10 || digits.length > 15) {
      const err = 'Enter a valid 10-digit mobile number.';
      authErrorMessage = err;
      notifyListeners();
      return AuthActionResult.error(err, code: 'invalid-phone-format');
    }
    if (simNoInternet) {
      const err = 'No internet connection. Connect online or tap Continue offline.';
      authErrorMessage = err;
      notifyListeners();
      return AuthActionResult.error(err, code: 'offline');
    }

    dialCode = cleanDial;
    userPhone = rawPhone.trim();
    selectedAuthChannel = AuthChannel.phone;
    authBusy = true;
    notifyListeners();

    try {
      final e164 = _formatE164Phone(cleanDial, rawPhone);
      final res = await _authGateway.sendPhoneOtp(e164Phone: e164);
      if (res.autoVerified) {
        final ok = await _completeFirebaseAuthSession(res);
        if (!ok) {
          return AuthActionResult.error(authErrorMessage ?? 'Backend session sync failed.');
        }
        return res;
      }
      if (res.requiresVerification || res.success) {
        _startResendCooldown(30);
        authInfoMessage = '6-digit verification code sent to $e164.';
        return res;
      }
      authErrorMessage = res.errorMessage ?? 'Could not send OTP. Check Firebase setup.';
      return res;
    } finally {
      authBusy = false;
      notifyListeners();
    }
  }

  Future<bool> submitPhoneOtpVerification(String code) async {
    authErrorMessage = null;
    final digits = code.replaceAll(RegExp(r'\s+'), '').trim();
    if (digits.length != 6 || !RegExp(r'^\d{6}$').hasMatch(digits)) {
      authErrorMessage = 'Enter the exact 6-digit SMS code.';
      notifyListeners();
      return false;
    }
    if (simNoInternet) {
      authErrorMessage = 'No internet connection. Reconnect to verify OTP.';
      notifyListeners();
      return false;
    }

    authBusy = true;
    notifyListeners();
    try {
      final res = await _authGateway.verifyPhoneOtp(smsCode: digits);
      if (!res.success) {
        authErrorMessage = res.errorMessage ?? 'Invalid or expired 6-digit OTP.';
        return false;
      }
      return await _completeFirebaseAuthSession(res);
    } finally {
      authBusy = false;
      notifyListeners();
    }
  }

  Future<AuthActionResult> submitEmailAuthRequest({
    required String email,
    required String password,
  }) async {
    authErrorMessage = null;
    authInfoMessage = null;

    final cleanEmail = email.trim();
    final emailRegex = RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$');
    if (!emailRegex.hasMatch(cleanEmail)) {
      const err = 'Enter a valid email address (for example, name@example.com).';
      authErrorMessage = err;
      notifyListeners();
      return AuthActionResult.error(err, code: 'invalid-email');
    }
    if (password.length < 6) {
      const err = 'Password must be at least 6 characters.';
      authErrorMessage = err;
      notifyListeners();
      return AuthActionResult.error(err, code: 'weak-password');
    }
    if (simNoInternet) {
      const err = 'No internet connection. Connect online or tap Continue offline.';
      authErrorMessage = err;
      notifyListeners();
      return AuthActionResult.error(err, code: 'offline');
    }

    userEmail = cleanEmail;
    selectedAuthChannel = AuthChannel.email;
    authBusy = true;
    notifyListeners();

    try {
      final res = await _authGateway.startEmailVerification(
        email: cleanEmail,
        password: password,
      );
      if (res.autoVerified) {
        final ok = await _completeFirebaseAuthSession(res);
        if (!ok) {
          return AuthActionResult.error(authErrorMessage ?? 'Backend session sync failed.');
        }
        return res;
      }
      if (res.requiresVerification || res.success) {
        _startResendCooldown(30);
        authInfoMessage = 'Verification link sent to $cleanEmail. Open it, then tap I\'ve verified.';
        return res;
      }
      authErrorMessage = res.errorMessage ?? 'Could not send verification email.';
      return res;
    } finally {
      authBusy = false;
      notifyListeners();
    }
  }

  Future<bool> checkEmailVerificationStatus({bool silent = false}) async {
    if (simNoInternet) {
      if (!silent) {
        authErrorMessage = 'No internet connection. Reconnect and try again.';
        notifyListeners();
      }
      return false;
    }
    if (!silent) {
      authErrorMessage = null;
      authBusy = true;
      notifyListeners();
    }
    try {
      final res = await _authGateway.checkEmailVerifiedAndGetToken();
      if (!res.success) {
        if (!silent) {
          authErrorMessage = res.errorMessage ?? 'Email not verified yet.';
        }
        return false;
      }
      return await _completeFirebaseAuthSession(res);
    } finally {
      if (!silent) {
        authBusy = false;
        notifyListeners();
      }
    }
  }

  Future<bool> resendOtpOrEmail() async {
    if (resendCooldownSeconds > 0 || authBusy) return false;
    authErrorMessage = null;
    authInfoMessage = null;
    authBusy = true;
    notifyListeners();
    try {
      if (selectedAuthChannel == AuthChannel.phone) {
        final e164 = _formatE164Phone(dialCode, userPhone);
        final res = await _authGateway.sendPhoneOtp(e164Phone: e164, isResend: true);
        if (res.autoVerified) {
          return await _completeFirebaseAuthSession(res);
        }
        if (res.requiresVerification || res.success) {
          _startResendCooldown(30);
          authInfoMessage = 'New 6-digit OTP sent to $e164.';
          return true;
        }
        authErrorMessage = res.errorMessage ?? 'Failed to resend OTP.';
        return false;
      } else {
        final res = await _authGateway.resendVerificationEmail();
        if (res.success) {
          _startResendCooldown(30);
          authInfoMessage = 'Verification email resent to $userEmail.';
          return true;
        }
        authErrorMessage = res.errorMessage ?? 'Failed to resend verification email.';
        return false;
      }
    } finally {
      authBusy = false;
      notifyListeners();
    }
  }

  Future<bool> sendEmailPasswordReset(String email) async {
    authErrorMessage = null;
    authInfoMessage = null;
    final cleanEmail = email.trim();
    if (!RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(cleanEmail)) {
      authErrorMessage = 'Enter your registered email address first to reset password.';
      notifyListeners();
      return false;
    }
    authBusy = true;
    notifyListeners();
    try {
      final res = await _authGateway.sendPasswordResetEmail(email: cleanEmail);
      if (res.success) {
        authInfoMessage = 'Password reset link sent to $cleanEmail.';
        return true;
      }
      authErrorMessage = res.errorMessage ?? 'Could not send reset email.';
      return false;
    } finally {
      authBusy = false;
      notifyListeners();
    }
  }

  Future<void> requestOtpForPhone() async {
    await submitPhoneOtpRequest(dial: dialCode, rawPhone: userPhone);
  }

  Future<bool> verifyOtpCode(String code) async {
    return submitPhoneOtpVerification(code);
  }

  Future<void> onAppResumed() async {
    await refreshPermissions();
    await drainOfflineOutbox();
    if (_currentScreen == AppScreen.sos && _apiClient.hasSession) {
      _connectWearerSocketIfAuthed();
    }
  }

  Future<int> drainOfflineOutbox() async {
    final sent = await _outboxService.drainPending(
      forceOffline: simNoInternet || simCellularOnly || simServerUnreachable,
    );
    await _refreshOutboxCache();
    if (sent > 0) {
      activeAlertRouteLabel = 'Offline Queue Synced ($sent delivered)';
    }
    notifyListeners();
    return sent;
  }

  Future<void> _refreshOutboxCache() async {
    try {
      await _outboxService.init();
      pendingOutboxAlerts = await _outboxService.pendingRecords();
    } catch (_) {
      pendingOutboxAlerts = const [];
    }
    notifyListeners();
  }

  void _connectWearerSocketIfAuthed() {
    if (!_apiClient.hasSession || simNoInternet || simServerUnreachable) return;
    _apiClient.connectWearerSocket(
      onEvent: (evt) {
        if (_disposed) return;
        final type = evt['type']?.toString() ?? '';
        final data = evt['data'];
        if (data is! Map<String, dynamic>) return;
        final incId = evt['incident_id']?.toString() ?? data['incident_id']?.toString();
        if (activeIncidentId != null && incId != null && incId != activeIncidentId) return;

        if (type == 'staff.acknowledged') {
          final by = data['by']?.toString() ?? 'Campus Security Desk';
          guardAckStatus = 'Acknowledged by $by';
          for (final c in contacts) {
            if (c.isCampusSecurity) {
              contactDeliveryStatus[c.id] = 'Acknowledged ($by)';
            }
          }
          notifyListeners();
        } else if (type == 'staff.assigned') {
          final resp = data['responder']?.toString() ?? 'Patrol Officer';
          assignedResponderName = resp;
          notifyListeners();
        }
      },
    );
  }

  Future<void> fixLocation() async {
    simLocationOff = false;
    simLocationDenied = false;
    final st = await requestPermissionStep(SafePermissionKind.location);
    if (st == SafePermissionStatus.permanentlyDenied) {
      await openSystemAppSettings();
    }
    notifyListeners();
  }

  void togglePauseMonitoring() {
    toggleGuardMode();
  }

  // --- Practice & SOS Lifecycle ---
  void startPractice(bool fullSos) {
    isPracticeMode = true;
    if (fullSos) {
      startCountdown();
    } else {
      triggerSimulatedDistress();
    }
  }

  void cancelPractice() {
    isPracticeMode = false;
    switchTab(AppTab.home);
  }

  void startCountdown() {
    _detectTimer?.cancel();
    _countdownTimer?.cancel();
    if (_currentScreen == AppScreen.detect) {
      _pendingTriggerSource = 'ai_prompt_confirmed';
      _reportAiPromptReply('help');
    } else if (_pendingTriggerSource != 'badge_button') {
      _pendingTriggerSource = 'manual_sos';
    }
    lastIncidentUnconfirmed = false;
    countdownSeconds = 10;
    _currentScreen = AppScreen.countdown;
    notifyListeners();

    _countdownTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (countdownSeconds > 1) {
        countdownSeconds--;
        notifyListeners();
      } else {
        timer.cancel();
        triggerActiveSos();
      }
    });
  }

  void triggerBadgeSosCountdown() {
    _pendingTriggerSource = 'badge_button';
    startCountdown();
  }

  void cancelCountdown() {
    _countdownTimer?.cancel();
    _pendingTriggerSource = 'manual_sos';
    if (isPracticeMode) {
      hasCompletedPracticeDrill = true;
      navigateTo(AppScreen.practice);
    } else {
      switchTab(AppTab.home);
    }
    isPracticeMode = false;
    notifyListeners();
  }

  void triggerUnconfirmedContactAlert() {
    _countdownTimer?.cancel();
    _detectTimer?.cancel();
    lastIncidentUnconfirmed = true;
    activeSosSeconds = 0;
    guardAckStatus = '';
    assignedResponderName = '';
    _sosActiveTimer?.cancel();
    _currentScreen = AppScreen.sos;
    final offlineMode = simNoInternet || simCellularOnly || simServerUnreachable;
    activeAlertRouteLabel = isPracticeMode
        ? 'Practice mode (no real alerts sent)'
        : (offlineMode ? 'Offline SQLite Queue · Direct SMS fallback' : 'Live Gateway API (Unconfirmed)');
    contactDeliveryStatus = {
      for (final c in contacts)
        c.id: c.isCampusSecurity
            ? 'Not alerted (Unconfirmed · D-02)'
            : (offlineMode ? 'SMS composer queued (Unconfirmed · D-02)' : 'Queued via Gateway (Unconfirmed · D-02)'),
    };
    if (!isPracticeMode) {
      _reportAiPromptReply('none');
      _dispatchIncidentToGatewayOrOutbox(
        trigger: 'ai_prompt_no_reply',
        confirmation: 'unconfirmed_no_reply',
      );
    }
    _sosActiveTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      activeSosSeconds++;
      if (!isPracticeMode && activeIncidentId != null && activeSosSeconds % 5 == 0) {
        _sendLiveLocationPing();
      }
      notifyListeners();
    });
    notifyListeners();
  }

  void triggerActiveSos() {
    _countdownTimer?.cancel();
    _detectTimer?.cancel();
    final triggerSource = _pendingTriggerSource;
    _pendingTriggerSource = 'manual_sos';
    lastIncidentUnconfirmed = false;
    activeSosSeconds = 0;
    guardAckStatus = '';
    assignedResponderName = '';
    _sosActiveTimer?.cancel();
    _currentScreen = AppScreen.sos;

    if (isPracticeMode) {
      activeAlertRouteLabel = 'Practice mode (no real alerts sent)';
      contactDeliveryStatus = {
        for (final c in contacts) c.id: 'Practice simulated',
      };
      _sosActiveTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
        activeSosSeconds++;
        notifyListeners();
      });
      notifyListeners();
      return;
    }

    final offlineMode = simNoInternet || simCellularOnly || simServerUnreachable;
    activeAlertRouteLabel = offlineMode
        ? 'Offline SQLite Queue · Direct SMS fallback'
        : 'Dispatching via SafeSignal Gateway…';
    contactDeliveryStatus = {
      for (final c in contacts)
        c.id: offlineMode ? 'SMS fallback queued' : 'Sending to Gateway…',
    };

    _dispatchIncidentToGatewayOrOutbox(
      trigger: triggerSource,
      confirmation: 'confirmed_by_user',
    );

    _sosActiveTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      activeSosSeconds++;
      if (activeIncidentId != null && activeSosSeconds % 5 == 0) {
        _sendLiveLocationPing();
      }
      notifyListeners();
    });
    notifyListeners();
  }

  Future<void> _dispatchIncidentToGatewayOrOutbox({
    required String trigger,
    required String confirmation,
  }) async {
    final locState = await _locationService.captureAndEvaluate();
    if (_disposed) return;
    latestLocationState = locState;

    final clientId = _uuid.v4();
    activeClientIncidentId = clientId;
    activeIncidentId = null;
    activeTrackingToken = null;

    final payload = <String, dynamic>{
      'client_incident_id': clientId,
      'trigger': trigger,
      'confirmation': confirmation,
      'latitude': locState.currentFix.latitude,
      'longitude': locState.currentFix.longitude,
      'accuracy_m': locState.currentFix.accuracyMeters,
      'battery_level': _bleBadgeService.batteryPercentage,
      'site_id': 'site_campus_pune',
      if (locState.lastGoodOutdoorFix != null) ...{
        'last_good_outdoor_lat': locState.lastGoodOutdoorFix!.latitude,
        'last_good_outdoor_lng': locState.lastGoodOutdoorFix!.longitude,
        'last_good_outdoor_accuracy_m': locState.lastGoodOutdoorFix!.accuracyMeters,
        'last_good_outdoor_at': locState.lastGoodOutdoorFix!.capturedAtUtc.toIso8601String(),
      },
    };

    final forceOffline = simNoInternet || simCellularOnly || simServerUnreachable;
    final res = await _outboxService.persistAndDispatch(
      idempotencyKey: clientId,
      endpoint: '/v1/incidents',
      method: 'POST',
      payload: payload,
      forceOffline: forceOffline,
    );
    if (_disposed) return;

    await _refreshOutboxCache();
    activeAlertRouteLabel = res.routeUsedLabel;

    if (res.deliveredLive && res.response != null) {
      activeIncidentId = res.response!['id']?.toString();
      activeTrackingToken = res.response!['tracking_token']?.toString();
      final unconfirmed = confirmation == 'unconfirmed_no_reply';
      contactDeliveryStatus = {
        for (final c in contacts)
          c.id: (c.isCampusSecurity && unconfirmed)
              ? 'Not alerted (Unconfirmed · D-02)'
              : (unconfirmed ? 'Sent (Unconfirmed · D-02)' : 'Dispatched via Gateway'),
      };
      _connectWearerSocketIfAuthed();
    } else {
      final unconfirmed = confirmation == 'unconfirmed_no_reply';
      contactDeliveryStatus = {
        for (final c in contacts)
          c.id: (c.isCampusSecurity && unconfirmed)
              ? 'Not alerted (Unconfirmed · D-02)'
              : 'Queued offline + Direct SMS (${unconfirmed ? "Unconfirmed" : "Emergency"})',
      };
      await triggerManualSmsFallback(isUnconfirmed: unconfirmed);
    }
    unawaited(_persistState());
    notifyListeners();
  }

  Future<void> triggerManualSmsFallback({bool isUnconfirmed = false}) async {
    final loc = latestLocationState ?? await _locationService.captureAndEvaluate();
    latestLocationState = loc;
    final targets = contacts
        .where((c) => !(isUnconfirmed && c.isCampusSecurity))
        .map((c) => c.phone.trim())
        .where((p) => p.isNotEmpty)
        .join(',');
    final tag = isUnconfirmed ? '[SAFESIGNAL UNCONFIRMED]' : '[SAFESIGNAL EMERGENCY]';
    final mapsLink =
        'https://maps.google.com/?q=${loc.currentFix.latitude.toStringAsFixed(5)},${loc.currentFix.longitude.toStringAsFixed(5)}';
    final trackSuffix = (activeTrackingToken != null && activeTrackingToken!.isNotEmpty)
        ? ' Track: ${_apiClient.baseUrl}/v1/t/$activeTrackingToken'
        : '';
    final smsBody = '$tag $userName may need help! Location: ${loc.humanHint}. Maps: $mapsLink$trackSuffix';
    await _guardBridge.openSmsComposerFallback(phone: targets, body: smsBody);
  }

  Future<void> _sendLiveLocationPing() async {
    final incId = activeIncidentId;
    if (incId == null || simNoInternet || simServerUnreachable || simCellularOnly) return;
    try {
      final locState = await _locationService.captureAndEvaluate();
      if (_disposed) return;
      latestLocationState = locState;
      await _apiClient.sendLocationBatch(incId, locState);
    } catch (_) {
      // Non-fatal offline ping miss
    }
  }

  Future<void> _reportAiPromptReply(String reply) async {
    if (isPracticeMode || !_apiClient.hasSession || simNoInternet || simServerUnreachable) return;
    final evt = lastDetectionEvent;
    if (evt == null) return;
    final loc = latestLocationState ?? await _locationService.captureAndEvaluate();
    final replyMs = _lastPromptShownAtUtc != null
        ? DateTime.now().toUtc().difference(_lastPromptShownAtUtc!).inMilliseconds
        : 0;
    try {
      final res = await _apiClient.sendAiPromptEvent(
        payload: AiPromptEventPayload(
          timeIsoUtc: evt.detectedAt.toUtc().toIso8601String(),
          label: evt.soundLabel,
          confidence: evt.rawScore,
          latitude: loc.currentFix.latitude,
          longitude: loc.currentFix.longitude,
          accuracyMeters: loc.currentFix.accuracyMeters,
          deviceId: _bleBadgeService.registeredBackendDeviceId ?? 'dev_phone_local',
        ),
        modelVersion: _aiEngine?.manifest.modelVersion ?? '2.1.0-tflite',
        reply: reply,
        replyMs: replyMs,
      );
      activePromptEventId = res['id']?.toString();
    } catch (_) {
      // Metadata report non-blocking
    }
  }

  bool resolveSosWithPin(String enteredPin) {
    if (enteredPin == safetyPin || enteredPin == duressPin) {
      _sosActiveTimer?.cancel();
      _apiClient.disconnectWearerSocket();
      final mins = (activeSosSeconds ~/ 60).toString().padLeft(2, '0');
      final secs = (activeSosSeconds % 60).toString().padLeft(2, '0');
      lastSosDuration = '$mins:$secs';
      wasFalseAlarm = null;
      if (isPracticeMode) {
        hasCompletedPracticeDrill = true;
      } else if (activeIncidentId != null && _apiClient.hasSession && !simNoInternet && !simServerUnreachable) {
        final incId = activeIncidentId!;
        if (enteredPin == duressPin) {
          _apiClient.cancelIncident(incId, enteredPin).catchError((_) => const <String, dynamic>{});
        } else {
          _apiClient.resolveIncident(incId).catchError((_) => const <String, dynamic>{});
        }
      }
      if (!isPracticeMode) {
        activeIncidentId = null;
        activeClientIncidentId = null;
        activeTrackingToken = null;
      }
      unawaited(_persistState());
      _currentScreen = AppScreen.resolved;
      notifyListeners();
      return true;
    }
    return false;
  }

  void setFalseAlarmFeedback(bool isFalseAlarm) {
    wasFalseAlarm = isFalseAlarm;
    if (!isPracticeMode && activePromptEventId != null && _apiClient.hasSession) {
      _apiClient
          .sendAiFeedback(promptEventId: activePromptEventId!, falseAlarm: isFalseAlarm)
          .catchError((_) => const <String, dynamic>{});
    }
    notifyListeners();
  }

  void markSafeFromDetect() {
    _detectTimer?.cancel();
    _aiEngine?.resetCooldown();
    aiPositiveVotes = 0;
    aiCooldownRemainingSeconds = 0;
    if (isPracticeMode) {
      hasCompletedPracticeDrill = true;
      navigateTo(AppScreen.practice);
    } else {
      _reportAiPromptReply('safe');
      switchTab(AppTab.home);
    }
    isPracticeMode = false;
    notifyListeners();
  }

  void completeOnboarding() {
    isOnboarded = true;
    unawaited(_persistState());
    switchTab(AppTab.home);
  }

  void setHistoryFilter(ActivityType type) {
    historyFilter = type;
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _hydrateTimeoutTimer?.cancel();
    _resendCooldownTimer?.cancel();
    _countdownTimer?.cancel();
    _detectTimer?.cancel();
    _sosActiveTimer?.cancel();
    _holdTimer?.cancel();
    _aiEngine?.dispose();
    _guardBridge.dispose();
    _bleBadgeService.dispose();
    _apiClient.dispose();
    super.dispose();
  }
}
