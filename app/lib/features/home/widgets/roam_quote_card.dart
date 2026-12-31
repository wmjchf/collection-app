import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:super_collection/features/agent/agent_markdown.dart';
import 'package:super_collection/features/home/home_format.dart';
import 'package:super_collection/features/home/roam_models.dart';
import 'package:super_collection/features/items/annotation_note_style.dart';
import 'package:super_collection/core/ui/app_colors.dart';

class RoamQuoteCard extends StatelessWidget {
  const RoamQuoteCard({
    super.key,
    required this.snippet,
    this.onTap,
    this.onTitleTap,
    this.onMute,
    this.onDelete,
    this.maxLines = 4,
    this.showMeta = true,
    this.elevation = 0,
    this.color,
    this.fillHeight = false,
    this.scrollBody = false,
  });

  final RoamSnippet snippet;
  final VoidCallback? onTap;
  /// 底部文章标题：进阅读页；与整卡点击分开
  final VoidCallback? onTitleTap;
  /// 弹层：元信息右侧「不再回顾」
  final VoidCallback? onMute;

  /// 阅读页高亮/批注列表：元信息右侧「删除」
  final VoidCallback? onDelete;

  /// 正文最多行数；`null` 表示不省略、完整展示。
  final int? maxLines;
  final bool showMeta;
  final double elevation;
  final Color? color;

  /// 叠卡预览等：铺满父级高度，多余正文裁切
  final bool fillHeight;

  /// 弹层：铺满高度，正文/批注完整可滚、不省略
  final bool scrollBody;

  static const _bodySize = 16.0;
  static const _bodyHeight = 1.55;

  static TextStyle kindStyleOf(BuildContext context) => TextStyle(
        color: AppColors.of(context).kind,
        fontSize: 12,
        height: 1.2,
        letterSpacing: 1.2,
        fontWeight: FontWeight.w600,
      );

  /// 与分享海报同位：摘句上方类型标；批注仍保留下方「我的批注」卡。
  static String? headerKindText(RoamSnippet snippet) {
    if (snippet.isNote) return '批注';
    if (snippet.isThought) {
      final t = (snippet.entryTitle ?? '').trim();
      return t.isEmpty ? '写点什么吧' : '写点什么吧 · $t';
    }
    if (snippet.isArticle) return '文章';
    return '高亮';
  }

  /// 弹层卡理想高度（含内边距）；调用方再与上下限 clamp。
  static double estimatePopupHeight(RoamSnippet snippet, double width) {
    const padV = 28.0;
    const padH = 36.0;
    const headerH = 28.0;
    const gap = 4.0;
    const metaH = 44.0;
    final contentW = math.max(8.0, width - padH);
    var h = padV + headerH + gap;

    final kindText = headerKindText(snippet);
    if (kindText != null && kindText.isNotEmpty) {
      final kindPainter = TextPainter(
        text: TextSpan(
          text: kindText,
          style: const TextStyle(
            fontSize: 12,
            height: 1.2,
            letterSpacing: 1.2,
            fontWeight: FontWeight.w600,
          ),
        ),
        maxLines: 2,
        ellipsis: '…',
        textDirection: TextDirection.ltr,
      )..layout(maxWidth: contentW);
      h += kindPainter.height + 10;
      kindPainter.dispose();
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
          style: const TextStyle(fontSize: 15, height: 1.65),
        ),
        textDirection: TextDirection.ltr,
      )..layout(maxWidth: math.max(8.0, contentW - 32));
      // 批注卡：上间距 + 内边距 + 标题行 + 正文 + 展开约量
      h += 10 + 28 + 18 + 10 + notePainter.height + 28;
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
    // 叠卡预览限 2 行省略；列表给更多行；弹层滚动 / maxLines==null 不限行
    final noteLines = fillHeight
        ? 2
        : scrollBody || unlimited
            ? null
            : !hasQuote
                ? 0
                : (capped >= 10
                    ? 8
                    : (capped >= 6 ? 4 : 2));
    final quoteLines = scrollBody || unlimited
        ? null
        : !hasQuote || fillHeight
            ? capped
            : (capped - (noteLines ?? 2)).clamp(2, capped);
    final primary = hasQuote ? quote! : snippet.text;
    final timeStr = formatRelativeTime(snippet.createdAt);
    final titleStr = (snippet.itemTitle ?? '').trim();
    final kindText = headerKindText(snippet);

    /// 批注块对齐笔记页：浅蓝底 +「我的批注 · N 字」+ 展开。
    Widget? noteBlock({int? lines}) {
      if (!hasQuote || snippet.text.isEmpty) return null;
      if (lines != null && lines <= 0) return null;
      return Padding(
        padding: const EdgeInsets.only(top: 8),
        child: _RoamAnnotationNoteCard(
          note: snippet.text,
          collapsedLines: lines ?? 5,
          allowExpand: lines == null || lines >= 4,
        ),
      );
    }

    final metaParts = [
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
                      : onTitleTap != null && titleStr.isNotEmpty
                          ? Row(
                              children: [
                                if (timeStr.isNotEmpty)
                                  Text(
                                    '$timeStr · ',
                                    style: TextStyle(
                                      fontSize: 12,
                                      color: AppColors.of(context).faint,
                                    ),
                                  ),
                                Expanded(
                                  child: GestureDetector(
                                    onTap: onTitleTap,
                                    behavior: HitTestBehavior.opaque,
                                    child: Text(
                                      titleStr,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 12,
                                        color: AppColors.of(context).faint,
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            )
                          : Text(
                              metaText,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(fontSize: 12, color: AppColors.of(context).faint),
                            ),
                ),
                if (onDelete != null) ...[
                  const SizedBox(width: 12),
                  TextButton(
                    onPressed: onDelete,
                    style: TextButton.styleFrom(
                      foregroundColor: AppColors.of(context).danger,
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
                      backgroundColor: AppColors.of(context).skeleton,
                      foregroundColor: AppColors.of(context).note,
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

    Widget bodyText({int? lines}) {
      final style = TextStyle(
        fontSize: _bodySize,
        height: _bodyHeight,
        color: AppColors.of(context).text,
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

    final kindHeader = kindText == null
        ? null
        : Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Text(
              kindText,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: kindStyleOf(context),
            ),
          );

    final quoteMark = Text(
      '“',
      style: TextStyle(
        fontSize: expand ? 28 : 36,
        height: 0.85,
        fontWeight: FontWeight.w600,
        color: AppColors.of(context).blue,
      ),
    );

    late final Widget body;
    if (scrollBody) {
      final note = noteBlock(lines: null);
      body = Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (kindHeader != null) kindHeader,
          quoteMark,
          const SizedBox(height: 4),
          Expanded(
            child: SingleChildScrollView(
              physics: const BouncingScrollPhysics(),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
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
      // 最外层叠卡：摘句占剩余高度省略；批注固定 2 行省略，不展开
      final note = noteBlock(lines: noteLines);
      body = Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (kindHeader != null) kindHeader,
          quoteMark,
          const SizedBox(height: 4),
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
      final note = noteBlock(lines: noteLines);
      body = Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (kindHeader != null) kindHeader,
          quoteMark,
          const SizedBox(height: 6),
          bodyText(lines: quoteLines),
          if (note != null) note,
          if (metaBlock != null) metaBlock,
        ],
      );
    }

    return Material(
      color: color ?? AppColors.of(context).card,
      elevation: elevation,
      shadowColor: const Color(0x33000000),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: AppColors.of(context).line),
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

/// 与笔记页批注卡同形：浅蓝底 +「我的批注 · N 字」+ 展开。
class _RoamAnnotationNoteCard extends StatefulWidget {
  const _RoamAnnotationNoteCard({
    required this.note,
    this.collapsedLines = 5,
    this.allowExpand = true,
  });

  final String note;
  final int collapsedLines;
  final bool allowExpand;

  @override
  State<_RoamAnnotationNoteCard> createState() =>
      _RoamAnnotationNoteCardState();
}

class _RoamAnnotationNoteCardState extends State<_RoamAnnotationNoteCard> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final note = widget.note;
    final charCount = note.characters.length;
    final canExpand = widget.allowExpand && charCount > 90;
    // allowExpand=false（叠卡预览）时强制按 collapsedLines 省略，勿把「不能展开」当成全文
    final showFull = widget.allowExpand && (_expanded || !canExpand);
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
      decoration: BoxDecoration(
        color: AppColors.of(context).blueSoft,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '我的批注 · $charCount 字',
            style: TextStyle(
              fontSize: 13,
              height: 1.3,
              fontWeight: FontWeight.w500,
              color: AppColors.of(context).blue,
            ),
          ),
          const SizedBox(height: 10),
          Text(
            note,
            maxLines: showFull ? null : widget.collapsedLines,
            overflow:
                showFull ? TextOverflow.visible : TextOverflow.ellipsis,
            style: AnnotationNoteStyle.noteBodyStyle(
              color: AppColors.of(context).text,
            ),
          ),
          if (canExpand) ...[
            const SizedBox(height: 10),
            GestureDetector(
              onTap: () => setState(() => _expanded = !_expanded),
              behavior: HitTestBehavior.opaque,
              child: Text(
                _expanded ? '收起' : '展开全文',
                style: TextStyle(
                  fontSize: 14,
                  height: 1.3,
                  fontWeight: FontWeight.w600,
                  color: AppColors.of(context).blue,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
