import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:sqflite/sqflite.dart';
import 'api_client.dart';

class OutboxRecord {
  final String idempotencyKey;
  final String endpoint;
  final String method;
  final Map<String, dynamic> payload;
  final String status; // 'pending' | 'sent' | 'failed'
  final int retryCount;
  final String createdAtIso;
  final String? sentAtIso;
  final String? serverIncidentId;
  final String? lastError;

  const OutboxRecord({
    required this.idempotencyKey,
    required this.endpoint,
    required this.method,
    required this.payload,
    required this.status,
    required this.retryCount,
    required this.createdAtIso,
    this.sentAtIso,
    this.serverIncidentId,
    this.lastError,
  });

  OutboxRecord copyWith({
    String? status,
    int? retryCount,
    String? sentAtIso,
    String? serverIncidentId,
    String? lastError,
  }) {
    return OutboxRecord(
      idempotencyKey: idempotencyKey,
      endpoint: endpoint,
      method: method,
      payload: payload,
      status: status ?? this.status,
      retryCount: retryCount ?? this.retryCount,
      createdAtIso: createdAtIso,
      sentAtIso: sentAtIso ?? this.sentAtIso,
      serverIncidentId: serverIncidentId ?? this.serverIncidentId,
      lastError: lastError ?? this.lastError,
    );
  }

  Map<String, dynamic> toRowMap() => {
        'idempotency_key': idempotencyKey,
        'endpoint': endpoint,
        'method': method,
        'payload_json': jsonEncode(payload),
        'status': status,
        'retry_count': retryCount,
        'created_at': createdAtIso,
        'sent_at': sentAtIso,
        'server_incident_id': serverIncidentId,
        'last_error': lastError,
      };

  factory OutboxRecord.fromRowMap(Map<String, dynamic> row) {
    final rawPayload = row['payload_json']?.toString() ?? '{}';
    final decoded = jsonDecode(rawPayload);
    return OutboxRecord(
      idempotencyKey: row['idempotency_key']?.toString() ?? '',
      endpoint: row['endpoint']?.toString() ?? '/v1/incidents',
      method: row['method']?.toString() ?? 'POST',
      payload: decoded is Map<String, dynamic> ? decoded : const {},
      status: row['status']?.toString() ?? 'pending',
      retryCount: (row['retry_count'] as num?)?.toInt() ?? 0,
      createdAtIso: row['created_at']?.toString() ?? '',
      sentAtIso: row['sent_at']?.toString(),
      serverIncidentId: row['server_incident_id']?.toString(),
      lastError: row['last_error']?.toString(),
    );
  }
}

abstract class OutboxStore {
  Future<void> init();
  Future<void> saveWorkerConfig({required String baseUrl, String? accessToken});
  Future<void> upsertPending(OutboxRecord record);
  Future<List<OutboxRecord>> getPending();
  Future<List<OutboxRecord>> getAll();
  Future<OutboxRecord?> getByKey(String idempotencyKey);
  Future<void> markSent(String idempotencyKey, String sentAtIso, {String? serverIncidentId});
  Future<void> markRetryError(String idempotencyKey, String error);
  Future<void> close();
}

/// Production SQLite local database store (`F-11`) shared with native `OfflineOutboxWorker.kt`.
class SqfliteOutboxStore implements OutboxStore {
  Database? _db;

  bool get _isMobilePlatform {
    if (kIsWeb) return false;
    try {
      return Platform.isAndroid || Platform.isIOS;
    } catch (_) {
      return false;
    }
  }

  Future<Database> _open() async {
    if (_db != null) return _db!;
    final dbDir = await getDatabasesPath();
    final sep = Platform.pathSeparator;
    final cleanDir = dbDir.endsWith(sep) ? dbDir.substring(0, dbDir.length - 1) : dbDir;
    final dbPath = '$cleanDir${sep}safesignal_outbox.db';
    _db = await openDatabase(
      dbPath,
      version: 1,
      onCreate: (db, version) async {
        await db.execute('''
          CREATE TABLE IF NOT EXISTS outbox_alerts (
            idempotency_key TEXT PRIMARY KEY,
            endpoint TEXT NOT NULL,
            method TEXT NOT NULL,
            payload_json TEXT NOT NULL,
            status TEXT NOT NULL,
            retry_count INTEGER NOT NULL DEFAULT 0,
            created_at TEXT NOT NULL,
            sent_at TEXT,
            server_incident_id TEXT,
            last_error TEXT
          )
        ''');
        await db.execute('''
          CREATE TABLE IF NOT EXISTS outbox_config (
            key TEXT PRIMARY KEY,
            value TEXT
          )
        ''');
      },
    );
    return _db!;
  }

  @override
  Future<void> init() async {
    if (!_isMobilePlatform) return;
    await _open();
  }

  @override
  Future<void> saveWorkerConfig({required String baseUrl, String? accessToken}) async {
    if (!_isMobilePlatform) return;
    final db = await _open();
    await db.insert(
      'outbox_config',
      {'key': 'base_url', 'value': baseUrl},
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
    if (accessToken != null && accessToken.isNotEmpty) {
      await db.insert(
        'outbox_config',
        {'key': 'access_token', 'value': accessToken},
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
    }
  }

  @override
  Future<void> upsertPending(OutboxRecord record) async {
    if (!_isMobilePlatform) return;
    final db = await _open();
    await db.insert('outbox_alerts', record.toRowMap(), conflictAlgorithm: ConflictAlgorithm.ignore);
  }

  @override
  Future<List<OutboxRecord>> getPending() async {
    if (!_isMobilePlatform) return const [];
    final db = await _open();
    final rows = await db.query(
      'outbox_alerts',
      where: 'status = ?',
      whereArgs: ['pending'],
      orderBy: 'created_at ASC',
    );
    return rows.map(OutboxRecord.fromRowMap).toList();
  }

  @override
  Future<List<OutboxRecord>> getAll() async {
    if (!_isMobilePlatform) return const [];
    final db = await _open();
    final rows = await db.query('outbox_alerts', orderBy: 'created_at DESC');
    return rows.map(OutboxRecord.fromRowMap).toList();
  }

  @override
  Future<OutboxRecord?> getByKey(String idempotencyKey) async {
    if (!_isMobilePlatform) return null;
    final db = await _open();
    final rows = await db.query(
      'outbox_alerts',
      where: 'idempotency_key = ?',
      whereArgs: [idempotencyKey],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return OutboxRecord.fromRowMap(rows.first);
  }

  @override
  Future<void> markSent(String idempotencyKey, String sentAtIso, {String? serverIncidentId}) async {
    if (!_isMobilePlatform) return;
    final db = await _open();
    await db.update(
      'outbox_alerts',
      {
        'status': 'sent',
        'sent_at': sentAtIso,
        'server_incident_id': ?serverIncidentId,
      },
      where: 'idempotency_key = ?',
      whereArgs: [idempotencyKey],
    );
  }

  @override
  Future<void> markRetryError(String idempotencyKey, String error) async {
    if (!_isMobilePlatform) return;
    final db = await _open();
    await db.rawUpdate(
      'UPDATE outbox_alerts SET retry_count = retry_count + 1, last_error = ? WHERE idempotency_key = ?',
      [error, idempotencyKey],
    );
  }

  @override
  Future<void> close() async {
    await _db?.close();
    _db = null;
  }
}

/// Persistent JSON-file backed store used for restart-survival automated tests on non-mobile hosts.
class FileOutboxStore implements OutboxStore {
  final File file;
  final Map<String, OutboxRecord> _cache = {};

  FileOutboxStore(this.file);

  void _loadSync() {
    _cache.clear();
    if (!file.existsSync()) return;
    final raw = file.readAsStringSync();
    if (raw.trim().isEmpty) return;
    final list = jsonDecode(raw);
    if (list is List) {
      for (final item in list) {
        if (item is Map<String, dynamic>) {
          final rec = OutboxRecord.fromRowMap(item);
          _cache[rec.idempotencyKey] = rec;
        }
      }
    }
  }

  void _flushSync() {
    file.parent.createSync(recursive: true);
    file.writeAsStringSync(jsonEncode(_cache.values.map((r) => r.toRowMap()).toList()));
  }

  @override
  Future<void> init() async => _loadSync();

  @override
  Future<void> saveWorkerConfig({required String baseUrl, String? accessToken}) async {}

  @override
  Future<void> upsertPending(OutboxRecord record) async {
    _loadSync();
    _cache.putIfAbsent(record.idempotencyKey, () => record);
    _flushSync();
  }

  @override
  Future<List<OutboxRecord>> getPending() async {
    _loadSync();
    return _cache.values.where((r) => r.status == 'pending').toList()
      ..sort((a, b) => a.createdAtIso.compareTo(b.createdAtIso));
  }

  @override
  Future<List<OutboxRecord>> getAll() async {
    _loadSync();
    return _cache.values.toList();
  }

  @override
  Future<OutboxRecord?> getByKey(String idempotencyKey) async {
    _loadSync();
    return _cache[idempotencyKey];
  }

  @override
  Future<void> markSent(String idempotencyKey, String sentAtIso, {String? serverIncidentId}) async {
    _loadSync();
    final existing = _cache[idempotencyKey];
    if (existing != null) {
      _cache[idempotencyKey] = existing.copyWith(
        status: 'sent',
        sentAtIso: sentAtIso,
        serverIncidentId: serverIncidentId,
      );
      _flushSync();
    }
  }

  @override
  Future<void> markRetryError(String idempotencyKey, String error) async {
    _loadSync();
    final existing = _cache[idempotencyKey];
    if (existing != null) {
      _cache[idempotencyKey] = existing.copyWith(
        retryCount: existing.retryCount + 1,
        lastError: error,
      );
      _flushSync();
    }
  }

  @override
  Future<void> close() async {}
}

class OutboxDispatchResult {
  final bool deliveredLive;
  final bool queuedOffline;
  final String routeUsedLabel;
  final Map<String, dynamic>? response;
  final String? error;

  const OutboxDispatchResult({
    required this.deliveredLive,
    required this.queuedOffline,
    required this.routeUsedLabel,
    this.response,
    this.error,
  });
}

/// Write-ahead persistent alert outbox guaranteeing zero lost SOS alerts offline or across app kills (`F-11`).
class OfflineOutboxService {
  final OutboxStore store;
  final SafeSignalApiClient apiClient;
  final Future<void> Function()? onScheduleBackgroundWorker;

  OfflineOutboxService({
    OutboxStore? store,
    required this.apiClient,
    this.onScheduleBackgroundWorker,
  }) : store = store ?? SqfliteOutboxStore();

  Future<void> init() async {
    await store.init();
    await store.saveWorkerConfig(baseUrl: apiClient.baseUrl, accessToken: apiClient.accessToken);
  }

  /// Persists the alert FIRST (`status = pending`), then attempts live HTTP dispatch with the same `Idempotency-Key`.
  Future<OutboxDispatchResult> persistAndDispatch({
    required String idempotencyKey,
    required String endpoint,
    required String method,
    required Map<String, dynamic> payload,
    bool forceOffline = false,
  }) async {
    await store.init();
    await store.saveWorkerConfig(baseUrl: apiClient.baseUrl, accessToken: apiClient.accessToken);

    final record = OutboxRecord(
      idempotencyKey: idempotencyKey,
      endpoint: endpoint,
      method: method,
      payload: payload,
      status: 'pending',
      retryCount: 0,
      createdAtIso: DateTime.now().toUtc().toIso8601String(),
    );
    await store.upsertPending(record);

    if (forceOffline) {
      await store.markRetryError(idempotencyKey, 'offline_mode_queued');
      await onScheduleBackgroundWorker?.call();
      return const OutboxDispatchResult(
        deliveredLive: false,
        queuedOffline: true,
        routeUsedLabel: 'Offline SQLite Queue · Direct SMS fallback',
        error: 'offline_mode_queued',
      );
    }

    try {
      final resp = await apiClient.sendRawJson(
        endpoint: endpoint,
        method: method,
        body: payload,
        idempotencyKey: idempotencyKey,
      );
      await store.markSent(
        idempotencyKey,
        DateTime.now().toUtc().toIso8601String(),
        serverIncidentId: resp['id']?.toString(),
      );
      return OutboxDispatchResult(
        deliveredLive: true,
        queuedOffline: false,
        routeUsedLabel: 'Live Gateway API (Idempotent)',
        response: resp,
      );
    } on ApiException catch (e) {
      await store.markRetryError(idempotencyKey, e.message);
      await onScheduleBackgroundWorker?.call();
      return OutboxDispatchResult(
        deliveredLive: false,
        queuedOffline: true,
        routeUsedLabel: 'Queued Offline (Auto-retry) + Direct SMS fallback',
        error: e.message,
      );
    } catch (e) {
      await store.markRetryError(idempotencyKey, e.toString());
      await onScheduleBackgroundWorker?.call();
      return OutboxDispatchResult(
        deliveredLive: false,
        queuedOffline: true,
        routeUsedLabel: 'Queued Offline (Auto-retry) + Direct SMS fallback',
        error: e.toString(),
      );
    }
  }

  /// Replays every `pending` alert on connectivity restore / app restart using the exact saved `Idempotency-Key`.
  Future<int> drainPending({bool forceOffline = false}) async {
    if (forceOffline) return 0;
    await store.init();
    final pending = await store.getPending();
    int sentCount = 0;

    for (final rec in pending) {
      try {
        final resp = await apiClient.sendRawJson(
          endpoint: rec.endpoint,
          method: rec.method,
          body: rec.payload,
          idempotencyKey: rec.idempotencyKey,
        );
        await store.markSent(
          rec.idempotencyKey,
          DateTime.now().toUtc().toIso8601String(),
          serverIncidentId: resp['id']?.toString(),
        );
        sentCount++;
      } catch (e) {
        await store.markRetryError(rec.idempotencyKey, e.toString());
      }
    }
    return sentCount;
  }

  Future<List<OutboxRecord>> pendingRecords() => store.getPending();
}
