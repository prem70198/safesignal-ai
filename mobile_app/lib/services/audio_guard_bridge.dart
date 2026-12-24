import 'dart:async';
import 'dart:io' show Platform;
import 'dart:math' as math;
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:sensors_plus/sensors_plus.dart';

enum GuardRuntimeState {
  off,
  listening,
  pausedForCall,
  notListeningWatchdog,
  error,
}

/// Platform bridge connecting Flutter to `AudioGuardForegroundService` (`F-04`, `F-07`)
/// plus `sensors_plus` motion tracking (`F-05`) and safe SMS composer fallback (`N-05`).
class AudioGuardBridge {
  static const MethodChannel _method = MethodChannel('com.safesignal.app/audio_guard');
  static const EventChannel _events = EventChannel('com.safesignal.app/audio_frames');

  final Duration watchdogTimeout;
  Timer? _watchdogTimer;
  DateTime? _lastValidFrameAt;

  StreamSubscription<dynamic>? _audioSub;
  StreamSubscription<UserAccelerometerEvent>? _accelSub;
  double _latestMotionDeltaG = 0.0;

  bool get _isAndroid {
    if (kIsWeb) return false;
    try {
      return Platform.isAndroid;
    } catch (_) {
      return false;
    }
  }

  double get latestMotionDeltaG => _latestMotionDeltaG;
  DateTime? get lastValidFrameAt => _lastValidFrameAt;

  Future<bool> startForegroundGuard({
    required void Function(Uint8List pcmBytes, bool silenced) onPcmHop,
    required void Function(GuardRuntimeState state, String reason) onStateChange,
    required GuardRuntimeState Function() getCurrentState,
  }) async {
    _startAccelListener();
    _lastValidFrameAt = DateTime.now().toUtc();
    _startWatchdog(
      getCurrentState: getCurrentState,
      onTimeout: () {
        onStateChange(GuardRuntimeState.notListeningWatchdog, 'watchdog_5s_silence_timeout');
      },
    );

    if (!_isAndroid) {
      onStateChange(GuardRuntimeState.listening, 'non_android_session_active');
      return true;
    }

    try {
      await _audioSub?.cancel();
      _audioSub = _events.receiveBroadcastStream().listen((dynamic event) {
        if (event is! Map) return;
        final type = event['type']?.toString();
        if (type == 'pcm') {
          final samples = event['samples'];
          final silenced = event['silenced'] == true;
          if (!silenced) {
            _lastValidFrameAt = DateTime.now().toUtc();
          }
          if (samples is Uint8List) {
            onPcmHop(samples, silenced);
          }
        } else if (type == 'state') {
          final stateStr = event['state']?.toString() ?? 'off';
          final reason = event['reason']?.toString() ?? '';
          switch (stateStr) {
            case 'listening':
              _lastValidFrameAt = DateTime.now().toUtc();
              onStateChange(GuardRuntimeState.listening, reason);
              break;
            case 'paused_for_call':
              onStateChange(GuardRuntimeState.pausedForCall, reason);
              break;
            case 'error':
              onStateChange(GuardRuntimeState.error, reason);
              break;
            default:
              _watchdogTimer?.cancel();
              onStateChange(GuardRuntimeState.off, reason);
              break;
          }
        }
      });

      final started = await _method.invokeMethod<bool>('startGuard') ?? false;
      return started;
    } on MissingPluginException {
      return false;
    }
  }

  Future<void> stopForegroundGuard() async {
    _watchdogTimer?.cancel();
    await _audioSub?.cancel();
    _audioSub = null;
    await _accelSub?.cancel();
    _accelSub = null;

    if (_isAndroid) {
      try {
        await _method.invokeMethod<bool>('stopGuard');
      } on MissingPluginException {
        // Safe no-op in tests
      }
    }
  }

  Future<bool> isIgnoringBatteryOptimizations() async {
    if (!_isAndroid) return true;
    try {
      return await _method.invokeMethod<bool>('isIgnoringBatteryOptimizations') ?? false;
    } on MissingPluginException {
      return false;
    }
  }

  Future<void> requestIgnoreBatteryOptimizations() async {
    if (!_isAndroid) return;
    try {
      await _method.invokeMethod<bool>('requestIgnoreBatteryOptimizations');
    } on MissingPluginException {
      // Safe no-op on non-Android platforms or unit tests
    }
  }

  Future<void> openSmsComposerFallback({required String phone, required String body}) async {
    if (!_isAndroid) return;
    try {
      await _method.invokeMethod<bool>('openSmsComposerFallback', {'phone': phone, 'body': body});
    } on MissingPluginException {
      // Safe no-op on non-Android platforms or unit tests
    }
  }

  Future<void> scheduleOutboxSync() async {
    if (!_isAndroid) return;
    try {
      await _method.invokeMethod<bool>('scheduleOutboxSync');
    } on MissingPluginException {
      // Safe no-op on non-Android platforms or unit tests
    }
  }

  void _startAccelListener() {
    if (kIsWeb) return;
    bool isMobile = false;
    try {
      isMobile = Platform.isAndroid || Platform.isIOS;
    } catch (_) {
      isMobile = false;
    }
    if (!isMobile) return;
    try {
      _accelSub?.cancel();
      _accelSub = userAccelerometerEventStream().listen(
        (evt) {
          final magMs2 = math.sqrt(evt.x * evt.x + evt.y * evt.y + evt.z * evt.z);
          final g = magMs2 / 9.80665;
          // Keep decaying recent peak so 500ms audio hop sees sudden jolts
          _latestMotionDeltaG = math.max(g, _latestMotionDeltaG * 0.7);
        },
        onError: (_) {},
      );
    } on MissingPluginException {
      // Safe no-op in unit tests
    }
  }

  AudioGuardBridge({this.watchdogTimeout = const Duration(seconds: 5)});

  /// Exposed for unit testing watchdog timeout behavior (`F-04`).
  void checkWatchdogTick({
    required GuardRuntimeState currentState,
    required DateTime nowUtc,
    required VoidCallback onTimeout,
  }) {
    if (currentState != GuardRuntimeState.listening) return;
    if (_lastValidFrameAt == null) return;
    if (nowUtc.difference(_lastValidFrameAt!) >= watchdogTimeout) {
      onTimeout();
    }
  }

  void _startWatchdog({
    required GuardRuntimeState Function() getCurrentState,
    required VoidCallback onTimeout,
  }) {
    _watchdogTimer?.cancel();
    _watchdogTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      checkWatchdogTick(
        currentState: getCurrentState(),
        nowUtc: DateTime.now().toUtc(),
        onTimeout: onTimeout,
      );
    });
  }

  void dispose() {
    _watchdogTimer?.cancel();
    _audioSub?.cancel();
    _accelSub?.cancel();
  }
}
