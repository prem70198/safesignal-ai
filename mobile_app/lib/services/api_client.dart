import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:http/http.dart' as http;
import 'package:uuid/uuid.dart';
import 'package:web_socket_channel/web_socket_channel.dart';
import '../core/models/ai_prompt_event_payload.dart';
import 'location_service.dart';

typedef WebSocketChannelFactory = WebSocketChannel Function(Uri uri);

class ApiException implements Exception {
  final int statusCode;
  final String code;
  final String message;
  final bool isNetworkError;

  const ApiException({
    required this.statusCode,
    required this.code,
    required this.message,
    this.isNetworkError = false,
  });

  bool get isRetryable => isNetworkError || statusCode == 0 || statusCode >= 500 || statusCode == 429;

  @override
  String toString() => 'ApiException($statusCode/$code: $message)';
}

/// Centralized REST + WebSocket client for SafeSignal FastAPI gateway (`F-10`).
/// Injects `X-Request-ID`, auto-refreshes expired JWT tokens once on HTTP 401,
/// and enforces strict `Idempotency-Key` transmission on emergency creation.
class SafeSignalApiClient {
  String baseUrl;
  String? accessToken;
  String? refreshToken;
  String? userId;
  String? lastEventId;

  final http.Client _http;
  final WebSocketChannelFactory _wsFactory;
  final Uuid _uuid = const Uuid();
  final Duration requestTimeout;

  WebSocketChannel? _wsChannel;
  StreamSubscription<dynamic>? _wsSub;
  Timer? _wsReconnectTimer;
  void Function()? onTokensUpdated;
  void Function(Map<String, dynamic> event)? _activeWsListener;
  bool _disposed = false;
  Future<bool>? _inFlightRefresh;

  SafeSignalApiClient({
    this.baseUrl = 'http://10.0.2.2:8000',
    http.Client? httpClient,
    WebSocketChannelFactory? wsFactory,
    this.requestTimeout = const Duration(seconds: 8),
  })  : _http = httpClient ?? http.Client(),
        _wsFactory = wsFactory ?? WebSocketChannel.connect;

  bool get hasSession => accessToken != null && accessToken!.isNotEmpty;

  void setSessionTokens({
    required String accessToken,
    String? refreshToken,
    String? userId,
  }) {
    this.accessToken = accessToken;
    if (refreshToken != null) this.refreshToken = refreshToken;
    if (userId != null) this.userId = userId;
    onTokensUpdated?.call();
  }

  void clearSession() {
    accessToken = null;
    refreshToken = null;
    userId = null;
    lastEventId = null;
    disconnectWearerSocket();
    onTokensUpdated?.call();
  }

  Uri _uri(String path, [Map<String, String>? query]) {
    final cleanBase = baseUrl.endsWith('/') ? baseUrl.substring(0, baseUrl.length - 1) : baseUrl;
    final cleanPath = path.startsWith('/') ? path : '/$path';
    return Uri.parse('$cleanBase$cleanPath').replace(queryParameters: query);
  }

  Uri _wsUri(String path, [Map<String, String>? query]) {
    final httpUri = _uri(path, query);
    final wsScheme = httpUri.scheme == 'https' ? 'wss' : 'ws';
    return httpUri.replace(scheme: wsScheme);
  }

  Map<String, String> _buildHeaders({
    String? idempotencyKey,
    bool includeAuth = true,
  }) {
    final headers = <String, String>{
      'Content-Type': 'application/json',
      'Accept': 'application/json',
      'X-Request-ID': 'req_${_uuid.v4()}',
    };
    if (idempotencyKey != null && idempotencyKey.isNotEmpty) {
      headers['Idempotency-Key'] = idempotencyKey;
    }
    if (includeAuth && accessToken != null && accessToken!.isNotEmpty) {
      headers['Authorization'] = 'Bearer $accessToken';
    }
    return headers;
  }

  Future<Map<String, dynamic>> _requestJson({
    required String method,
    required String path,
    Map<String, dynamic>? body,
    String? idempotencyKey,
    bool allowRefresh = true,
    bool includeAuth = true,
  }) async {
    http.Response resp;
    try {
      resp = await _dispatchHttp(
        method: method,
        uri: _uri(path),
        headers: _buildHeaders(idempotencyKey: idempotencyKey, includeAuth: includeAuth),
        encodedBody: body != null ? jsonEncode(body) : null,
      ).timeout(requestTimeout);
    } on TimeoutException {
      throw const ApiException(
        statusCode: 0,
        code: 'NETWORK_TIMEOUT',
        message: 'Server request timed out',
        isNetworkError: true,
      );
    } on SocketException catch (e) {
      throw ApiException(
        statusCode: 0,
        code: 'NETWORK_UNREACHABLE',
        message: 'No network connection: ${e.message}',
        isNetworkError: true,
      );
    } on http.ClientException catch (e) {
      throw ApiException(
        statusCode: 0,
        code: 'CLIENT_NETWORK_ERROR',
        message: e.message,
        isNetworkError: true,
      );
    }

    if (resp.statusCode == 401 && allowRefresh && includeAuth && refreshToken != null && refreshToken!.isNotEmpty) {
      final refreshed = await _refreshAccessToken();
      if (refreshed) {
        return _requestJson(
          method: method,
          path: path,
          body: body,
          idempotencyKey: idempotencyKey,
          allowRefresh: false,
          includeAuth: true,
        );
      }
    }

    Map<String, dynamic> decoded = const {};
    if (resp.body.isNotEmpty) {
      final raw = jsonDecode(resp.body);
      if (raw is Map<String, dynamic>) {
        decoded = raw;
      } else {
        decoded = {'data': raw};
      }
    }

    if (resp.statusCode < 200 || resp.statusCode >= 300) {
      throw ApiException(
        statusCode: resp.statusCode,
        code: decoded['code']?.toString() ?? 'HTTP_${resp.statusCode}',
        message: decoded['detail']?.toString() ?? decoded['title']?.toString() ?? 'HTTP ${resp.statusCode}',
      );
    }
    return decoded;
  }

  Future<http.Response> _dispatchHttp({
    required String method,
    required Uri uri,
    required Map<String, String> headers,
    String? encodedBody,
  }) {
    switch (method.toUpperCase()) {
      case 'GET':
        return _http.get(uri, headers: headers);
      case 'DELETE':
        return _http.delete(uri, headers: headers, body: encodedBody);
      case 'PUT':
        return _http.put(uri, headers: headers, body: encodedBody);
      case 'POST':
      default:
        return _http.post(uri, headers: headers, body: encodedBody);
    }
  }

  Future<bool> _refreshAccessToken() {
    if (_inFlightRefresh != null) return _inFlightRefresh!;
    _inFlightRefresh = () async {
      try {
        final res = await _requestJson(
          method: 'POST',
          path: '/v1/auth/refresh',
          body: {'refresh_token': refreshToken},
          allowRefresh: false,
          includeAuth: false,
        );
        final nextAccess = res['access_token']?.toString();
        final nextRefresh = res['refresh_token']?.toString();
        if (nextAccess != null && nextAccess.isNotEmpty) {
          accessToken = nextAccess;
          if (nextRefresh != null && nextRefresh.isNotEmpty) {
            refreshToken = nextRefresh;
          }
          onTokensUpdated?.call();
          return true;
        }
        return false;
      } catch (_) {
        return false;
      } finally {
        _inFlightRefresh = null;
      }
    }();
    return _inFlightRefresh!;
  }

  Future<Map<String, dynamic>> sendRawJson({
    required String endpoint,
    required String method,
    required Map<String, dynamic> body,
    String? idempotencyKey,
  }) {
    return _requestJson(
      method: method,
      path: endpoint,
      body: body,
      idempotencyKey: idempotencyKey,
    );
  }

  // --- Auth Endpoints ---
  Future<Map<String, dynamic>> requestOtp(String phone) {
    return _requestJson(
      method: 'POST',
      path: '/v1/auth/otp/request',
      body: {'phone': phone},
      includeAuth: false,
    );
  }

  Future<Map<String, dynamic>> verifyOtp(String phone, String code) async {
    final res = await _requestJson(
      method: 'POST',
      path: '/v1/auth/otp/verify',
      body: {'phone': phone, 'code': code},
      includeAuth: false,
    );
    final acc = res['access_token']?.toString();
    final ref = res['refresh_token']?.toString();
    final usr = res['user'];
    if (acc != null) {
      setSessionTokens(
        accessToken: acc,
        refreshToken: ref,
        userId: usr is Map ? usr['id']?.toString() : null,
      );
    }
    return res;
  }

  Future<Map<String, dynamic>> loginWithFirebase({
    required String idToken,
    String? phone,
    String? name,
  }) async {
    final res = await _requestJson(
      method: 'POST',
      path: '/v1/auth/firebase',
      body: {
        'id_token': idToken,
        if (phone != null && phone.isNotEmpty) 'phone': phone,
        if (name != null && name.isNotEmpty) 'name': name,
      },
      includeAuth: false,
    );
    final acc = res['access_token']?.toString();
    final ref = res['refresh_token']?.toString();
    final usr = res['user'];
    if (acc != null) {
      setSessionTokens(
        accessToken: acc,
        refreshToken: ref,
        userId: usr is Map ? usr['id']?.toString() : null,
      );
    }
    return res;
  }

  // --- Incident & Location Endpoints (F-10, N-07) ---
  Future<Map<String, dynamic>> createIncident({
    required String idempotencyKey,
    required String trigger,
    required String confirmation,
    required EvaluatedLocationState locationState,
    int batteryLevel = 85,
    String siteId = 'site_campus_pune',
  }) {
    final body = {
      'client_incident_id': idempotencyKey,
      'trigger': trigger,
      'confirmation': confirmation,
      'latitude': locationState.currentFix.latitude,
      'longitude': locationState.currentFix.longitude,
      'accuracy_m': locationState.currentFix.accuracyMeters,
      'battery_level': batteryLevel,
      'site_id': siteId,
      if (locationState.lastGoodOutdoorFix != null) ...{
        'last_good_outdoor_lat': locationState.lastGoodOutdoorFix!.latitude,
        'last_good_outdoor_lng': locationState.lastGoodOutdoorFix!.longitude,
        'last_good_outdoor_accuracy_m': locationState.lastGoodOutdoorFix!.accuracyMeters,
        'last_good_outdoor_at': locationState.lastGoodOutdoorFix!.capturedAtUtc.toIso8601String(),
      },
    };
    return _requestJson(
      method: 'POST',
      path: '/v1/incidents',
      body: body,
      idempotencyKey: idempotencyKey,
    );
  }

  Future<Map<String, dynamic>> sendLocationBatch(
    String incidentId,
    EvaluatedLocationState locationState,
  ) {
    return _requestJson(
      method: 'POST',
      path: '/v1/incidents/$incidentId/locations',
      body: {
        'locations': [locationState.toIncidentLocationPayload()],
      },
    );
  }

  Future<Map<String, dynamic>> escalateIncident(String incidentId) {
    return _requestJson(method: 'POST', path: '/v1/incidents/$incidentId/escalate');
  }

  Future<Map<String, dynamic>> cancelIncident(String incidentId, String pin, {String? reason}) {
    return _requestJson(
      method: 'POST',
      path: '/v1/incidents/$incidentId/cancel',
      body: {
        'pin': pin,
        'reason': ?reason,
      },
    );
  }

  Future<Map<String, dynamic>> resolveIncident(String incidentId, {String? notes}) {
    return _requestJson(
      method: 'POST',
      path: '/v1/incidents/$incidentId/resolve',
      body: {
        'notes': ?notes,
      },
    );
  }

  Future<Map<String, dynamic>> deleteMyAccount() {
    return _requestJson(method: 'DELETE', path: '/v1/me');
  }

  // --- AI Metadata-Only Events (F-09 / F-10) ---
  Future<Map<String, dynamic>> sendAiPromptEvent({
    required AiPromptEventPayload payload,
    required String modelVersion,
    required String reply, // 'safe' | 'help' | 'none'
    required int replyMs,
  }) {
    // Validate < 2 KB metadata-only size invariant before transmitting
    payload.toCompactJsonString();
    return _requestJson(
      method: 'POST',
      path: '/v1/ai/prompt-events',
      body: {
        'device_id': payload.deviceId,
        'model_version': modelVersion,
        'trigger_signal': payload.label,
        'shown_at': payload.timeIsoUtc,
        'reply': reply,
        'reply_ms': replyMs,
        'confidence': payload.confidence,
        if (payload.latitude != null && payload.longitude != null)
          'location': payload.toJson()['location'],
      },
    );
  }

  Future<Map<String, dynamic>> sendAiFeedback({
    required String promptEventId,
    required bool falseAlarm,
    String? notes,
  }) {
    return _requestJson(
      method: 'POST',
      path: '/v1/ai/feedback',
      body: {
        'prompt_event_id': promptEventId,
        'false_alarm': falseAlarm,
        'notes': ?notes,
      },
    );
  }

  // --- Devices / BLE Registration (F-12) ---
  Future<Map<String, dynamic>> registerDevice({
    required String serialNumber,
    required String secretCode,
    String fwVersion = '1.0.0',
    String modelVersion = '2.1.0-tflite',
    String? bleAddress,
    String? serviceUuid,
    bool bonded = true,
  }) {
    return _requestJson(
      method: 'POST',
      path: '/v1/devices',
      body: {
        'serial_number': serialNumber,
        'secret_code': secretCode,
        'fw_version': fwVersion,
        'model_version': modelVersion,
        'ble_address': ?bleAddress,
        'service_uuid': ?serviceUuid,
        'bonded': bonded,
      },
    );
  }

  Future<Map<String, dynamic>> sendDeviceHeartbeat({
    required String deviceId,
    required int batteryPercentage,
  }) {
    return _requestJson(
      method: 'POST',
      path: '/v1/devices/$deviceId/heartbeat',
      body: {'battery_percentage': batteryPercentage},
    );
  }

  // --- Wearer WebSocket (/ws/me) for live guard acknowledgments (F-10) ---
  void connectWearerSocket({
    required void Function(Map<String, dynamic> event) onEvent,
    bool enableAutoReconnect = true,
  }) {
    if (_disposed) return;
    _activeWsListener = onEvent;
    disconnectWearerSocket(keepListener: true);

    final query = <String, String>{};
    if (accessToken != null && accessToken!.isNotEmpty) {
      query['token'] = accessToken!;
    }
    if (lastEventId != null && lastEventId!.isNotEmpty) {
      query['last_event_id'] = lastEventId!;
    }

    try {
      final channel = _wsFactory(_wsUri('/ws/me', query));
      _wsChannel = channel;
      _wsSub = channel.stream.listen(
        (raw) {
          if (raw is! String) return;
          try {
            final parsed = jsonDecode(raw);
            if (parsed is Map<String, dynamic>) {
              final evtId = parsed['id']?.toString();
              if (evtId != null && evtId.isNotEmpty) {
                lastEventId = evtId;
              }
              _activeWsListener?.call(parsed);
            }
          } catch (_) {
            // Ignore malformed socket frames cleanly
          }
        },
        onError: (_) {
          if (enableAutoReconnect && !_disposed) _scheduleWsReconnect();
        },
        onDone: () {
          if (enableAutoReconnect && !_disposed) _scheduleWsReconnect();
        },
      );
    } catch (_) {
      if (enableAutoReconnect && !_disposed) _scheduleWsReconnect();
    }
  }

  void _scheduleWsReconnect() {
    _wsReconnectTimer?.cancel();
    if (_disposed || _activeWsListener == null) return;
    _wsReconnectTimer = Timer(const Duration(seconds: 3), () {
      if (!_disposed && _activeWsListener != null) {
        connectWearerSocket(onEvent: _activeWsListener!, enableAutoReconnect: true);
      }
    });
  }

  void disconnectWearerSocket({bool keepListener = false}) {
    _wsReconnectTimer?.cancel();
    _wsReconnectTimer = null;
    if (!keepListener) {
      _activeWsListener = null;
    }
    _wsSub?.cancel();
    _wsSub = null;
    _wsChannel?.sink.close();
    _wsChannel = null;
  }

  void dispose() {
    _disposed = true;
    disconnectWearerSocket();
    _http.close();
  }
}
