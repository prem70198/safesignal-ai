import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../providers/app_state_provider.dart';
import '../theme/app_theme.dart';

class BottomNavBar extends StatelessWidget {
  const BottomNavBar({super.key});

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppStateProvider>();
    final currentTab = state.currentTab;

    Widget navItem({
      required String label,
      required IconData icon,
      required AppTab tab,
      required bool isActive,
    }) {
      final color = isActive ? SSColors.teal : AppColors.textSubtle;
      return Expanded(
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: () => state.switchTab(tab),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              // Active top bar indicator inspired by clean pastel light UI
              AnimatedContainer(
                duration: const Duration(milliseconds: 200),
                width: isActive ? 28 : 0,
                height: 3,
                margin: const EdgeInsets.only(bottom: 7),
                decoration: BoxDecoration(
                  color: isActive ? SSColors.teal : Colors.transparent,
                  borderRadius: BorderRadius.circular(999),
                ),
              ),
              Icon(icon, color: color, size: 21),
              const SizedBox(height: 2),
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: color,
                    fontSize: 11.5,
                    height: 1.15,
                    fontWeight: isActive ? FontWeight.w700 : FontWeight.w500,
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    }

    return Container(
      height: 68,
      padding: const EdgeInsets.only(bottom: 6, left: 6, right: 6),
      decoration: const BoxDecoration(
        color: Color(0xF5FFFFFF),
        border: Border(
          top: BorderSide(color: Color(0xFFE2E8F0), width: 1),
        ),
        boxShadow: [
          BoxShadow(
            color: Color(0x0D0F172A),
            blurRadius: 14,
            offset: Offset(0, -4),
          ),
        ],
      ),
      child: Row(
        children: [
          navItem(
            label: state.tr('tabHome'),
            icon: Icons.shield_rounded,
            tab: AppTab.home,
            isActive: currentTab == AppTab.home,
          ),
          navItem(
            label: state.tr('tabContacts'),
            icon: Icons.people_alt_rounded,
            tab: AppTab.contacts,
            isActive: currentTab == AppTab.contacts,
          ),
          navItem(
            label: state.tr('tabActivity'),
            icon: Icons.history_rounded,
            tab: AppTab.activity,
            isActive: currentTab == AppTab.activity,
          ),
          navItem(
            label: state.tr('tabMe'),
            icon: Icons.person_rounded,
            tab: AppTab.me,
            isActive: currentTab == AppTab.me,
          ),
        ],
      ),
    );
  }
}
