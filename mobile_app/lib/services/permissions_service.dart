import 'dart:io' show Platform;
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:permission_handler/permission_handler.dart';

enum SafePermissionKind { location, notifications, microphone, bluetooth }

enum SafePermissionStatus { granted, denied, permanentlyDenied }

abstract class PermissionGateway {
  Future<SafePermissionStatus> statusOf(SafePermissionKind kind);
  Future<SafePermissionStatus> request(SafePermissionKind kind);
  Future<bool> openSettings();
}

/// Real OS permission gateway backed by `permission_handler` (`F-02`).
class HandlerPermissionGateway implements PermissionGateway {
  bool get _isMobilePlatform {
    if (kIsWeb) return false;
    try {
      return Platform.isAndroid || Platform.isIOS;
    } catch (_) {
      return false;
    }
  }

  PermissionStatus _mapPlatform(PermissionStatus s) {
    return s;
  }

  SafePermissionStatus _toSafe(PermissionStatus s) {
    if (s.isGranted || s.isLimited) return SafePermissionStatus.granted;
    if (s.isPermanentlyDenied || s.isRestricted) {
      return SafePermissionStatus.permanentlyDenied;
    }
    return SafePermissionStatus.denied;
  }

  List<Permission> _permissionsFor(SafePermissionKind kind) {
    switch (kind) {
      case SafePermissionKind.location:
        return [Permission.locationWhenInUse];
      case SafePermissionKind.notifications:
        return [Permission.notification];
      case SafePermissionKind.microphone:
        return [Permission.microphone];
      case SafePermissionKind.bluetooth:
        return _isMobilePlatform && Platform.isAndroid
            ? [Permission.bluetoothScan, Permission.bluetoothConnect]
            : [Permission.bluetooth];
    }
  }

  @override
  Future<SafePermissionStatus> statusOf(SafePermissionKind kind) async {
    if (!_isMobilePlatform) return SafePermissionStatus.denied;
    try {
      final perms = _permissionsFor(kind);
      bool allGranted = true;
      for (final p in perms) {
        final st = _mapPlatform(await p.status);
        final mapped = _toSafe(st);
        if (mapped == SafePermissionStatus.permanentlyDenied) {
          return SafePermissionStatus.permanentlyDenied;
        }
        if (mapped != SafePermissionStatus.granted) {
          allGranted = false;
        }
      }
      return allGranted ? SafePermissionStatus.granted : SafePermissionStatus.denied;
    } on MissingPluginException {
      return SafePermissionStatus.denied;
    }
  }

  @override
  Future<SafePermissionStatus> request(SafePermissionKind kind) async {
    if (!_isMobilePlatform) return SafePermissionStatus.denied;
    try {
      final perms = _permissionsFor(kind);
      final results = await perms.request();
      bool allGranted = true;
      for (final st in results.values) {
        final mapped = _toSafe(st);
        if (mapped == SafePermissionStatus.permanentlyDenied) {
          return SafePermissionStatus.permanentlyDenied;
        }
        if (mapped != SafePermissionStatus.granted) {
          allGranted = false;
        }
      }
      return allGranted ? SafePermissionStatus.granted : SafePermissionStatus.denied;
    } on MissingPluginException {
      return SafePermissionStatus.denied;
    }
  }

  @override
  Future<bool> openSettings() async {
    if (!_isMobilePlatform) return false;
    try {
      return await openAppSettings();
    } on MissingPluginException {
      return false;
    }
  }
}

class PermissionsService {
  final PermissionGateway _gateway;

  PermissionsService({PermissionGateway? gateway})
      : _gateway = gateway ?? HandlerPermissionGateway();

  Future<Map<SafePermissionKind, SafePermissionStatus>> checkAll() async {
    return {
      SafePermissionKind.location: await _gateway.statusOf(SafePermissionKind.location),
      SafePermissionKind.notifications: await _gateway.statusOf(SafePermissionKind.notifications),
      SafePermissionKind.microphone: await _gateway.statusOf(SafePermissionKind.microphone),
      SafePermissionKind.bluetooth: await _gateway.statusOf(SafePermissionKind.bluetooth),
    };
  }

  Future<SafePermissionStatus> requestStep(SafePermissionKind kind) async {
    final current = await _gateway.statusOf(kind);
    if (current == SafePermissionStatus.granted) return current;
    if (current == SafePermissionStatus.permanentlyDenied) {
      return SafePermissionStatus.permanentlyDenied;
    }
    return _gateway.request(kind);
  }

  Future<bool> openSystemSettings() => _gateway.openSettings();
}
