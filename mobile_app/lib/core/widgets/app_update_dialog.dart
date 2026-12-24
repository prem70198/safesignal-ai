import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../providers/app_state_provider.dart';
import '../../services/app_update_service.dart';
import '../theme/app_theme.dart';
import 'safe_card.dart';

/// Opens the guided in-place APK update dialog for [update].
Future<void> showAppUpdateDialog(
  BuildContext context, {
  required AppUpdateInfo update,
  required AppVersionInfo? installedVersion,
  required AppUpdateService service,
  String lang = 'en',
}) {
  return showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (ctx) => _AppUpdateDialog(
      update: update,
      installedVersion: installedVersion,
      service: service,
      lang: lang,
    ),
  );
}

enum _DialogPhase {
  idle,
  downloading,
  needsPermission,
  readyToInstall,
  error,
}

class _AppUpdateDialog extends StatefulWidget {
  final AppUpdateInfo update;
  final AppVersionInfo? installedVersion;
  final AppUpdateService service;
  final String lang;

  const _AppUpdateDialog({
    required this.update,
    required this.installedVersion,
    required this.service,
    required this.lang,
  });

  @override
  State<_AppUpdateDialog> createState() => _AppUpdateDialogState();
}

class _AppUpdateDialogState extends State<_AppUpdateDialog>
    with WidgetsBindingObserver {
  _DialogPhase _phase = _DialogPhase.idle;
  int _receivedBytes = 0;
  int _totalBytes = 0;
  bool _cancelled = false;
  bool _sha256Verified = false;
  String? _downloadedPath;
  String? _errorMessage;
  bool _waitingForSettingsReturn = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _totalBytes = widget.update.asset.sizeBytes;
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed &&
        _waitingForSettingsReturn &&
        _downloadedPath != null) {
      _waitingForSettingsReturn = false;
      _checkPermissionAndResume();
    }
  }

  Future<void> _checkPermissionAndResume() async {
    final allowed = await widget.service.canRequestPackageInstalls();
    if (!mounted) return;
    if (allowed) {
      setState(() => _phase = _DialogPhase.readyToInstall);
      await _launchInstaller();
    }
  }

  Future<void> _startDownload() async {
    setState(() {
      _phase = _DialogPhase.downloading;
      _cancelled = false;
      _receivedBytes = 0;
      _totalBytes = widget.update.asset.sizeBytes;
      _errorMessage = null;
    });

    final result = await widget.service.downloadUpdate(
      widget.update,
      isCancelled: () => _cancelled,
      onProgress: (received, total) {
        if (!mounted) return;
        setState(() {
          _receivedBytes = received;
          if (total > 0) _totalBytes = total;
        });
      },
    );

    if (!mounted) return;

    if (!result.ok) {
      if (result.error == 'cancelled') {
        setState(() => _phase = _DialogPhase.idle);
        return;
      }
      setState(() {
        _phase = _DialogPhase.error;
        _errorMessage = result.error ?? 'Download failed.';
      });
      return;
    }

    _downloadedPath = result.filePath;
    _sha256Verified = result.sha256Verified;
    await _launchInstaller();
  }

  Future<void> _launchInstaller() async {
    final path = _downloadedPath;
    if (path == null) {
      setState(() {
        _phase = _DialogPhase.error;
        _errorMessage = 'Downloaded APK file not found.';
      });
      return;
    }

    final installResult = await widget.service.installDownloadedApk(path);
    if (!mounted) return;

    if (installResult['ok'] == true) {
      setState(() => _phase = _DialogPhase.readyToInstall);
      return;
    }

    final code = installResult['error']?.toString() ?? 'install_failed';
    if (code == 'install_permission_required') {
      setState(() => _phase = _DialogPhase.needsPermission);
      return;
    }

    setState(() {
      _phase = _DialogPhase.error;
      _errorMessage = 'Could not launch Android installer ($code).';
    });
  }

  Future<void> _openInBrowser() async {
    final uri = Uri.tryParse(widget.update.htmlUrl);
    if (uri != null) {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    }
  }

  @override
  Widget build(BuildContext context) {
    final isHi = widget.lang == 'hi';
    final fromLabel = widget.installedVersion?.displayLabel ?? 'Current';
    final toLabel = widget.update.version.displayLabel;
    final progress = _totalBytes > 0
        ? (_receivedBytes / _totalBytes).clamp(0.0, 1.0)
        : null;

    return AlertDialog(
      backgroundColor: Colors.white,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
      titlePadding: const EdgeInsets.fromLTRB(20, 20, 20, 8),
      contentPadding: const EdgeInsets.fromLTRB(20, 4, 20, 12),
      actionsPadding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
      title: Row(
        children: [
          Container(
            width: 38,
            height: 38,
            decoration: BoxDecoration(
              color: AppColors.tealSoftBg,
              borderRadius: BorderRadius.circular(12),
            ),
            child: const Icon(
              Icons.system_update_rounded,
              color: SSColors.teal,
              size: 22,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  isHi ? 'नया अपडेट उपलब्ध है' : 'Update Available',
                  style: const TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w800,
                    color: SSColors.ink,
                  ),
                ),
                Text(
                  '$fromLabel  →  $toLabel',
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: SSColors.teal,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                if (widget.update.asset.sizeBytes > 0)
                  _infoChip(
                    Icons.inventory_2_outlined,
                    AppUpdateService.formatBytes(widget.update.asset.sizeBytes),
                  ),
                _infoChip(
                  Icons.verified_user_outlined,
                  isHi ? 'बिना अनइंस्टॉल किए अपडेट' : 'In-place update · Keeps data',
                ),
                if (_sha256Verified)
                  _infoChip(
                    Icons.check_circle_outline_rounded,
                    isHi ? 'SHA-256 सत्यापित' : 'SHA-256 verified',
                    highlight: true,
                  ),
              ],
            ),
            if (widget.update.releaseNotes.isNotEmpty &&
                _phase == _DialogPhase.idle) ...[
              const SizedBox(height: 12),
              Text(
                isHi ? 'इस रिलीज़ में नया' : "What's new",
                style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: AppColors.textSubtle,
                ),
              ),
              const SizedBox(height: 4),
              Container(
                width: double.infinity,
                constraints: const BoxConstraints(maxHeight: 150),
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: const Color(0xFFF3F8FC),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: AppColors.borderSubtle),
                ),
                child: SingleChildScrollView(
                  child: Text(
                    widget.update.releaseNotes,
                    style: const TextStyle(
                      fontSize: 12.5,
                      height: 1.4,
                      color: SSColors.ink,
                    ),
                  ),
                ),
              ),
            ],
            if (_phase == _DialogPhase.downloading) ...[
              const SizedBox(height: 16),
              ClipRRect(
                borderRadius: BorderRadius.circular(999),
                child: LinearProgressIndicator(
                  value: progress,
                  minHeight: 7,
                  backgroundColor: const Color(0xFFD6E4F0),
                  valueColor: const AlwaysStoppedAnimation<Color>(SSColors.teal),
                ),
              ),
              const SizedBox(height: 8),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    progress != null
                        ? '${(progress * 100).round()}%'
                        : (isHi ? 'डाउनलोड हो रहा है…' : 'Downloading…'),
                    style: const TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                      color: SSColors.ink,
                    ),
                  ),
                  Text(
                    _totalBytes > 0
                        ? '${AppUpdateService.formatBytes(_receivedBytes)} / ${AppUpdateService.formatBytes(_totalBytes)}'
                        : AppUpdateService.formatBytes(_receivedBytes),
                    style: const TextStyle(
                      fontSize: 11.5,
                      color: AppColors.textMuted,
                    ),
                  ),
                ],
              ),
            ],
            if (_phase == _DialogPhase.needsPermission) ...[
              const SizedBox(height: 14),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: AppColors.amberSoftBg,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Text(
                  isHi
                      ? 'ऐप को इन-प्लेस अपडेट करने के लिए Android सेटिंग्स में SafeSignal के लिए "Install unknown apps" चालू करें।'
                      : 'Allow "Install unknown apps" for SafeSignal in Android settings so it can install this update directly over the current app.',
                  style: const TextStyle(
                    fontSize: 12.5,
                    height: 1.4,
                    color: SSColors.amberText,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
            if (_phase == _DialogPhase.readyToInstall) ...[
              const SizedBox(height: 14),
              Text(
                isHi
                    ? 'इंस्टॉलेशन पूरा करने के लिए Android प्रॉम्प्ट में "Update" पर टैप करें। आपका डेटा सुरक्षित रहेगा।'
                    : 'Tap "Update" in the Android prompt to finish upgrading in-place. Your data stays safe.',
                style: const TextStyle(
                  fontSize: 12.5,
                  height: 1.4,
                  color: AppColors.textMuted,
                ),
              ),
            ],
            if (_phase == _DialogPhase.error) ...[
              const SizedBox(height: 14),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: const Color(0xFFFFECEB),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Text(
                  _errorMessage ?? 'Update failed.',
                  style: const TextStyle(
                    fontSize: 12.5,
                    height: 1.35,
                    color: Color(0xFFB42318),
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
      actions: _buildActions(isHi),
    );
  }

  Widget _infoChip(IconData icon, String label, {bool highlight = false}) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: highlight ? AppColors.tealSoftBg : const Color(0xFFF1F5F9),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            icon,
            size: 13,
            color: highlight ? SSColors.teal : AppColors.textMuted,
          ),
          const SizedBox(width: 4),
          Text(
            label,
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w600,
              color: highlight ? SSColors.teal : AppColors.textMuted,
            ),
          ),
        ],
      ),
    );
  }

  List<Widget> _buildActions(bool isHi) {
    switch (_phase) {
      case _DialogPhase.downloading:
        return [
          TextButton(
            onPressed: () {
              setState(() => _cancelled = true);
            },
            child: Text(
              isHi ? 'रद्द करें' : 'Cancel',
              style: const TextStyle(color: AppColors.textMuted),
            ),
          ),
        ];
      case _DialogPhase.needsPermission:
        return [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(
              isHi ? 'बाद में' : 'Later',
              style: const TextStyle(color: AppColors.textMuted),
            ),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: SSColors.teal,
              foregroundColor: Colors.white,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(10),
              ),
            ),
            onPressed: () async {
              _waitingForSettingsReturn = true;
              await widget.service.openUnknownAppSourcesSettings();
            },
            child: Text(
              isHi ? 'सेटिंग खोलें' : 'Open Settings',
              style: const TextStyle(fontWeight: FontWeight.w700),
            ),
          ),
        ];
      case _DialogPhase.readyToInstall:
        return [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(
              isHi ? 'बंद करें' : 'Close',
              style: const TextStyle(color: AppColors.textMuted),
            ),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: SSColors.teal,
              foregroundColor: Colors.white,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(10),
              ),
            ),
            onPressed: _launchInstaller,
            child: Text(
              isHi ? 'इंस्टॉल करें' : 'Install Now',
              style: const TextStyle(fontWeight: FontWeight.w700),
            ),
          ),
        ];
      case _DialogPhase.error:
        return [
          TextButton(
            onPressed: _openInBrowser,
            child: Text(
              isHi ? 'ब्राउज़र में खोलें' : 'Open on GitHub',
              style: const TextStyle(color: AppColors.textMuted),
            ),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(
              isHi ? 'बंद करें' : 'Close',
              style: const TextStyle(color: AppColors.textMuted),
            ),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: SSColors.teal,
              foregroundColor: Colors.white,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(10),
              ),
            ),
            onPressed: _startDownload,
            child: Text(
              isHi ? 'पुनः प्रयास करें' : 'Retry',
              style: const TextStyle(fontWeight: FontWeight.w700),
            ),
          ),
        ];
      case _DialogPhase.idle:
        return [
          TextButton(
            onPressed: () async {
              await widget.service.skipVersion(widget.update.tagName);
              if (mounted) Navigator.pop(context);
            },
            child: Text(
              isHi ? 'छोड़ें' : 'Skip',
              style: const TextStyle(color: AppColors.textSubtle),
            ),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(
              isHi ? 'बाद में' : 'Later',
              style: const TextStyle(color: AppColors.textMuted),
            ),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: SSColors.teal,
              foregroundColor: Colors.white,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(10),
              ),
            ),
            onPressed: _startDownload,
            child: Text(
              isHi ? 'अपडेट करें' : 'Update Now',
              style: const TextStyle(fontWeight: FontWeight.w700),
            ),
          ),
        ];
    }
  }
}

/// Settings card showing installed version and a one-tap "Check for updates"
/// action backed by GitHub Releases (alongside silent Shorebird Dart patches).
class AppUpdateSettingsCard extends StatefulWidget {
  final AppStateProvider state;

  const AppUpdateSettingsCard({super.key, required this.state});

  @override
  State<AppUpdateSettingsCard> createState() => _AppUpdateSettingsCardState();
}

class _AppUpdateSettingsCardState extends State<AppUpdateSettingsCard> {
  final AppUpdateService _service = AppUpdateService();
  AppVersionInfo? _installedVersion;
  bool _checking = false;
  String? _statusNote;

  @override
  void initState() {
    super.initState();
    _loadInstalledVersion();
  }

  @override
  void dispose() {
    _service.dispose();
    super.dispose();
  }

  Future<void> _loadInstalledVersion() async {
    final version = await _service.getInstalledVersion();
    if (mounted && version != null) {
      setState(() => _installedVersion = version);
    }
  }

  Future<void> _checkForUpdates() async {
    if (_checking) return;
    setState(() {
      _checking = true;
      _statusNote = null;
    });

    final result = await _service.checkForUpdates(respectSkippedVersion: false);
    if (!mounted) return;

    setState(() {
      _checking = false;
      if (result.installedVersion != null) {
        _installedVersion = result.installedVersion;
      }
    });

    if (result.status == AppUpdateCheckStatus.updateAvailable &&
        result.update != null) {
      await showAppUpdateDialog(
        context,
        update: result.update!,
        installedVersion: result.installedVersion,
        service: _service,
        lang: widget.state.lang,
      );
      return;
    }

    final note = result.message ??
        (result.status == AppUpdateCheckStatus.upToDate
            ? widget.state.tr('updUpToDate')
            : widget.state.tr('updError'));
    setState(() => _statusNote = note);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(note)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final state = widget.state;
    final versionLabel = _installedVersion?.displayLabel ?? 'v1.0.0';

    return SafeCard(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          InkWell(
            onTap: _checking ? null : _checkForUpdates,
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          state.tr('updCheck'),
                          style: const TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                            color: SSColors.ink,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          '${state.tr('updInstalled')}: $versionLabel',
                          style: const TextStyle(
                            fontSize: 11.5,
                            color: AppColors.textMuted,
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (_checking)
                    const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        valueColor: AlwaysStoppedAnimation<Color>(SSColors.teal),
                      ),
                    )
                  else
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: AppColors.tealSoftBg,
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Text(
                        state.tr('updCheckBtn'),
                        style: const TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w700,
                          color: SSColors.teal,
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
          if (_statusNote != null) ...[
            const Divider(color: AppColors.borderSubtle, height: 1),
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 7),
              child: Text(
                _statusNote!,
                style: const TextStyle(
                  fontSize: 11.5,
                  color: AppColors.textMuted,
                ),
              ),
            ),
          ],
          const Divider(color: AppColors.borderSubtle, height: 1),
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 7),
            child: Text(
              state.tr('updChannelDesc'),
              style: const TextStyle(
                fontSize: 11,
                color: AppColors.textSubtle,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
