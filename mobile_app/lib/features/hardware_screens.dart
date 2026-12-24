import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../providers/app_state_provider.dart';
import '../core/theme/app_theme.dart';
import '../core/widgets/safe_button.dart';
import '../core/widgets/safe_card.dart';
import '../services/ble_badge_service.dart';
import '../services/permissions_service.dart';

/// Screen 10: Real BLE Badge Pairing (`F-12` + `N-08`)
class BadgePairingScreen extends StatefulWidget {
  const BadgePairingScreen({super.key});

  @override
  State<BadgePairingScreen> createState() => _BadgePairingScreenState();
}

class _BadgePairingScreenState extends State<BadgePairingScreen> with SingleTickerProviderStateMixin {
  late AnimationController _radarController;
  bool _isScanning = false;
  String? _pairingRemoteId;

  @override
  void initState() {
    super.initState();
    _radarController = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 2),
    );
  }

  @override
  void dispose() {
    _radarController.dispose();
    super.dispose();
  }

  Future<void> _startScan(AppStateProvider state) async {
    setState(() => _isScanning = true);
    if (!_radarController.isAnimating) {
      _radarController.repeat();
    }
    await state.scanBleBadges();
    if (mounted) {
      _radarController.stop();
      setState(() => _isScanning = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppStateProvider>();
    final ble = state.bleBadgeService;
    final pairedDev = ble.pairedDevice;
    final isConnectedAndBonded = state.isBadgePaired && ble.isConnected && ble.isBonded;

    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 20, 20, 18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          IconButton(
            onPressed: () => state.navigateTo(AppScreen.home),
            icon: const Icon(Icons.arrow_back_rounded, color: SSColors.ink, size: 20),
            style: IconButton.styleFrom(
              backgroundColor: Colors.white.withValues(alpha: 0.9),
              side: const BorderSide(color: AppColors.borderSubtle),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
              fixedSize: const Size(40, 40),
            ),
          ),
          const SizedBox(height: 12),
          Text(
            state.tr('pairT'),
            style: Theme.of(context).textTheme.displayMedium,
          ),
          const SizedBox(height: 4),
          Text(
            '128-bit UUID ${SafeSignalBleUuids.serviceUuid.substring(0, 8)}… · Encrypted Bonded Link (N-08)',
            style: const TextStyle(fontSize: 13, color: AppColors.textMuted),
          ),
          const SizedBox(height: 10),
          Expanded(
            child: ListView(
              physics: const BouncingScrollPhysics(),
              children: [
                Center(
                  child: SizedBox(
                    width: 132,
                    height: 132,
                    child: Stack(
                      alignment: Alignment.center,
                      children: [
                        AnimatedBuilder(
                          animation: _radarController,
                          builder: (context, _) {
                            return Container(
                              width: 72 + (_radarController.value * 54),
                              height: 72 + (_radarController.value * 54),
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                border: Border.all(
                                  color: (isConnectedAndBonded ? SSColors.teal : SSColors.amber)
                                      .withValues(alpha: _isScanning ? (1.0 - _radarController.value) : 0.35),
                                  width: 2,
                                ),
                              ),
                            );
                          },
                        ),
                        Container(
                          width: 62,
                          height: 62,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: Colors.white,
                            border: Border.all(
                              color: isConnectedAndBonded ? SSColors.teal : SSColors.amber,
                              width: 2,
                            ),
                            boxShadow: const [
                              BoxShadow(color: Color(0x140F172A), blurRadius: 12, offset: Offset(0, 4)),
                            ],
                          ),
                          child: Icon(
                            isConnectedAndBonded ? Icons.bluetooth_connected_rounded : Icons.bluetooth_searching_rounded,
                            color: isConnectedAndBonded ? SSColors.teal : SSColors.amberText,
                            size: 28,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                if (pairedDev != null) ...[
                  SafeCard(
                    padding: const EdgeInsets.all(12),
                    borderColor: isConnectedAndBonded ? SSColors.teal.withValues(alpha: 0.55) : SSColors.amber,
                    child: Row(
                      children: [
                        Container(
                          width: 38,
                          height: 38,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: isConnectedAndBonded ? AppColors.tealSoftBg : AppColors.amberSoftBg,
                          ),
                          child: Icon(
                            isConnectedAndBonded ? Icons.verified_user_rounded : Icons.bluetooth_disabled_rounded,
                            color: isConnectedAndBonded ? SSColors.teal : SSColors.amberText,
                            size: 20,
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                isConnectedAndBonded ? '${pairedDev.name} (Bonded)' : 'Badge disconnected (<10s)',
                                style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: SSColors.ink),
                              ),
                              Text(
                                'Serial ${pairedDev.serialNumber} · Ctr #${ble.lastAcceptedCounter} · Battery ${ble.batteryPercentage}%',
                                style: const TextStyle(fontSize: 12, color: AppColors.textMuted),
                              ),
                            ],
                          ),
                        ),
                        TextButton(
                          onPressed: () => isConnectedAndBonded ? state.unpairBleBadge() : state.reconnectBleBadge(),
                          child: Text(isConnectedAndBonded ? 'Unpair' : 'Retry'),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 10),
                ],
                SafeButton(
                  label: _isScanning ? 'Scanning BLE Service…' : 'Scan for SafeSignal Badge',
                  type: SafeButtonType.primary,
                  height: 48,
                  onPressed: _isScanning ? () {} : () => _startScan(state),
                ),
                const SizedBox(height: 4),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    const Flexible(
                      child: Text(
                        'Show all nearby BLE devices',
                        style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: AppColors.textMuted),
                      ),
                    ),
                    Switch(
                      value: state.bleIncludeAllNearby,
                      onChanged: _isScanning ? null : state.setBleIncludeAllNearby,
                      activeThumbColor: SSColors.teal,
                      activeTrackColor: AppColors.tealSoftBg,
                    ),
                  ],
                ),
                if (state.bleUiError != null) ...[
                  Container(
                    width: double.infinity,
                    margin: const EdgeInsets.only(bottom: 8),
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                    decoration: BoxDecoration(
                      color: AppColors.emergencySoftBg,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: SSColors.emergency.withValues(alpha: 0.6), width: 1.2),
                    ),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Icon(Icons.bluetooth_disabled_rounded, color: SSColors.emergency, size: 17),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            state.bleUiError!,
                            style: const TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w700,
                              color: Color(0xFFBE123C),
                              height: 1.35,
                            ),
                          ),
                        ),
                        if (state.statusOf(SafePermissionKind.bluetooth) == SafePermissionStatus.permanentlyDenied)
                          TextButton(
                            onPressed: state.openSystemAppSettings,
                            child: const Text('Settings', style: TextStyle(fontWeight: FontWeight.w700, color: SSColors.ink)),
                          ),
                      ],
                    ),
                  ),
                ] else if (state.bleLastInfo != null) ...[
                  Container(
                    width: double.infinity,
                    margin: const EdgeInsets.only(bottom: 8),
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                    decoration: BoxDecoration(
                      color: AppColors.tealSoftBg,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: SSColors.teal.withValues(alpha: 0.45), width: 1.1),
                    ),
                    child: Text(
                      state.bleLastInfo!,
                      style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: SSColors.teal),
                    ),
                  ),
                ],
                const SizedBox(height: 4),
                if (ble.discoveredDevices.isEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    child: Text(
                      pairedDev == null
                          ? 'Tap Scan with your SafeSignal ESP32-C3 badge nearby to bond via BLE.'
                          : 'Paired badge active. Use Hardware Diagnostics to inspect link & anti-replay counters.',
                      style: const TextStyle(fontSize: 13, color: AppColors.textMuted),
                      textAlign: TextAlign.center,
                    ),
                  )
                else
                  ...ble.discoveredDevices.map(
                    (dev) => Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: SafeCard(
                        padding: const EdgeInsets.all(12),
                        child: Row(
                          children: [
                            const Icon(Icons.memory_rounded, color: SSColors.teal),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(dev.name, style: const TextStyle(fontWeight: FontWeight.w700, color: SSColors.ink)),
                                  Text(
                                    '${dev.serialNumber} · ${dev.rssi} dBm',
                                    style: const TextStyle(fontSize: 12, color: AppColors.textMuted),
                                  ),
                                ],
                              ),
                            ),
                            ElevatedButton(
                              style: ElevatedButton.styleFrom(
                                backgroundColor: SSColors.teal,
                                foregroundColor: Colors.white,
                                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                              ),
                              onPressed: _pairingRemoteId != null
                                  ? null
                                  : () async {
                                      setState(() => _pairingRemoteId = dev.remoteId);
                                      await state.pairBleBadge(dev);
                                      if (mounted) {
                                        setState(() => _pairingRemoteId = null);
                                      }
                                    },
                              child: Text(_pairingRemoteId == dev.remoteId ? 'Pairing…' : state.tr('pair')),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          if (state.isBadgePaired)
            SafeButton(
              height: 48,
              label: state.tr('runCheck'),
              onPressed: () => state.navigateTo(AppScreen.diag),
            )
          else
            SafeButton(
              height: 46,
              label: state.tr('skipHw'),
              type: SafeButtonType.secondary,
              onPressed: () {
                state.dismissBadgeSetup();
                state.navigateTo(AppScreen.home);
              },
            ),
        ],
      ),
    );
  }
}

/// Screen 11: Real BLE Bonded & Anti-Replay Hardware Diagnostic (`F-12`, `N-08`)
class HardwareDiagnosticScreen extends StatelessWidget {
  const HardwareDiagnosticScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppStateProvider>();
    final ble = state.bleBadgeService;
    final isConnected = ble.isConnected && !state.simBadgeOffline;
    final isBonded = ble.isBonded;

    Widget diagRow({
      required IconData icon,
      required String label,
      required String value,
      required bool isOk,
    }) {
      final color = isOk ? SSColors.teal : SSColors.emergency;
      return SafeCard(
        padding: const EdgeInsets.all(12),
        child: Row(
          children: [
            Container(
              width: 38,
              height: 38,
              decoration: BoxDecoration(
                color: isOk ? AppColors.tealSoftBg : AppColors.emergencySoftBg,
                borderRadius: BorderRadius.circular(11),
              ),
              child: Icon(icon, color: color, size: 20),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(label, style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700, color: SSColors.ink)),
                  const SizedBox(height: 2),
                  Text(value, style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: color)),
                ],
              ),
            ),
            Container(
              width: 10,
              height: 10,
              decoration: BoxDecoration(shape: BoxShape.circle, color: color),
            ),
          ],
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 20, 20, 18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          IconButton(
            onPressed: () => state.navigateTo(AppScreen.pair),
            icon: const Icon(Icons.arrow_back_rounded, color: SSColors.ink, size: 20),
            style: IconButton.styleFrom(
              backgroundColor: Colors.white.withValues(alpha: 0.9),
              side: const BorderSide(color: AppColors.borderSubtle),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
              fixedSize: const Size(40, 40),
            ),
          ),
          const SizedBox(height: 12),
          Text(
            state.tr('dgT'),
            style: Theme.of(context).textTheme.displayMedium,
          ),
          const SizedBox(height: 4),
          Text(
            state.tr('dgD'),
            style: const TextStyle(fontSize: 14, color: AppColors.textMuted),
          ),
          const SizedBox(height: 14),
          Expanded(
            child: ListView(
              physics: const BouncingScrollPhysics(),
              children: [
                diagRow(
                  icon: Icons.bluetooth_rounded,
                  label: state.tr('dBt'),
                  value: isConnected ? 'Connected (128-bit UUID)' : 'Badge not connected',
                  isOk: isConnected,
                ),
                const SizedBox(height: 8),
                diagRow(
                  icon: Icons.lock_rounded,
                  label: 'Encrypted Bond & Anti-Replay (N-08)',
                  value: isBonded
                      ? 'Bonded · Ctr #${ble.lastAcceptedCounter} · Dropped ${ble.rejectedPacketCount} replays'
                      : 'Not bonded (untrusted peer blocked)',
                  isOk: isBonded,
                ),
                const SizedBox(height: 8),
                diagRow(
                  icon: Icons.mic_rounded,
                  label: state.tr('dMic'),
                  value: isConnected ? state.tr('dMicV') : state.tr('unavailable'),
                  isOk: isConnected && !state.simBadgeFault,
                ),
                const SizedBox(height: 8),
                diagRow(
                  icon: Icons.battery_charging_full_rounded,
                  label: state.tr('dBat'),
                  value: isConnected ? '${ble.batteryPercentage}%' : state.tr('unavailable'),
                  isOk: isConnected && ble.batteryPercentage > 15,
                ),
              ],
            ),
          ),
          if (state.bleUiError != null || state.bleLastInfo != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                decoration: BoxDecoration(
                  color: state.bleUiError != null ? AppColors.emergencySoftBg : AppColors.tealSoftBg,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: (state.bleUiError != null ? SSColors.emergency : SSColors.teal).withValues(alpha: 0.55),
                    width: 1.2,
                  ),
                ),
                child: Text(
                  state.bleUiError ?? state.bleLastInfo!,
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                    color: state.bleUiError != null ? const Color(0xFFBE123C) : SSColors.teal,
                  ),
                ),
              ),
            ),
          SafeButton(
            label: isConnected ? state.tr('rerun') : 'Reconnect Badge',
            type: SafeButtonType.secondary,
            height: 46,
            onPressed: () async {
              await state.reconnectBleBadge();
            },
          ),
          const SizedBox(height: 8),
          SafeButton(
            height: 48,
            label: state.tr('finish'),
            onPressed: () => state.navigateTo(AppScreen.home),
          ),
        ],
      ),
    );
  }
}
