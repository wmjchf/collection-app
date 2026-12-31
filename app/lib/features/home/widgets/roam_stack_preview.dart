import 'package:flutter/material.dart';
import 'package:super_collection/features/home/roam_models.dart';
import 'package:super_collection/features/home/widgets/roam_quote_card.dart';
import 'package:super_collection/features/home/widgets/roam_swipe_card.dart';
import 'package:super_collection/core/ui/app_colors.dart';

/// 首页叠卡：滑动手势与层级对齐原漫游弹层牌组。
class RoamStackPreview extends StatefulWidget {
  const RoamStackPreview({
    super.key,
    required this.items,
    required this.onOpenFull,
    required this.onOpenItem,
    required this.onSwiped,
    this.swipeGen = 0,
    this.height = defaultHeight,
  });

  final List<RoamSnippet> items;
  /// 父级每次换卡递增，保证循环到同一张时也会重建手势层
  final int swipeGen;
  final ValueChanged<RoamSnippet> onOpenFull;
  final ValueChanged<RoamSnippet> onOpenItem;
  final void Function(RoamSnippet snippet, RoamSwipeDir dir) onSwiped;
  final double height;

  /// 空态占位与有数据叠卡共用此高度，避免切换抖动
  static const defaultHeight = 196.0;

  @override
  State<RoamStackPreview> createState() => _RoamStackPreviewState();
}

class _RoamStackPreviewState extends State<RoamStackPreview> {
  double _progress = 0;
  Key _swipeKey = UniqueKey();

  String? get _frontId =>
      widget.items.isEmpty ? null : widget.items.first.id;

  @override
  void didUpdateWidget(RoamStackPreview oldWidget) {
    super.didUpdateWidget(oldWidget);
    final oldId =
        oldWidget.items.isEmpty ? null : oldWidget.items.first.id;
    if (oldId != _frontId || oldWidget.swipeGen != widget.swipeGen) {
      _progress = 0;
      _swipeKey = UniqueKey();
    }
  }

  Widget _cardAt(
    RoamSnippet snippet, {
    required double elevation,
    bool showMeta = true,
  }) {
    return RoamQuoteCard(
      snippet: snippet,
      // 固定卡高内最多约 7 行，超长省略号提示点开全文
      maxLines: showMeta ? 7 : 4,
      showMeta: showMeta,
      elevation: elevation,
      fillHeight: true,
      onTitleTap: showMeta ? () => widget.onOpenItem(snippet) : null,
    );
  }

  @override
  Widget build(BuildContext context) {
    final items = widget.items;
    if (items.isEmpty) return SizedBox(height: widget.height);

    // 与弹层牌组同一套：peek / side / 后层空壳 / 下一张 scale / 前卡飞出
    const peekStep = 10.0;
    const sideStep = 12.0;
    const topReserve = peekStep;
    final hasNext = items.length > 1;
    final p = _progress.clamp(0.0, 1.0);
    final nextScale = hasNext ? (0.94 + 0.06 * p) : 1.0;
    final frontH =
        (widget.height - topReserve).clamp(120.0, widget.height);
    final front = items.first;

    return SizedBox(
      height: widget.height,
      width: double.infinity,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final w = constraints.maxWidth;
          return Align(
            alignment: Alignment.bottomCenter,
            child: SizedBox(
              width: w,
              height: frontH + topReserve,
              child: Stack(
                clipBehavior: Clip.none,
                children: [
                  Positioned(
                    left: sideStep,
                    right: sideStep,
                    top: 0,
                    height: frontH,
                    child: IgnorePointer(
                      child: Material(
                        color: AppColors.of(context).card,
                        elevation: 0,
                        shape: RoundedRectangleBorder(
                          borderRadius:
                              BorderRadius.all(Radius.circular(16)),
                          side: BorderSide(color: AppColors.of(context).line),
                        ),
                      ),
                    ),
                  ),
                  if (hasNext)
                    Positioned(
                      left: 0,
                      right: 0,
                      top: topReserve,
                      height: frontH,
                      child: IgnorePointer(
                        child: Transform.scale(
                          scale: nextScale,
                          alignment: Alignment.topCenter,
                          child: SizedBox(
                            width: w,
                            height: frontH,
                            child: _cardAt(
                              items[1],
                              elevation: 0,
                              showMeta: true,
                            ),
                          ),
                        ),
                      ),
                    ),
                  Positioned(
                    left: 0,
                    right: 0,
                    top: topReserve,
                    height: frontH,
                    child: RoamSwipeCard(
                      key: _swipeKey,
                      onTap: () => widget.onOpenFull(front),
                      onProgress: (value) {
                        if (_progress == value) return;
                        setState(() => _progress = value);
                      },
                      onDismissed: (dir) => widget.onSwiped(front, dir),
                      child: SizedBox(
                        width: w,
                        height: frontH,
                        child: _cardAt(front, elevation: 12),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}
