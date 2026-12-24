import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../providers/app_state_provider.dart';
import '../core/theme/app_theme.dart';
import '../core/widgets/safe_button.dart';
import '../core/widgets/safe_card.dart';

class PracticeModeScreen extends StatelessWidget {
  const PracticeModeScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppStateProvider>();

    return SingleChildScrollView(
      physics: const BouncingScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(22, 50, 22, 28),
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
          const SizedBox(height: 20),
          Text(
            state.tr('prcT'),
            style: Theme.of(context).textTheme.displayMedium,
          ),
          const SizedBox(height: 8),
          Text(
            state.tr('prcD'),
            style: const TextStyle(fontSize: 15, color: AppColors.textMuted),
          ),
          const SizedBox(height: 16),
          // Practice reassurance banner
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            decoration: BoxDecoration(
              color: AppColors.tealSoftBg,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: AppColors.teal.withValues(alpha: 0.4)),
            ),
            child: Row(
              children: [
                const Icon(Icons.shield_outlined, color: AppColors.tealLight, size: 22),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    state.tr('prcB'),
                    style: const TextStyle(
                      color: AppColors.tealLight,
                      fontWeight: FontWeight.w700,
                      fontSize: 14,
                      height: 1.4,
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 20),
          // Option 1 & Option 2 Cards
          SafeCard(
            padding: const EdgeInsets.all(14),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: 32,
                  height: 32,
                  decoration: const BoxDecoration(
                    shape: BoxShape.circle,
                    color: AppColors.tealSoftBg,
                  ),
                  child: const Center(
                    child: Text('1', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 14, color: SSColors.teal)),
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        state.tr('prc1'),
                        style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: SSColors.ink),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        state.tr('prc1d'),
                        style: const TextStyle(fontSize: 13, color: AppColors.textMuted, height: 1.4),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 10),
          SafeCard(
            padding: const EdgeInsets.all(14),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: 32,
                  height: 32,
                  decoration: const BoxDecoration(
                    shape: BoxShape.circle,
                    color: AppColors.tealSoftBg,
                  ),
                  child: const Center(
                    child: Text('2', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 14, color: SSColors.teal)),
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        state.tr('prc2'),
                        style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: SSColors.ink),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        state.tr('prc2d'),
                        style: const TextStyle(fontSize: 13, color: AppColors.textMuted, height: 1.4),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 24),
          SafeButton(
            label: state.tr('prc2'),
            onPressed: () => state.startPractice(true),
          ),
          const SizedBox(height: 10),
          SafeButton(
            label: state.tr('prc1'),
            type: SafeButtonType.secondary,
            onPressed: () => state.startPractice(false),
          ),
          const SizedBox(height: 8),
          Center(
            child: TextButton(
              onPressed: () => state.navigateTo(AppScreen.home),
              child: Text(
                state.tr('prcExit'),
                style: const TextStyle(color: AppColors.textMuted, fontSize: 15, fontWeight: FontWeight.w600),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
