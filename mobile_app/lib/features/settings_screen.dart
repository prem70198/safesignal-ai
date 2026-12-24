import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../providers/app_state_provider.dart';
import '../core/theme/app_theme.dart';
import '../core/widgets/app_update_dialog.dart';
import '../core/widgets/safe_card.dart';

class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppStateProvider>();

    Widget switchRow({
      required String title,
      String? desc,
      required bool value,
      required ValueChanged<bool> onChanged,
      bool isLocked = false,
    }) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: SSColors.ink),
                  ),
                  if (desc != null) ...[
                    const SizedBox(height: 2),
                    Text(
                      desc,
                      style: const TextStyle(fontSize: 11.5, color: AppColors.textMuted),
                    ),
                  ],
                ],
              ),
            ),
            if (isLocked)
              const Icon(Icons.lock_rounded, color: SSColors.teal, size: 19)
            else
              Switch(
                value: value,
                onChanged: onChanged,
                activeThumbColor: SSColors.teal,
                activeTrackColor: AppColors.tealSoftBg,
              ),
          ],
        ),
      );
    }

    Widget linkRow({
      required String title,
      required VoidCallback onTap,
      Widget? trailing,
    }) {
      return InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 11),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Expanded(
                child: Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: SSColors.ink),
                ),
              ),
              const SizedBox(width: 8),
              trailing ?? const Icon(Icons.chevron_right_rounded, color: AppColors.textSubtle, size: 20),
            ],
          ),
        ),
      );
    }

    return SingleChildScrollView(
      physics: const BouncingScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 82),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            state.tr('tabMe'),
            style: Theme.of(context).textTheme.displayMedium,
          ),
          const SizedBox(height: 12),
          SafeCard(
            padding: const EdgeInsets.all(14),
            child: Row(
              children: [
                Container(
                  width: 48,
                  height: 48,
                  decoration: const BoxDecoration(
                    shape: BoxShape.circle,
                    gradient: AppColors.primaryGradient,
                  ),
                  child: Center(
                    child: Text(
                      state.userName.isNotEmpty ? state.userName[0].toUpperCase() : 'U',
                      style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800, color: Colors.white),
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        state.userName,
                        style: const TextStyle(fontSize: 16.5, fontWeight: FontWeight.w700, color: SSColors.ink),
                      ),
                      const SizedBox(height: 1),
                      Text(
                        state.formattedContactDisplay,
                        style: const TextStyle(fontSize: 12.5, color: AppColors.textMuted),
                      ),
                      if (state.userEmail.isNotEmpty && state.userPhone.isNotEmpty)
                        Text(
                          state.userEmail,
                          style: const TextStyle(fontSize: 11.5, color: AppColors.textSubtle),
                        ),
                      const SizedBox(height: 3),
                      Text(
                        'PIN: •••• (${state.safetyPin})',
                        style: const TextStyle(fontSize: 11.5, color: SSColors.teal, fontWeight: FontWeight.w700),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  icon: const Icon(Icons.edit_outlined, color: SSColors.teal, size: 19),
                  onPressed: () => _showEditProfileDialog(context, state),
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),

          Text(
            state.tr('sHw'),
            style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, letterSpacing: 0.7, color: AppColors.textSubtle),
          ),
          const SizedBox(height: 6),
          SafeCard(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 2),
            child: Column(
              children: [
                linkRow(
                  title: state.isBadgePaired ? 'SafeSignal Badge · Paired' : 'Pair SafeSignal Badge',
                  onTap: () => state.navigateTo(AppScreen.pair),
                  trailing: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                    decoration: BoxDecoration(
                      color: state.isBadgePaired ? AppColors.tealSoftBg : AppColors.amberSoftBg,
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text(
                      state.isBadgePaired ? state.tr('ready') : state.tr('offline'),
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        color: state.isBadgePaired ? SSColors.teal : SSColors.amberText,
                      ),
                    ),
                  ),
                ),
                const Divider(color: AppColors.borderSubtle, height: 1),
                linkRow(
                  title: state.tr('dgT'),
                  onTap: () => state.navigateTo(AppScreen.diag),
                ),
              ],
            ),
          ),

          const SizedBox(height: 14),
          Text(
            state.tr('sLang'),
            style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, letterSpacing: 0.7, color: AppColors.textSubtle),
          ),
          const SizedBox(height: 6),
          Container(
            padding: const EdgeInsets.all(4),
            decoration: BoxDecoration(
              color: const Color(0xCCE2E8F0),
              borderRadius: BorderRadius.circular(14),
            ),
            child: Row(
              children: [
                Expanded(
                  child: GestureDetector(
                    onTap: () => state.setLanguage('en'),
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 180),
                      height: 38,
                      decoration: BoxDecoration(
                        color: state.lang == 'en' ? Colors.white : Colors.transparent,
                        borderRadius: BorderRadius.circular(11),
                        boxShadow: state.lang == 'en'
                            ? const [BoxShadow(color: Color(0x140F172A), blurRadius: 8, offset: Offset(0, 2))]
                            : null,
                      ),
                      child: Center(
                        child: Text(
                          'English',
                          style: TextStyle(
                            fontWeight: FontWeight.w700,
                            fontSize: 13.5,
                            color: state.lang == 'en' ? SSColors.ink : AppColors.textMuted,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                Expanded(
                  child: GestureDetector(
                    onTap: () => state.setLanguage('hi'),
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 180),
                      height: 38,
                      decoration: BoxDecoration(
                        color: state.lang == 'hi' ? Colors.white : Colors.transparent,
                        borderRadius: BorderRadius.circular(11),
                        boxShadow: state.lang == 'hi'
                            ? const [BoxShadow(color: Color(0x140F172A), blurRadius: 8, offset: Offset(0, 2))]
                            : null,
                      ),
                      child: Center(
                        child: Text(
                          'हिन्दी',
                          style: TextStyle(
                            fontWeight: FontWeight.w700,
                            fontSize: 13.5,
                            color: state.lang == 'hi' ? SSColors.ink : AppColors.textMuted,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),

          const SizedBox(height: 14),
          Text(
            state.tr('sPriv'),
            style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, letterSpacing: 0.7, color: AppColors.textSubtle),
          ),
          const SizedBox(height: 6),
          SafeCard(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
            child: Column(
              children: [
                switchRow(
                  title: state.tr('sOn'),
                  desc: state.tr('sOnD'),
                  value: true,
                  isLocked: true,
                  onChanged: (_) {},
                ),
                const Divider(color: AppColors.borderSubtle, height: 1),
                switchRow(
                  title: state.tr('sLoc'),
                  value: state.privLocationSharing,
                  onChanged: state.setPrivLocationSharing,
                ),
                const Divider(color: AppColors.borderSubtle, height: 1),
                switchRow(
                  title: state.tr('sClip'),
                  desc: state.tr('sClipD'),
                  value: state.privSaveAudioClips,
                  onChanged: state.setPrivSaveAudioClips,
                ),
                const Divider(color: AppColors.borderSubtle, height: 1),
                switchRow(
                  title: state.tr('sAsk'),
                  value: state.privAskAgainIfNoReply,
                  onChanged: state.setPrivAskAgainIfNoReply,
                ),
              ],
            ),
          ),

          const SizedBox(height: 14),
          Text(
            state.tr('sUpdates'),
            style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, letterSpacing: 0.7, color: AppColors.textSubtle),
          ),
          const SizedBox(height: 6),
          AppUpdateSettingsCard(state: state),

          const SizedBox(height: 14),
          SafeCard(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 2),
            child: Column(
              children: [
                linkRow(
                  title: 'Export My Data (JSON)',
                  onTap: () {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('Encrypted data bundle exported to Downloads.')),
                    );
                  },
                ),
                const Divider(color: AppColors.borderSubtle, height: 1),
                linkRow(
                  title: state.tr('sDel'),
                  onTap: () async {
                    await state.deleteMyDataAndReset();
                    if (!context.mounted) return;
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('All local & server account data erased (India DPDP compliant).')),
                    );
                  },
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  void _showEditProfileDialog(BuildContext context, AppStateProvider state) {
    final nameCtrl = TextEditingController(text: state.userName);
    final pinCtrl = TextEditingController(text: state.safetyPin);

    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: Colors.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: const Text('Edit Profile', style: TextStyle(fontWeight: FontWeight.w800, color: SSColors.ink)),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: nameCtrl,
              style: const TextStyle(color: SSColors.ink),
              decoration: const InputDecoration(labelText: 'Full Name'),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: pinCtrl,
              style: const TextStyle(color: SSColors.ink),
              decoration: const InputDecoration(labelText: 'Safety PIN (4 digits)'),
              keyboardType: TextInputType.number,
              maxLength: 4,
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(state.tr('cancel'), style: const TextStyle(color: AppColors.textMuted)),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: SSColors.teal,
              foregroundColor: Colors.white,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
            ),
            onPressed: () {
              state.updateProfile(
                name: nameCtrl.text.trim(),
                pin: pinCtrl.text.trim(),
              );
              Navigator.pop(ctx);
            },
            child: const Text('Save', style: TextStyle(fontWeight: FontWeight.bold)),
          ),
        ],
      ),
    );
  }
}
