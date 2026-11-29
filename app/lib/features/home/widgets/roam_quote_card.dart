import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:super_collection/features/agent/agent_markdown.dart';
import 'package:super_collection/features/home/home_format.dart';
import 'package:super_collection/features/home/roam_models.dart';

class RoamQuoteCard extends StatelessWidget {
  const RoamQuoteCard({
    super.key,
    required this.snippet,
    this.onTap,
    this.onMute,
    this.onDelete,
    this.onShare,
    this.maxLines = 4,
    this.showMeta = true,
    this.elevation = 0,
    this.color = Colors.white,
    this.fillHeight = false,
    this.scrollBody = false,
  });

  final RoamSnippet snippet;
  final VoidCallback? onTap;
  /// 弹层：元信息右侧「不再回顾」
  final VoidCallback? onMute;

  /// 阅读页高亮/批注列表：元信息右侧「删除」
  final VoidCallback? onDelete;

  /// 弹层：「不再回顾」上方单独一行的分享。传入按钮在屏幕上的位置。
  final void Function(Rect? origin)? onShare;

  /// 正文最多行数；`null` 表示不省略、完整展示。
  final int? maxLines;
  final bool showMeta;
  final double elevation;
  final Color color;

  /// 叠卡预览等：铺满父级高度，多余正文裁切
  final bool fillHeight;

  /// 弹层：铺满高度，正文/批注完整可滚、不省略
  final bool scrollBody;

  static const _text = Color(0xFF1F242E);
  static const _note = Color(0xFF5C6370);
  static const _meta = Color(0xFF9AA0A8);
  static const _quote = Color(0xFF2F6FED);
  static const _brandSoft = Color(0xFFE5EDFF);
  static const _noteBg = Color(0xFFF5F7FA);
  static const _bodySize = 16.0;
  static const _bodyHeight = 1.55;

  /// 弹层卡理想高度（含内边距）；调用方再与上下限 clamp。
  static double estimatePopupHeight(RoamSnippet snippet, double width) {
    const padV = 28.0;
    const padH = 36.0;
    const headerH = 28.0;
    const gap = 4.0;
    const metaH = 44.0;
    final contentW = math.max(8.0, width - padH);
    var h = padV + headerH + gap;

    final entry = snippet.isThought ? (snippet.entryTitle ?? '').trim() : '';
    if (entry.isNotEmpty) {
      final titlePainter = TextPainter(
        text: TextSpan(
          text: entry,
          style: const TextStyle(
            fontSize: 18,
            height: 1.3,
            fontWeight: FontWeight.w700,
            letterSpacing: -0.2,
          ),
        ),
        maxLines: 3,
        ellipsis: '…',
        textDirection: TextDirection.ltr,
      )..layout(maxWidth: contentW);
      h += titlePainter.height + 10;
      titlePainter.dispose();
    }

    final quote = snippet.quote;
    final hasQuote = quote != null && quote.isNotEmpty;
    final primary = hasQuote ? quote : snippet.text;
    final bodyPainter = TextPainter(
      text: TextSpan(
        text: primary,
        style: const TextStyle(
          fontSize: _bodySize,
          height: _bodyHeight,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout(maxWidth: contentW);
    h += bodyPainter.height;
    bodyPainter.dispose();

    if (hasQuote && snippet.text.isNotEmpty) {
      final notePainter = TextPainter(
        text: TextSpan(
          text: snippet.text,
          style: const TextStyle(fontSize: 14, height: 1.45),
        ),
        textDirection: TextDirection.ltr,
      )..layout(maxWidth: math.max(8.0, contentW - 16));
      // 批注块：上间距 + 内边距 + 类型行约量 + 正文
      h += 12 + 16 + 22 + notePainter.height;
      notePainter.dispose();
    }

    h += metaH;
    return h;
  }

  @override
  Widget build(BuildContext context) {
    final quote = snippet.quote;
    final hasQuote = quote != null && quote.isNotEmpty;
    final expand = fillHeight || scrollBody;
    final unlimited = maxLines == null;
    final capped = maxLines ?? 4;
    // 叠卡预览批注少行；列表给更多行；弹层滚动 / maxLines==null 则不限行
    final noteLines = scrollBody || unlimited
        ? null
        : !hasQuote
            ? 0
            : fillHeight
                ? 1
                : (capped >= 10
                    ? 8
                    : (capped >= 6 ? 4 : 2));
    final quoteLines = scrollBody || unlimited
        ? null
        : !hasQuote
            ? capped
            : fillHeight
                ? (capped - (noteLines ?? 1)).clamp(1, capped)
                : (capped - (noteLines ?? 2)).clamp(2, capped);
    final primary = hasQuote ? quote! : snippet.text;
    final timeStr = formatRelativeTime(snippet.createdAt);
    final titleStr = (snippet.itemTitle ?? '').trim();
    final entryTitleStr =
        snippet.isThought ? (snippet.entryTitle ?? '').trim() : '';

    Widget? noteBlock({int? lines, bool stacked = false}) {
      if (!hasQuote || snippet.text.isEmpty) return null;
      final label = Container(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
        decoration: BoxDecoration(
          color: _brandSoft,
          borderRadius: BorderRadius.circular(4),
        ),
        child: Text(
          snippet.kindLabel,
          style: const TextStyle(
            fontSize: 11,
            height: 1.2,
            fontWeight: FontWeight.w600,
            color: _quote,
          ),
        ),
      );
      final body = Text(
        snippet.text,
        maxLines: lines,
        overflow: lines == null ? TextOverflow.visible : TextOverflow.ellipsis,
        style: const TextStyle(
          fontSize: 13,
          height: 1.45,
          color: _note,
        ),
      );
      return Padding(
        padding: const EdgeInsets.only(top: 8),
        child: Container(
          width: double.infinity,
          padding: const EdgeInsets.fromLTRB(8, 8, 10, 8),
          decoration: BoxDecoration(
            color: _noteBg,
            borderRadius: BorderRadius.circular(8),
          ),
          child: stacked
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    label,
                    const SizedBox(height: 8),
                    body,
                  ],
                )
              : Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    label,
                    const SizedBox(width: 8),
                    Expanded(child: body),
                  ],
                ),
        ),
      );
    }

    final metaParts = [
      if (!hasQuote) snippet.kindLabel,
      timeStr,
      if (titleStr.isNotEmpty) titleStr,
    ];
    final metaText = metaParts.where((e) => e.isNotEmpty).join(' · ');
    final showMetaRow =
        showMeta &&
        (metaText.isNotEmpty || onMute != null || onDelete != null);
    final metaBlock = showMetaRow
        ? Padding(
            padding: EdgeInsets.only(top: hasQuote ? 12 : 10),
            child: Row(
              children: [
                Expanded(
                  child: metaText.isEmpty
                      ? const SizedBox.shrink()
                      : Text(
                          metaText,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 12, color: _meta),
                        ),
                ),
                if (onDelete != null) ...[
                  const SizedBox(width: 12),
                  TextButton(
                    onPressed: onDelete,
                    style: TextButton.styleFrom(
                      foregroundColor: const Color(0xFFD14343),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 4,
                      ),
                      minimumSize: Size.zero,
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      visualDensity: VisualDensity.compact,
                    ),
                    child: const Text(
                      '删除',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
                ],
                if (onMute != null) ...[
                  const SizedBox(width: 16),
                  FilledButton(
                    onPressed: onMute,
                    style: FilledButton.styleFrom(
                      backgroundColor: const Color(0xFFE8EBF0),
                      foregroundColor: _note,
                      elevation: 0,
                      shadowColor: Colors.transparent,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 12,
                      ),
                      minimumSize: Size.zero,
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      visualDensity: VisualDensity.standard,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(8),
                      ),
                    ),
                    child: const Text(
                      '不再回顾',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          )
        : null;

    final shareBlock = scrollBody && onShare != null
        ? Align(
            alignment: Alignment.centerRight,
            child: Builder(
                builder: (buttonContext) => GestureDetector(
                  onTap: () {
                    final box = buttonContext.findRenderObject() as RenderBox?;
                    final origin = box != null && box.hasSize && !box.size.isEmpty
                        ? box.localToGlobal(Offset.zero) & box.size
                        : null;
                    onShare!(origin);
                  },
                  behavior: HitTestBehavior.opaque,
                  child: const Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.ios_share_rounded,
                        size: 14,
                        color: _quote,
                      ),
                      SizedBox(width: 2),
                      Text(
                        '分享',
                        style: TextStyle(
                          fontSize: 13,
                          height: 1.4,
                          fontWeight: FontWeight.w600,
                          color: _quote,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
          )
        : null;

    Widget bodyText({int? lines}) {
      const style = TextStyle(
        fontSize: _bodySize,
        height: _bodyHeight,
        color: _text,
      );
      // 成文：Markdown；叠卡/限高裁切顶部（MD 不便按行省略）
      if (snippet.isArticle && !hasQuote) {
        final md = AgentMarkdown(primary, style: style);
        if (lines == null) return md;
        final maxH = _bodySize * _bodyHeight * lines;
        return SizedBox(
          height: maxH,
          width: double.infinity,
          child: SingleChildScrollView(
            physics: const NeverScrollableScrollPhysics(),
            child: md,
          ),
        );
      }
      return Text(
        primary,
        maxLines: lines,
        overflow:
            lines == null ? TextOverflow.visible : TextOverflow.ellipsis,
        style: style,
      );
    }

    final quoteMark = Text(
      '“',
      style: TextStyle(
        fontSize: expand ? 28 : 36,
        height: 0.85,
        fontWeight: FontWeight.w600,
        color: _quote,
      ),
    );

    final entryTitleBlock = entryTitleStr.isEmpty
        ? null
        : Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Text(
              entryTitleStr,
              maxLines: scrollBody ? 3 : 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 18,
                height: 1.3,
                fontWeight: FontWeight.w700,
                letterSpacing: -0.2,
                color: _text,
              ),
            ),
          );

    late final Widget body;
    if (scrollBody) {
      final note = noteBlock(lines: null, stacked: true);
      body = Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (shareBlock != null)
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                quoteMark,
                const Spacer(),
                shareBlock,
              ],
            )
          else
            quoteMark,
          const SizedBox(height: 4),
          Expanded(
            child: SingleChildScrollView(
              physics: const BouncingScrollPhysics(),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (entryTitleBlock != null) entryTitleBlock,
                  bodyText(lines: null),
                  if (note != null) note,
                ],
              ),
            ),
          ),
          if (metaBlock != null) metaBlock,
        ],
      );
    } else if (fillHeight) {
      final note = noteBlock(lines: noteLines);
      body = Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          quoteMark,
          const SizedBox(height: 4),
          if (entryTitleBlock != null) entryTitleBlock,
          Expanded(
            child: LayoutBuilder(
              builder: (context, constraints) {
                final lineH = _bodySize * _bodyHeight;
                final fit = (constraints.maxHeight / lineH).floor();
                // 固定卡高：行数取高度可排与 maxLines 的较小值，超长省略号。
                final cap = maxLines ?? fit;
                final lines = fit < 1 ? 1 : (fit < cap ? fit : cap);
                return Align(
                  alignment: Alignment.topLeft,
                  child: bodyText(lines: lines < 1 ? 1 : lines),
                );
              },
            ),
          ),
          if (note != null) note,
          if (metaBlock != null) metaBlock,
        ],
      );
    } else {
      final note = noteBlock(
        lines: noteLines,
        stacked: unlimited && hasQuote,
      );
      body = Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          quoteMark,
          const SizedBox(height: 6),
          if (entryTitleBlock != null) entryTitleBlock,
          bodyText(lines: quoteLines),
          if (note != null) note,
          if (metaBlock != null) metaBlock,
        ],
      );
    }

    return Material(
      color: color,
      elevation: elevation,
      shadowColor: const Color(0x33000000),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: const BorderSide(color: Color(0xFFE6E8ED)),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: EdgeInsets.fromLTRB(
            18,
            expand ? 14 : 16,
            18,
            expand ? 14 : 16,
          ),
          child: expand ? SizedBox.expand(child: body) : body,
        ),
      ),
    );
  }
}
