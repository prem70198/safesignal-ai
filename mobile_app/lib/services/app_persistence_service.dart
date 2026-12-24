import 'dart:convert';
import 'package:shared_preferences/shared_preferences.dart';

/// Persists non-transient app configuration, onboarding completion, contacts,
/// DPDP consent ledger, bonded badge link metadata, and API session across cold starts.
class AppPersistenceService {
  static const String stateStorageKey = 'safesignal_app_state_v1';

  Future<SharedPreferences?> _prefs() async {
    try {
      return await SharedPreferences.getInstance();
    } catch (_) {
      return null;
    }
  }

  Future<Map<String, dynamic>?> loadSnapshot() async {
    try {
      final prefs = await _prefs();
      if (prefs == null) return null;
      final raw = prefs.getString(stateStorageKey);
      if (raw == null || raw.isEmpty) return null;
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) {
        return decoded;
      }
      return null;
    } catch (_) {
      return null;
    }
  }

  Future<void> saveSnapshot(Map<String, dynamic> snapshot) async {
    try {
      final prefs = await _prefs();
      if (prefs == null) return;
      await prefs.setString(stateStorageKey, jsonEncode(snapshot));
    } catch (_) {
      // Non-fatal in test/headless hosts lacking SharedPreferences channel
    }
  }

  Future<void> clearSnapshot() async {
    try {
      final prefs = await _prefs();
      if (prefs == null) return;
      await prefs.remove(stateStorageKey);
    } catch (_) {
      // Ignore in test environments
    }
  }
}
