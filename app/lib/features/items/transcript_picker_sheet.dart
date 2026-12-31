import 'package:flutter/material.dart';
import 'package:super_collection/core/ui/app_bottom_sheet.dart';
import 'package:super_collection/core/ui/app_orientation.dart';
import 'package:super_collection/features/items/transcript_models.dart';
import 'package:super_collection/core/ui/app_colors.dart';

Future<TranscriptTarget?> showTranscriptPickerSheet(
  BuildContext context, {
  required List<TranscriptTarget> targets,
}) {
  return showAppBottomSheet<TranscriptTarget>(
    context: context,
    barrierColor: const Color(0x66000000),
    padding: EdgeInsets.zero,
    includeSafeArea: false,
    builder: (context) => _TranscriptPickerSheet(targets: targets),
  );
}

class _TranscriptPickerSheet extends StatelessWidget {
  const _TranscriptPickerSheet({required this.targets});

  final List<TranscriptTarget> targets;


  @override
  Widget build(BuildContext context) {
    final tablet = AppOrientation.isTablet(context);
    final radius = tablet
        ? BorderRadius.circular(16)
        : const BorderRadius.vertical(top: Radius.circular(16));

    return Material(
      color: AppColors.of(context).card,
      borderRadius: radius,
      clipBehavior: Clip.antiAlias,
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Center(
                child: Container(
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(
                    color: AppColors.of(context).line,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              const SizedBox(height: 16),
              Row(
                children: [
                  Text(
                    '选择要生成文稿的内容',
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w600,
                      color: AppColors.of(context).text,
                    ),
                  ),
                  const Spacer(),
                  GestureDetector(
                    onTap: () => Navigator.pop(context),
                    child: Text(
                      '取消',
                      style: TextStyle(fontSize: 14, color: AppColors.of(context).muted),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Text(
                '本篇含 ${targets.length} 段视频，请选择要生成文稿的内容',
                style: TextStyle(fontSize: 13, color: AppColors.of(context).muted, height: 1.4),
              ),
              const SizedBox(height: 16),
              ...targets.map((t) => Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: _TargetRow(
                      target: t,
                      onTap: () => Navigator.pop(context, t),
                    ),
                  )),
            ],
          ),
        ),
      ),
    );
  }
}

class _TargetRow extends StatelessWidget {
  const _TargetRow({required this.target, required this.onTap});

  final TranscriptTarget target;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: AppColors.of(context).inputBg,
      borderRadius: BorderRadius.circular(10),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(10),
        child: Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: AppColors.of(context).line),
          ),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
          child: Row(
            children: [
              Container(
                width: 32,
                height: 32,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: AppColors.of(context).card,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Icon(
                  Icons.play_arrow_rounded,
                  size: 22,
                  color: AppColors.of(context).blue,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  target.label,
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                    color: AppColors.of(context).text,
                  ),
                ),
              ),
              Icon(
                Icons.chevron_right_rounded,
                size: 22,
                color: AppColors.of(context).muted,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
