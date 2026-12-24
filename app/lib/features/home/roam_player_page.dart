import 'dart:async';

import 'package:flutter/material.dart';
import 'package:super_collection/core/analytics/screen_dwell_tracker.dart';
import 'package:super_collection/core/network/api_client.dart';
import 'package:super_collection/core/ui/app_bottom_sheet.dart';
import 'package:super_collection/core/ui/app_toast.dart';
import 'package:super_collection/features/home/roam_models.dart';
import 'package:super_collection/features/home/roam_mute.dart';
import 'package:super_collection/features/home/roam_open.dart';
import 'package:super_collection/features/home/widgets/roam_quote_card.dart';
import 'package:super_collection/features/items/items_repository.dart';

/// 弹层只展示单条全文（不再回顾 / 点开原文）；滑换在首页叠卡完成。
Future<RoamDetailResult?> showRoamQuoteDetail(
  BuildContext context, {
  required RoamSnippet snippet,
}) async {
  return showGeneralDialog<RoamDetailResult>(
    context: context,
    barrierDismissible: true,
    barrierLabel: '关闭',
    barrierColor: Colors.transparent,
    pageBuilder: (ctx, _, _) => RoamQuoteDetailPage(snippet: snippet),
    transitionBuilder: (ctx, animation, _, child) {
      return FadeTransition(
        opacity: animation,
        child: SlideTransition(
          position: Tween<Offset>(
            begin: const Offset(0, 0.04),
            end: Offset.zero,
          ).animate(CurvedAnimation(
            parent: animation,
            curve: Curves.easeOutCubic,
          )),
          child: child,
        ),
      );
    },
  );
}

enum RoamDetailResult { muted }

class RoamQuoteDetailPage extends StatefulWidget {
  const RoamQuoteDetailPage({super.key, required this.snippet});

  final RoamSnippet snippet;

  @override
  State<RoamQuoteDetailPage> createState() => _RoamQuoteDetailPageState();
}

class _RoamQuoteDetailPageState extends State<RoamQuoteDetailPage>
    with ScreenDwellMixin {
  final _items = ItemsRepository();
  bool _muting = false;

  @override
  String get dwellScreen => AnalyticsScreens.roamPlayer;

  Future<void> _openSource() async {
    try {
      await openRoamSnippet(
        context,
        widget.snippet,
        itemsRepository: _items,
      );
    } on ApiException catch (e) {
      if (!mounted) return;
      AppToast.show(context, e.message);
    } catch (_) {
      if (!mounted) return;
      AppToast.show(context, '打开失败');
    }
  }

  Future<void> _openItem() async {
    try {
      await openRoamItemReading(
        context,
        widget.snippet,
        itemsRepository: _items,
      );
    } on ApiException catch (e) {
      if (!mounted) return;
      AppToast.show(context, e.message);
    } catch (_) {
      if (!mounted) return;
      AppToast.show(context, '打开失败');
    }
  }

  Future<void> _mute() async {
    if (_muting) return;
    _muting = true;
    await RoamMute.mute(widget.snippet.id);
    if (!mounted) return;
    Navigator.of(context).pop(RoamDetailResult.muted);
  }

  @override
  Widget build(BuildContext context) {
    final pad = MediaQuery.paddingOf(context);
    final size = MediaQuery.sizeOf(context);
    final maxH = (size.height - pad.top - pad.bottom - 56)
        .clamp(200.0, size.height * 0.78);

    return Material(
      type: MaterialType.transparency,
      child: Stack(
        fit: StackFit.expand,
        clipBehavior: Clip.none,
        children: [
          Positioned.fill(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => Navigator.of(context).maybePop(),
              child: const ColoredBox(color: kAppBottomSheetBarrierColor),
            ),
          ),
          Positioned.fill(
            child: Padding(
              padding: EdgeInsets.fromLTRB(
                20,
                pad.top + 28,
                20,
                pad.bottom + 28,
              ),
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final w = constraints.maxWidth;
                  final h = RoamQuoteCard.estimatePopupHeight(
                    widget.snippet,
                    w,
                  ).clamp(168.0, maxH);
                  return Align(
                    alignment: Alignment.bottomCenter,
                    child: SizedBox(
                      width: w,
                      height: h,
                      child: RoamQuoteCard(
                        snippet: widget.snippet,
                        showMeta: true,
                        elevation: 12,
                        scrollBody: true,
                        onTap: () => unawaited(_openSource()),
                        onTitleTap: () => unawaited(_openItem()),
                        onMute: () => unawaited(_mute()),
                      ),
                    ),
                  );
                },
              ),
            ),
          ),
        ],
      ),
    );
  }
}
