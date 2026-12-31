import 'package:flutter/material.dart';
import 'package:super_collection/core/ui/app_colors.dart';
import 'package:super_collection/core/ui/parse_progress_controller.dart';

/// 底部解析进度条（不确定进度，贴在底栏上方）
class ParseProgressBanner extends StatelessWidget {
  const ParseProgressBanner({super.key, required this.controller});

  final ParseProgressController controller;

  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        if (!controller.isVisible) return const SizedBox.shrink();

        final phase = controller.phase;
        final accent = switch (phase) {
          ParseProgressPhase.success => c.ok,
          ParseProgressPhase.failed => c.danger,
          _ => c.blue,
        };
        final border = switch (phase) {
          ParseProgressPhase.success => c.okSoft,
          ParseProgressPhase.failed => c.dangerSoft,
          _ => c.blueSoft,
        };

        return Material(
          color: c.card,
          elevation: 8,
          shadowColor: Colors.black.withValues(alpha: 0.14),
          borderRadius: BorderRadius.circular(14),
          child: Container(
            padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: border),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  controller.title,
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                    color: phase == ParseProgressPhase.running
                        ? c.text
                        : accent,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  controller.subtitle,
                  style: TextStyle(fontSize: 12, color: c.muted),
                ),
                const SizedBox(height: 10),
                ClipRRect(
                  borderRadius: BorderRadius.circular(3),
                  child: LinearProgressIndicator(
                    // null = 不确定进度动画
                    value: phase == ParseProgressPhase.running ? null : 1,
                    minHeight: 6,
                    backgroundColor: c.skeleton,
                    color: accent,
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
