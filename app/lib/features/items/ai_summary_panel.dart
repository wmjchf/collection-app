import 'package:flutter/material.dart';
import 'package:super_collection/features/items/ai_meta_models.dart';
import 'package:super_collection/features/items/ai_scholar_copy.dart';
import 'package:super_collection/core/ui/app_colors.dart';

/// 阅读页正文下方：AI 解读 loading / 结果 / 失败
class AiSummaryPanel extends StatelessWidget {
  const AiSummaryPanel({
    super.key,
    required this.summaryMeta,
    this.onRetry,
    this.isPro = false,
  });

  final AiSummaryMeta summaryMeta;
  final VoidCallback? onRetry;
  final bool isPro;


  @override
  Widget build(BuildContext context) {
    final meta = summaryMeta;
    if (meta.status == 'none' || meta.status == 'skipped') {
      return const SizedBox.shrink();
    }

    if (meta.isPending) {
      return Padding(
        padding: const EdgeInsets.only(top: 12),
        child: _SummaryLoadingCard(
          awaitTranscript: meta.awaitTranscript,
          isPro: isPro,
        ),
      );
    }

    if (meta.isFailed) {
      final err = (meta.error ?? '').trim();
      return Padding(
        padding: const EdgeInsets.only(top: 12),
        child: _AiCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'AI 解读',
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                  color: AppColors.of(context).text,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                err.isEmpty ? 'AI 解读生成失败' : 'AI 解读失败：$err',
                style: TextStyle(
                  fontSize: 13,
                  color: AppColors.of(context).muted,
                  height: 1.4,
                ),
              ),
              if (onRetry != null) ...[
                const SizedBox(height: 10),
                GestureDetector(
                  onTap: onRetry,
                  child: Text(
                    '重试',
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                      color: AppColors.of(context).blue,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      );
    }

    if (!meta.hasText) return const SizedBox.shrink();

    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: _AiCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    'AI 解读',
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                      color: AppColors.of(context).text,
                    ),
                  ),
                ),
                if (onRetry != null)
                  GestureDetector(
                    onTap: onRetry,
                    child: Icon(
                      Icons.refresh_rounded,
                      size: 20,
                      color: AppColors.of(context).muted,
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 10),
            Text(
              meta.text!.trim(),
              style: TextStyle(
                fontSize: 15,
                color: AppColors.of(context).text,
                height: 1.65,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _AiCard extends StatelessWidget {
  const _AiCard({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
      decoration: BoxDecoration(
        color: AppColors.of(context).inputBg,
        borderRadius: BorderRadius.circular(12),
      ),
      child: child,
    );
  }
}

class _SummaryLoadingCard extends StatelessWidget {
  const _SummaryLoadingCard({
    this.awaitTranscript = false,
    this.isPro = false,
  });

  final bool awaitTranscript;
  final bool isPro;

  @override
  Widget build(BuildContext context) {
    final label = awaitTranscript
        ? '文稿生成完成后生成 AI 解读…'
        : aiScholarGeneratingLabel('解读', isPro: isPro);
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
      decoration: BoxDecoration(
        color: AppColors.of(context).inputBg,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: [
          SizedBox(
            width: 18,
            height: 18,
            child: CircularProgressIndicator(
              strokeWidth: 2,
              color: AppColors.of(context).blue.withValues(alpha: 0.85),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              label,
              style: TextStyle(
                fontSize: 14,
                color: AppColors.of(context).muted.withValues(alpha: 0.85),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
