import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../providers/app_state_provider.dart';
import '../core/models/audit_item.dart';
import '../core/theme/app_theme.dart';
import '../core/widgets/safe_card.dart';

class HistoryScreen extends StatelessWidget {
  const HistoryScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppStateProvider>();
    final filter = state.historyFilter;

    final allItems = [
      const AuditItem(id: '1', titleKey: 'h1', subtitleKey: 'h1s', type: ActivityType.alerts, isToday: true),
      const AuditItem(id: '2', titleKey: 'h2', subtitleKey: 'h2s', type: ActivityType.all, isToday: true),
      const AuditItem(id: '3', titleKey: 'h3', subtitleKey: 'h3s', type: ActivityType.device, isToday: true),
      const AuditItem(id: '4', titleKey: 'h4', subtitleKey: 'h4s', type: ActivityType.alerts, isToday: false),
      const AuditItem(id: '5', titleKey: 'h5', subtitleKey: 'h5s', type: ActivityType.device, isToday: false),
    ];

    final filteredItems = allItems.where((item) {
      if (filter == ActivityType.all) return true;
      return item.type == filter;
    }).toList();

    Widget filterChip(String labelKey, ActivityType type) {
      final active = filter == type;
      return GestureDetector(
        onTap: () => state.setHistoryFilter(type),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          height: 34,
          padding: const EdgeInsets.symmetric(horizontal: 16),
          decoration: BoxDecoration(
            color: active ? Colors.white : Colors.transparent,
            borderRadius: BorderRadius.circular(999),
            boxShadow: active
                ? const [BoxShadow(color: Color(0x140F172A), blurRadius: 8, offset: Offset(0, 2))]
                : null,
          ),
          child: Center(
            child: Text(
              state.tr(labelKey),
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w700,
                color: active ? SSColors.ink : AppColors.textMuted,
              ),
            ),
          ),
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 78),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                state.tr('tabActivity'),
                style: Theme.of(context).textTheme.displayMedium,
              ),
              IconButton(
                icon: const Icon(Icons.share_outlined, color: SSColors.teal, size: 21),
                tooltip: 'Share Audit Report',
                onPressed: () {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('Safety audit report PDF exported and shared.')),
                  );
                },
              ),
            ],
          ),
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.all(4),
            decoration: BoxDecoration(
              color: const Color(0xCCE2E8F0),
              borderRadius: BorderRadius.circular(999),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                filterChip('fAll', ActivityType.all),
                const SizedBox(width: 4),
                filterChip('fAl', ActivityType.alerts),
                const SizedBox(width: 4),
                filterChip('fDev', ActivityType.device),
              ],
            ),
          ),
          const SizedBox(height: 14),
          Expanded(
            child: ListView.separated(
              physics: const BouncingScrollPhysics(),
              itemCount: filteredItems.length,
              separatorBuilder: (_, _) => const SizedBox(height: 8),
              itemBuilder: (context, index) {
                final item = filteredItems[index];
                final isAlert = item.type == ActivityType.alerts;
                final isDevice = item.type == ActivityType.device;
                return SafeCard(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                  child: Row(
                    children: [
                      Container(
                        width: 38,
                        height: 38,
                        decoration: BoxDecoration(
                          color: isAlert
                              ? AppColors.amberSoftBg
                              : (isDevice ? AppColors.skySoftBg : AppColors.tealSoftBg),
                          borderRadius: BorderRadius.circular(11),
                        ),
                        child: Icon(
                          isAlert
                              ? Icons.campaign_rounded
                              : (isDevice ? Icons.memory_rounded : Icons.check_circle_outline_rounded),
                          color: isAlert
                              ? SSColors.amberText
                              : (isDevice ? const Color(0xFF0284C7) : SSColors.teal),
                          size: 19,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              state.tr(item.titleKey),
                              style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700, color: SSColors.ink),
                            ),
                            const SizedBox(height: 1),
                            Text(
                              state.tr(item.subtitleKey),
                              style: const TextStyle(fontSize: 12.5, color: AppColors.textMuted),
                            ),
                          ],
                        ),
                      ),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                        decoration: BoxDecoration(
                          color: isAlert ? AppColors.amberSoftBg : AppColors.tealSoftBg,
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: Text(
                          isAlert ? 'Tested' : 'Verified',
                          style: TextStyle(
                            fontSize: 10.5,
                            fontWeight: FontWeight.w700,
                            color: isAlert ? SSColors.amberText : SSColors.teal,
                          ),
                        ),
                      ),
                    ],
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}
