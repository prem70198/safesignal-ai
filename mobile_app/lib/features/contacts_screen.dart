import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../providers/app_state_provider.dart';
import '../core/models/contact.dart';
import '../core/theme/app_theme.dart';
import '../core/widgets/safe_button.dart';
import '../core/widgets/safe_card.dart';

class ContactsScreen extends StatelessWidget {
  const ContactsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppStateProvider>();
    final isInitialFlow = !state.isOnboarded;

    return Padding(
      padding: EdgeInsets.fromLTRB(20, isInitialFlow ? 24 : 16, 20, isInitialFlow ? 20 : 78),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (isInitialFlow) ...[
            IconButton(
              onPressed: () => state.navigateTo(AppScreen.profile),
              icon: const Icon(Icons.arrow_back_rounded, color: SSColors.ink, size: 20),
              style: IconButton.styleFrom(
                backgroundColor: Colors.white.withValues(alpha: 0.9),
                side: const BorderSide(color: AppColors.borderSubtle),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                fixedSize: const Size(40, 40),
              ),
            ),
            const SizedBox(height: 12),
          ],
          Text(
            state.tr('cT'),
            style: Theme.of(context).textTheme.displayMedium,
          ),
          const SizedBox(height: 4),
          Text(
            state.tr('cD'),
            style: const TextStyle(fontSize: 14, color: AppColors.textMuted),
          ),
          const SizedBox(height: 14),
          Expanded(
            child: ListView.separated(
              physics: const BouncingScrollPhysics(),
              itemCount: state.contacts.length,
              separatorBuilder: (_, _) => const SizedBox(height: 8),
              itemBuilder: (context, index) {
                final c = state.contacts[index];
                return SafeCard(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                  onTap: () => state.setPrimaryContact(c.id),
                  child: Row(
                    children: [
                      Container(
                        width: 40,
                        height: 40,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: c.isCampusSecurity ? AppColors.skySoftBg : AppColors.lavenderSoftBg,
                        ),
                        child: Center(
                          child: Text(
                            c.initial,
                            style: TextStyle(
                              fontSize: 15.5,
                              fontWeight: FontWeight.w800,
                              color: c.isCampusSecurity ? SSColors.cyan : SSColors.lavender,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              c.name,
                              style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: SSColors.ink),
                            ),
                            const SizedBox(height: 1),
                            Text(
                              '${state.tr(c.relationshipKey)} · ${c.phone}',
                              style: const TextStyle(fontSize: 12.5, color: AppColors.textMuted),
                            ),
                          ],
                        ),
                      ),
                      IconButton(
                        tooltip: 'Test Alert',
                        icon: const Icon(Icons.notifications_active_outlined, color: SSColors.teal, size: 19),
                        onPressed: () {
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: Text('Test alert simulated to ${c.name}'),
                              duration: const Duration(seconds: 1),
                            ),
                          );
                        },
                      ),
                      if (c.isCampusSecurity)
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
                          decoration: BoxDecoration(
                            color: AppColors.skySoftBg,
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: const Text(
                            'CAMPUS',
                            style: TextStyle(
                              color: Color(0xFF0284C7),
                              fontSize: 10.5,
                              fontWeight: FontWeight.w800,
                              letterSpacing: 0.4,
                            ),
                          ),
                        )
                      else if (c.isPrimary)
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
                          decoration: BoxDecoration(
                            color: AppColors.tealSoftBg,
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: Text(
                            state.tr('prim'),
                            style: const TextStyle(
                              color: SSColors.teal,
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                    ],
                  ),
                );
              },
            ),
          ),
          const SizedBox(height: 10),
          InkWell(
            borderRadius: BorderRadius.circular(SSRadius.button),
            onTap: () => _showAddContactDialog(context, state),
            child: Container(
              height: 46,
              width: double.infinity,
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.85),
                borderRadius: BorderRadius.circular(SSRadius.button),
                border: Border.all(color: SSColors.teal.withValues(alpha: 0.55), width: 1.3),
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  const Icon(Icons.add_rounded, color: SSColors.teal, size: 19),
                  const SizedBox(width: 6),
                  Text(
                    state.tr('addC'),
                    style: const TextStyle(
                      color: SSColors.teal,
                      fontSize: 14.5,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ],
              ),
            ),
          ),
          if (isInitialFlow) ...[
            const SizedBox(height: 10),
            SafeButton(
              height: 48,
              label: state.tr('finish'),
              onPressed: () => state.completeOnboarding(),
            ),
          ],
        ],
      ),
    );
  }

  void _showAddContactDialog(BuildContext context, AppStateProvider state) {
    final nameCtrl = TextEditingController();
    final phoneCtrl = TextEditingController();
    const String relation = 'fri';
    String? dialogError;

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          backgroundColor: Colors.white,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
          title: Text(state.tr('addC'), style: const TextStyle(fontWeight: FontWeight.w800, color: SSColors.ink)),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TextField(
                controller: nameCtrl,
                style: const TextStyle(color: SSColors.ink),
                decoration: const InputDecoration(
                  labelText: 'Name',
                  hintText: 'Enter contact name',
                ),
                onChanged: (_) {
                  if (dialogError != null) setDialogState(() => dialogError = null);
                },
              ),
              const SizedBox(height: 10),
              TextField(
                controller: phoneCtrl,
                style: const TextStyle(color: SSColors.ink),
                decoration: const InputDecoration(
                  labelText: 'Phone',
                  hintText: 'Enter 10-digit mobile number',
                ),
                keyboardType: TextInputType.phone,
                onChanged: (_) {
                  if (dialogError != null) setDialogState(() => dialogError = null);
                },
              ),
              if (dialogError != null) ...[
                const SizedBox(height: 10),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                  decoration: BoxDecoration(
                    color: AppColors.emergencySoftBg,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: SSColors.emergency.withValues(alpha: 0.6), width: 1.2),
                  ),
                  child: Text(
                    dialogError!,
                    style: const TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                      color: Color(0xFFBE123C),
                    ),
                  ),
                ),
              ],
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
                final cleanName = nameCtrl.text.trim();
                final digits = phoneCtrl.text.replaceAll(RegExp(r'[^\d]'), '');
                if (cleanName.isEmpty) {
                  setDialogState(() => dialogError = 'Enter contact full name.');
                  return;
                }
                if (digits.length < 10) {
                  setDialogState(() => dialogError = 'Enter a valid 10-digit mobile number.');
                  return;
                }
                state.addContact(
                  TrustedContact(
                    id: DateTime.now().millisecondsSinceEpoch.toString(),
                    name: cleanName,
                    phone: phoneCtrl.text.trim(),
                    relationshipKey: relation,
                  ),
                );
                Navigator.pop(ctx);
              },
              child: const Text('Add', style: TextStyle(fontWeight: FontWeight.bold)),
            ),
          ],
        ),
      ),
    );
  }
}
