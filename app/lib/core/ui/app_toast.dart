import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:super_collection/core/ui/app_colors.dart';

/// 全 App 统一底部悬浮 Toast（对齐 Figma 公共 Toast）
class AppToast {
  AppToast._();

  /// 平板 / 宽屏上限，避免通栏拉伸
  static const _maxWidth = 420.0;

  static OverlayEntry? _entry;
  static Timer? _hideTimer;

  /// 普通提示；[loading] 为 true 时显示转圈，并默认常驻直到 [hide]。
  static void show(
    BuildContext context,
    String message, {
    bool loading = false,
    Duration? duration,
    String? actionLabel,
    VoidCallback? onAction,
  }) {
    hide(context);

    final overlay = Overlay.maybeOf(context, rootOverlay: true);
    if (overlay == null) {
      _showSnackBarFallback(
        context,
        message,
        loading: loading,
        duration: duration,
        actionLabel: actionLabel,
        onAction: onAction,
      );
      return;
    }

    final resolvedDuration = duration ??
        (loading ? const Duration(days: 1) : const Duration(seconds: 2));

    _entry = OverlayEntry(
      builder: (ctx) {
        // 注册 InheritedWidget 依赖，键盘高度变化时重建；数值仍从 View 读取
        //（Scaffold / sheet 子树常把 MediaQuery.viewInsets 清零）。
        MediaQuery.viewInsetsOf(ctx);
        final data = MediaQueryData.fromView(View.of(ctx));
        final bottomInset = data.padding.bottom + data.viewInsets.bottom;
        final maxW = math.min(_maxWidth, data.size.width - 48);
        return Align(
          alignment: Alignment.bottomCenter,
          child: Padding(
            padding: EdgeInsets.fromLTRB(24, 0, 24, 16 + bottomInset),
            child: ConstrainedBox(
              constraints: BoxConstraints(maxWidth: maxW),
              child: _ToastPill(
                message: message,
                loading: loading,
                actionLabel: actionLabel,
                onAction: onAction == null
                    ? null
                    : () {
                        hide(context);
                        onAction();
                      },
              ),
            ),
          ),
        );
      },
    );
    overlay.insert(_entry!);

    if (!loading) {
      _hideTimer = Timer(resolvedDuration, () => hide(context));
    }
  }

  static void _showSnackBarFallback(
    BuildContext context,
    String message, {
    required bool loading,
    Duration? duration,
    String? actionLabel,
    VoidCallback? onAction,
  }) {
    final messenger = ScaffoldMessenger.maybeOf(context);
    if (messenger == null) return;

    final data = MediaQueryData.fromView(View.of(context));
    final bottomInset = data.padding.bottom + data.viewInsets.bottom;
    final maxW = math.min(_maxWidth, data.size.width - 48);
    messenger.showSnackBar(
      SnackBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        behavior: SnackBarBehavior.floating,
        margin: EdgeInsets.fromLTRB(24, 0, 24, 16 + bottomInset),
        padding: EdgeInsets.zero,
        duration: duration ??
            (loading ? const Duration(days: 1) : const Duration(seconds: 2)),
        dismissDirection:
            loading ? DismissDirection.none : DismissDirection.down,
        content: Center(
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: maxW),
            child: _ToastPill(
              message: message,
              loading: loading,
              actionLabel: actionLabel,
              onAction: onAction == null
                  ? null
                  : () {
                      messenger.hideCurrentSnackBar();
                      onAction();
                    },
            ),
          ),
        ),
      ),
    );
  }

  static void loading(BuildContext context, String message) {
    show(context, message, loading: true);
  }

  static void hide(BuildContext context) {
    _hideTimer?.cancel();
    _hideTimer = null;
    _entry?.remove();
    _entry = null;
    ScaffoldMessenger.maybeOf(context)?.hideCurrentSnackBar();
  }
}

class _ToastPill extends StatelessWidget {
  const _ToastPill({
    required this.message,
    required this.loading,
    this.actionLabel,
    this.onAction,
  });

  final String message;
  final bool loading;
  final String? actionLabel;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    final dark = Theme.of(context).brightness == Brightness.dark;
    final bg = dark ? c.card : AppColors.light.text;
    final fg = dark ? c.text : Colors.white;
    return Material(
      color: bg,
      elevation: 8,
      shadowColor: Colors.black.withValues(alpha: 0.25),
      borderRadius: BorderRadius.circular(22),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            if (loading) ...[
              SizedBox(
                width: 16,
                height: 16,
                child: CircularProgressIndicator(
                  strokeWidth: 2.4,
                  color: fg,
                ),
              ),
              const SizedBox(width: 10),
            ],
            Flexible(
              child: Text(
                message,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w500,
                  color: fg,
                  height: 1.2,
                ),
              ),
            ),
            if (actionLabel != null && onAction != null) ...[
              const SizedBox(width: 12),
              GestureDetector(
                onTap: onAction,
                child: Text(
                  actionLabel!,
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                    color: c.blue,
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
