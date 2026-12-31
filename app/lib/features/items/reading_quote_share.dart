import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:share_plus/share_plus.dart';
import 'package:super_collection/core/config/app_brand.dart';
import 'package:super_collection/core/network/media_http_headers.dart';
import 'package:super_collection/core/ui/app_bottom_sheet.dart';
import 'package:super_collection/core/ui/app_orientation.dart';
import 'package:super_collection/features/items/article_markdown.dart';
import 'package:super_collection/features/items/cover_image.dart';
import 'package:super_collection/features/items/items_repository.dart';
import 'package:super_collection/features/items/justified_text.dart';
import 'package:super_collection/core/ui/app_colors.dart';

const _cardWidth = 360.0;
const _quotePadX = 32.0;
const _footerPadX = 24.0;
const _padTop = 28.0;
const _padBottom = 20.0;
const _quoteMaxHeight = 300.0;
const _footerGap = 72.0;
const _coverHeight = 180.0;
const _qrSize = 64.0;
const _qrGap = 32.0;
const _platformGap = 4.0;

/// 分享图正文来源，卡片上用类型名区分。
enum ReadingShareKind {
  quote,
  summary,
  note,
  article,
  annotation;

  String get label => switch (this) {
        ReadingShareKind.quote => '高亮',
        ReadingShareKind.summary => 'AI 总结',
        ReadingShareKind.note => '写点什么吧',
        ReadingShareKind.article => '文章',
        ReadingShareKind.annotation => '批注',
      };
}

/// 分享海报视觉模版（目前仅经典；后续可再扩展枚举与出图路径）。
enum SharePosterTemplate {
  classic;

  String get label => switch (this) {
        SharePosterTemplate.classic => '经典',
      };
}

/// 分享海报深浅主题（对所有模版生效）。
enum SharePosterTheme {
  light,
  dark;

  String get label => switch (this) {
        SharePosterTheme.light => '浅色',
        SharePosterTheme.dark => '深色',
      };
}

/// 模版 + 主题一次选定。
class SharePosterStyleChoice {
  const SharePosterStyleChoice({
    required this.template,
    required this.theme,
  });

  final SharePosterTemplate template;
  final SharePosterTheme theme;
}

class _SharePosterPalette {
  const _SharePosterPalette({
    required this.background,
    required this.quote,
    required this.kind,
    required this.entry,
    required this.annotation,
    required this.title,
    required this.host,
    required this.qr,
    required this.coverContainFill,
  });

  final Color background;
  final Color quote;
  final Color kind;
  final Color entry;
  final Color annotation;
  final Color title;
  final Color host;
  final Color qr;
  final Color coverContainFill;

  factory _SharePosterPalette.of(SharePosterTheme theme) => switch (theme) {
        SharePosterTheme.light => const _SharePosterPalette(
            background: Color(0xFFFFFFFF),
            quote: Color(0xFF1F242E),
            kind: Color(0xFF8FA394),
            entry: Color(0xFF1F242E),
            annotation: Color(0xFF5C6370),
            title: Color(0xFF1F242E),
            host: Color(0xFF9AA0A8),
            qr: Color(0xFF1F242E),
            coverContainFill: Color(0xFFFFFFFF),
          ),
        SharePosterTheme.dark => const _SharePosterPalette(
            background: Color(0xFF070B14),
            quote: Color(0xFFEDF2EE),
            kind: Color(0xFFC8D9CC),
            entry: Color(0xFFE6ECE7),
            annotation: Color(0xFFA8B0A9),
            title: Color(0xFFE6ECE7),
            host: Color(0xFF8C968F),
            qr: Color(0xFFC8D9CC),
            coverContainFill: Color(0xFF070B14),
          ),
      };

  TextStyle get quoteStyle => TextStyle(
        color: quote,
        fontSize: 16,
        height: 1.8,
        letterSpacing: 0.2,
        fontWeight: FontWeight.w400,
      );

  TextStyle get kindStyle => TextStyle(
        color: kind,
        fontSize: 12,
        height: 1.2,
        letterSpacing: 1.2,
        fontWeight: FontWeight.w600,
      );

  TextStyle get entryStyle => TextStyle(
        color: entry,
        fontSize: 15,
        height: 1.3,
        fontWeight: FontWeight.w600,
      );

  TextStyle get annotationStyle => TextStyle(
        color: annotation,
        fontSize: 14,
        height: 1.7,
        fontWeight: FontWeight.w400,
      );

  TextStyle get hostStyle => TextStyle(
        color: host,
        fontSize: 12,
        height: 1.25,
        fontWeight: FontWeight.w500,
      );

  /// 摘句被裁切时的引导：App 主题蓝。
  TextStyle get overflowHintStyle => const TextStyle(
        color: Color(0xFF2F6FED),
        fontSize: 12,
        height: 1.3,
        letterSpacing: 0.4,
        fontWeight: FontWeight.w500,
      );

  TextStyle titleStyle({double fontSize = 15}) => TextStyle(
        color: title,
        fontSize: fontSize,
        height: 1.4,
        fontWeight: FontWeight.w600,
      );
}

const _annotationGap = 20.0;

const _entryTitleGap = 12.0;

const _overflowHintGap = 12.0;

const _overflowHintText = '更多内容，扫码阅读全文';

bool _quoteShareInFlight = false;

/// 分享海报用：从原文 URL 取出 host（无 scheme / 路径）。
String? shareSourceHost(String? url) {
  final raw = (url ?? '').trim();
  if (raw.isEmpty) return null;
  final parsed = Uri.tryParse(raw);
  var host = parsed?.host.trim() ?? '';
  if (host.isEmpty) {
    host = Uri.tryParse(raw.contains('://') ? raw : 'https://$raw')?.host.trim() ??
        '';
  }
  return host.isEmpty ? null : host;
}

/// 后台绘摘句图并唤起系统分享面板（与思维导图分享同一条路径）。
/// 先选深浅主题（顶部真实预览）；出图完成前在屏幕中央转圈，系统面板弹出前关掉。
Future<void> shareReadingQuote({
  required BuildContext context,
  required String quote,
  String? title,
  String? coverUrl,
  String? pageUrl,
  String? note,
  /// 原文域名（无 https）；画在标题下方，便于去对应 App 搜索。
  String? sourceHost,
  /// 想法/文章自身标题（画在类型标下方、正文上方）。
  String? entryTitle,
  /// 有值时出图前创建短码快照，二维码指向 `/s/{code}`。
  int? itemId,
  ReadingShareKind kind = ReadingShareKind.quote,
  /// 与 [theme] 同时指定则跳过样式选择。
  SharePosterTemplate? template,
  SharePosterTheme? theme,
  Rect? sharePositionOrigin,
  Size? screenSize,
}) async {
  if (_quoteShareInFlight) return;
  if (!context.mounted) return;

  final annotation = note?.trim() ?? '';
  final shareKind = annotation.isNotEmpty && kind == ReadingShareKind.quote
      ? ReadingShareKind.annotation
      : kind;
  // 文章存的是 MD；海报/快照只展示剥掉标记后的纯文字。
  final rawQuote = quote.trim();
  final plainQuote = shareKind == ReadingShareKind.article
      ? ArticleMarkdown.visiblePlain(rawQuote)
      : rawQuote;
  final entry = entryTitle?.trim() ?? '';
  final titleText = title?.trim() ?? '';
  final hostText = sourceHost?.trim() ?? '';

  late final SharePosterTemplate chosenTemplate;
  late final SharePosterTheme chosenTheme;
  if (template != null && theme != null) {
    chosenTemplate = SharePosterTemplate.classic;
    chosenTheme = theme;
  } else {
    final picked = await showSharePosterStyleSheet(
      context,
      initialTheme: theme ?? SharePosterTheme.light,
      quote: plainQuote,
      title: titleText,
      coverUrl: coverUrl,
      pageUrl: pageUrl,
      sourceHost: hostText,
      entryTitle: entry,
      kind: shareKind,
      note: annotation,
    );
    if (picked == null || !context.mounted) return;
    chosenTemplate = SharePosterTemplate.classic;
    chosenTheme = picked.theme;
  }

  _quoteShareInFlight = true;
  final loading = _QuoteShareLoading.show(context);
  try {
    var qrUrl = AppBrand.siteUrl;
    if (itemId != null && itemId > 0 && plainQuote.isNotEmpty) {
      try {
        final code = await ItemsRepository().createShareSnapshot(
          itemId: itemId,
          quote: plainQuote,
          note: annotation.isEmpty ? null : annotation,
          kind: shareKind.name,
          entryTitle: entry.isEmpty ? null : entry,
        );
        qrUrl = AppBrand.shareLandingUrl(code);
      } catch (error, stack) {
        debugPrint('share snapshot failed: $error\n$stack');
      }
    }
    final bytes = await renderReadingQuotePng(
      quote: plainQuote,
      title: titleText,
      coverUrl: coverUrl,
      pageUrl: pageUrl,
      sourceHost: hostText,
      entryTitle: entry,
      qrUrl: qrUrl,
      kind: shareKind,
      note: annotation,
      template: chosenTemplate,
      theme: chosenTheme,
    );
    loading.dismiss();
    final origin = _effectiveShareOrigin(sharePositionOrigin, screenSize);
    final file = XFile.fromData(
      bytes,
      mimeType: 'image/png',
      name: 'quote.png',
    );
    await _shareWithFallback(
      ShareParams(
        files: [file],
        fileNameOverrides: const ['quote.png'],
        sharePositionOrigin: origin,
      ),
    );
  } finally {
    loading.dismiss();
    _quoteShareInFlight = false;
  }
}

Future<Uint8List> renderReadingQuotePng({
  required String quote,
  String title = '',
  String? coverUrl,
  String? pageUrl,
  String sourceHost = '',
  String entryTitle = '',
  /// 二维码目标；默认官网安装兜底页。
  String? qrUrl,
  ReadingShareKind kind = ReadingShareKind.quote,
  String note = '',
  SharePosterTemplate template = SharePosterTemplate.classic,
  SharePosterTheme theme = SharePosterTheme.light,
  double pixelRatio = 3,
}) async {
  final plain = _plainQuote(quote);
  final palette = _SharePosterPalette.of(theme);
  final cover = await _loadCover(coverUrl, pageUrl);

  final quotePainter = TextPainter(
    text: TextSpan(text: plain, style: palette.quoteStyle),
    textDirection: TextDirection.ltr,
  )..layout(maxWidth: _cardWidth - _quotePadX * 2);
  final overflows = kind != ReadingShareKind.summary &&
      quotePainter.height > _quoteMaxHeight + 1;
  final quoteHeight = overflows ? _quoteMaxHeight : quotePainter.height;
  final quoteWidth = _cardWidth - _quotePadX * 2;
  TextPainter? overflowHintPainter;
  if (overflows) {
    overflowHintPainter = TextPainter(
      text: TextSpan(text: _overflowHintText, style: palette.overflowHintStyle),
      textDirection: TextDirection.ltr,
    )..layout(maxWidth: quoteWidth);
  }
  final overflowHintBlock = overflowHintPainter == null
      ? 0.0
      : _overflowHintGap + overflowHintPainter.height;
  final entryText = entryTitle.trim();
  final hasEntryTitle = entryText.isNotEmpty;
  // 写点什么吧：类型与标题合成一行、同类型标字号（对齐漫游）。
  final foldThoughtTitle = kind == ReadingShareKind.note && hasEntryTitle;
  final kindLabel = foldThoughtTitle
      ? '${kind.label} · $entryText'
      : kind.label;
  final showKind = kindLabel.isNotEmpty;
  final contentInnerW = _cardWidth - _quotePadX * 2;
  const kindGap = 12.0;
  const kindInlineGap = 10.0;
  // 批注：类型标压在批注正文上方，不占摘句顶栏。
  final kindAboveAnnotation =
      kind == ReadingShareKind.annotation && note.trim().isNotEmpty;
  final showKindInHeader = showKind && !kindAboveAnnotation;
  // 文章等：类型标与标题同一行、标题用更大字重；想法已 fold，不再拆行。
  final inlineKindWithTitle =
      showKindInHeader && hasEntryTitle && !foldThoughtTitle;
  TextPainter? kindPainter;
  if (showKind) {
    kindPainter = TextPainter(
      text: TextSpan(text: kindLabel, style: palette.kindStyle),
      textDirection: TextDirection.ltr,
    )..layout(maxWidth: contentInnerW);
  }
  TextPainter? entryPainter;
  if (hasEntryTitle && !foldThoughtTitle) {
    final entryMax = inlineKindWithTitle
        ? math.max(
            0.0,
            contentInnerW - kindPainter!.width - kindInlineGap,
          )
        : contentInnerW;
    entryPainter = TextPainter(
      text: TextSpan(text: entryText, style: palette.entryStyle),
      textDirection: TextDirection.ltr,
    )..layout(maxWidth: entryMax);
  }
  final double headerBlock;
  if (inlineKindWithTitle) {
    headerBlock =
        math.max(kindPainter!.height, entryPainter!.height) + _entryTitleGap;
  } else if (showKindInHeader) {
    headerBlock = kindPainter!.height + kindGap;
  } else if (entryPainter != null) {
    headerBlock = entryPainter.height + _entryTitleGap;
  } else {
    headerBlock = 0.0;
  }
  final hasTitle = title.isNotEmpty;
  final hostText = sourceHost.trim();
  final hasHost = hostText.isNotEmpty;
  // 二维码固定官网，不指向原文；页脚始终保留获客码。
  final hasLeftMeta = hasTitle || hasHost;
  final reservedGaps = hasLeftMeta ? _qrGap : 0.0;
  final footerWidth = _cardWidth - _footerPadX * 2;
  final titleMaxWidth = math.max(
    0.0,
    footerWidth - _qrSize - reservedGaps,
  );
  TextPainter? titlePainter;
  if (hasTitle) {
    titlePainter = TextPainter(
      text: TextSpan(text: title, style: palette.titleStyle()),
      textDirection: TextDirection.ltr,
    )..layout(maxWidth: titleMaxWidth);
  }
  TextPainter? hostPainter;
  if (hasHost) {
    hostPainter = TextPainter(
      text: TextSpan(text: hostText, style: palette.hostStyle),
      textDirection: TextDirection.ltr,
    )..layout(maxWidth: titleMaxWidth);
  }
  final leftMetaHeight = (titlePainter?.height ?? 0) +
      (hostPainter == null
          ? 0.0
          : ((hasTitle ? _platformGap : 0.0) + hostPainter.height));
  final footerHeight = math.max(leftMetaHeight, _qrSize);

  final annotation = note.trim();
  final annotationLines = annotation.isEmpty
      ? const <JustifiedLine>[]
      : layoutJustifiedLines(
          annotation,
          palette.annotationStyle,
          _cardWidth - _quotePadX * 2,
        );
  final annotationPainters = <TextPainter>[
    for (final line in annotationLines)
      TextPainter(
        text: TextSpan(
          text: line.text.isEmpty ? ' ' : line.text,
          style: line.spacing == 0
              ? palette.annotationStyle
              : palette.annotationStyle.copyWith(letterSpacing: line.spacing),
        ),
        textDirection: TextDirection.ltr,
        maxLines: 1,
      )..layout(),
  ];
  final annotationHeight = annotationPainters.fold<double>(
    0,
    (sum, painter) => sum + painter.height,
  );
  final annotationKindBlock = kindAboveAnnotation && kindPainter != null
      ? kindPainter.height + 8.0
      : 0.0;
  final annotationBlock = annotationPainters.isEmpty
      ? 0.0
      : _annotationGap + annotationKindBlock + annotationHeight;

  final coverBlock = cover == null ? 0.0 : _coverHeight;
  final headerTop = coverBlock + _padTop;
  final quoteTop = headerTop + headerBlock;
  final contentW = _cardWidth;
  final contentH = quoteTop +
      quoteHeight +
      overflowHintBlock +
      annotationBlock +
      _footerGap +
      footerHeight +
      _padBottom;

  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  canvas.scale(pixelRatio);
  canvas.drawRect(
    Rect.fromLTWH(0, 0, contentW, contentH),
    Paint()..color = palette.background,
  );

  if (cover != null) {
    _paintCover(
      canvas,
      cover,
      Rect.fromLTWH(0, 0, contentW, _coverHeight),
      contain: CoverImage.isBrandIconUrl(coverUrl),
      containFill: palette.coverContainFill,
      circular: false,
    );
    cover.dispose();
  }

  double? glyphTop(TextPainter painter) => painter
      .getBoxesForSelection(
        const TextSelection(baseOffset: 0, extentOffset: 1),
      )
      .firstOrNull
      ?.top;

  if (inlineKindWithTitle) {
    final rowH = math.max(kindPainter!.height, entryPainter!.height);
    final kindY =
        headerTop + (rowH - kindPainter.height) / 2 - (glyphTop(kindPainter) ?? 0);
    final entryY = headerTop +
        (rowH - entryPainter.height) / 2 -
        (glyphTop(entryPainter) ?? 0);
    kindPainter.paint(canvas, Offset(_quotePadX, kindY));
    entryPainter.paint(
      canvas,
      Offset(_quotePadX + kindPainter.width + kindInlineGap, entryY),
    );
  } else {
    var y = headerTop;
    if (showKindInHeader && kindPainter != null) {
      kindPainter.paint(
        canvas,
        Offset(_quotePadX, y - (glyphTop(kindPainter) ?? 0)),
      );
      y += kindPainter.height + (entryPainter != null ? 8.0 : 0.0);
    }
    if (entryPainter != null) {
      entryPainter.paint(
        canvas,
        Offset(_quotePadX, y - (glyphTop(entryPainter) ?? 0)),
      );
    }
  }

  canvas.save();
  canvas.clipRect(Rect.fromLTWH(_quotePadX, quoteTop, quoteWidth, quoteHeight));
  quotePainter.paint(canvas, Offset(_quotePadX, quoteTop));
  canvas.restore();
  if (overflows) {
    _paintEdgeFade(
      canvas,
      Rect.fromLTWH(_quotePadX, quoteTop, quoteWidth, quoteHeight),
      edgeColor: palette.background,
      bottomEdge: 44.0,
    );
  }
  if (overflowHintPainter != null) {
    overflowHintPainter.paint(
      canvas,
      Offset(_quotePadX, quoteTop + quoteHeight + _overflowHintGap),
    );
  }
  if (annotationPainters.isNotEmpty) {
    var annotationTop =
        quoteTop + quoteHeight + overflowHintBlock + _annotationGap;
    if (kindAboveAnnotation && kindPainter != null) {
      kindPainter.paint(
        canvas,
        Offset(_quotePadX, annotationTop - (glyphTop(kindPainter) ?? 0)),
      );
      annotationTop += kindPainter.height + 8.0;
    }
    for (final painter in annotationPainters) {
      painter.paint(canvas, Offset(_quotePadX, annotationTop));
      annotationTop += painter.height;
    }
  }

  final footerTop =
      quoteTop + quoteHeight + overflowHintBlock + annotationBlock + _footerGap;
  var leftY = footerTop;
  if (titlePainter != null) {
    final glyphTop = titlePainter
        .getBoxesForSelection(
          const TextSelection(baseOffset: 0, extentOffset: 1),
        )
        .firstOrNull
        ?.top;
    titlePainter.paint(
      canvas,
      Offset(_footerPadX, leftY - (glyphTop ?? 0)),
    );
    leftY += titlePainter.height;
  }
  if (hostPainter != null) {
    if (hasTitle) leftY += _platformGap;
    final glyphTop = hostPainter
        .getBoxesForSelection(
          const TextSelection(baseOffset: 0, extentOffset: 1),
        )
        .firstOrNull
        ?.top;
    hostPainter.paint(
      canvas,
      Offset(_footerPadX, leftY - (glyphTop ?? 0)),
    );
  }
  canvas.save();
  canvas.translate(
    contentW - _footerPadX - _qrSize,
    footerTop + (footerHeight - _qrSize) / 2,
  );
  QrPainter(
    data: (qrUrl?.trim().isNotEmpty == true) ? qrUrl!.trim() : AppBrand.siteUrl,
    version: QrVersions.auto,
    eyeStyle: QrEyeStyle(
      eyeShape: QrEyeShape.circle,
      color: palette.qr,
    ),
    dataModuleStyle: QrDataModuleStyle(
      dataModuleShape: QrDataModuleShape.circle,
      color: palette.qr,
    ),
  ).paint(canvas, const Size(_qrSize, _qrSize));
  canvas.restore();

  quotePainter.dispose();
  overflowHintPainter?.dispose();
  kindPainter?.dispose();
  entryPainter?.dispose();
  titlePainter?.dispose();
  hostPainter?.dispose();
  for (final painter in annotationPainters) {
    painter.dispose();
  }

  final picture = recorder.endRecording();
  final image = await picture.toImage(
    (contentW * pixelRatio).ceil(),
    (contentH * pixelRatio).ceil(),
  );
  final data = await image.toByteData(format: ui.ImageByteFormat.png);
  image.dispose();
  if (data == null) throw StateError('quote PNG encode failed');
  return data.buffer.asUint8List();
}

/// 选择海报深浅主题；顶部真实预览；取消返回 null。
Future<SharePosterStyleChoice?> showSharePosterStyleSheet(
  BuildContext context, {
  required String quote,
  required ReadingShareKind kind,
  SharePosterTheme initialTheme = SharePosterTheme.light,
  String title = '',
  String? coverUrl,
  String? pageUrl,
  String sourceHost = '',
  String entryTitle = '',
  String note = '',
}) {
  return showAppBottomSheet<SharePosterStyleChoice>(
    context: context,
    barrierColor: const Color(0x66000000),
    padding: EdgeInsets.zero,
    includeSafeArea: false,
    builder: (context) => _SharePosterStyleSheet(
      initialTheme: initialTheme,
      quote: quote,
      title: title,
      coverUrl: coverUrl,
      pageUrl: pageUrl,
      sourceHost: sourceHost,
      entryTitle: entryTitle,
      kind: kind,
      note: note,
    ),
  );
}

class _SharePosterStyleSheet extends StatefulWidget {
  const _SharePosterStyleSheet({
    required this.initialTheme,
    required this.quote,
    required this.kind,
    this.title = '',
    this.coverUrl,
    this.pageUrl,
    this.sourceHost = '',
    this.entryTitle = '',
    this.note = '',
  });

  final SharePosterTheme initialTheme;
  final String quote;
  final String title;
  final String? coverUrl;
  final String? pageUrl;
  final String sourceHost;
  final String entryTitle;
  final ReadingShareKind kind;
  final String note;

  @override
  State<_SharePosterStyleSheet> createState() => _SharePosterStyleSheetState();
}

class _SharePosterStyleSheetState extends State<_SharePosterStyleSheet> {
  Color get _text => AppColors.of(context).text;
  Color get _muted => AppColors.of(context).muted;
  Color get _handle => AppColors.of(context).line;
  Color get _surface => AppColors.of(context).bg;
  Color get _border => AppColors.of(context).line;
  Color get _brand => AppColors.of(context).blue;
  static const _livePreviewHeight = 280.0;

  late SharePosterTheme _theme;
  Uint8List? _previewBytes;
  var _previewSeq = 0;
  var _previewLoading = true;

  @override
  void initState() {
    super.initState();
    _theme = widget.initialTheme;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      unawaited(_refreshPreview());
    });
  }

  void _selectTheme(SharePosterTheme theme) {
    if (_theme == theme) return;
    setState(() => _theme = theme);
    unawaited(_refreshPreview());
  }

  Future<void> _refreshPreview() async {
    final seq = ++_previewSeq;
    setState(() => _previewLoading = true);
    try {
      final bytes = await renderReadingQuotePng(
        quote: widget.quote,
        title: widget.title,
        coverUrl: widget.coverUrl,
        pageUrl: widget.pageUrl,
        sourceHost: widget.sourceHost,
        entryTitle: widget.entryTitle,
        qrUrl: AppBrand.siteUrl,
        kind: widget.kind,
        note: widget.note,
        template: SharePosterTemplate.classic,
        theme: _theme,
        pixelRatio: 2,
      );
      if (!mounted || seq != _previewSeq) return;
      setState(() {
        _previewBytes = bytes;
        _previewLoading = false;
      });
    } catch (error, stack) {
      debugPrint('poster preview failed: $error\n$stack');
      if (!mounted || seq != _previewSeq) return;
      setState(() => _previewLoading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final tablet = AppOrientation.isTablet(context);
    final radius = tablet
        ? BorderRadius.circular(16)
        : const BorderRadius.vertical(top: Radius.circular(16));
    final maxSheetH = MediaQuery.sizeOf(context).height * 0.9;

    return Material(
      color: AppColors.of(context).card,
      borderRadius: radius,
      clipBehavior: Clip.antiAlias,
      child: SafeArea(
        top: false,
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: maxSheetH),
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
                      color: _handle,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                Row(
                  children: [
                    Text(
                      '选择海报样式',
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                        color: _text,
                      ),
                    ),
                    const Spacer(),
                    GestureDetector(
                      onTap: () => Navigator.pop(context),
                      child: Text(
                        '取消',
                        style: TextStyle(fontSize: 14, color: _muted),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                Flexible(
                  child: SingleChildScrollView(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Container(
                          height: _livePreviewHeight,
                          decoration: BoxDecoration(
                            color: _surface,
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(color: _border),
                          ),
                          clipBehavior: Clip.antiAlias,
                          alignment: Alignment.center,
                          child: _previewBytes == null
                              ? SizedBox(
                                  width: 22,
                                  height: 22,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: _brand,
                                  ),
                                )
                              : Stack(
                                  fit: StackFit.expand,
                                  children: [
                                    Padding(
                                      padding: const EdgeInsets.all(10),
                                      child: Image.memory(
                                        _previewBytes!,
                                        fit: BoxFit.contain,
                                        gaplessPlayback: true,
                                      ),
                                    ),
                                    if (_previewLoading)
                                      ColoredBox(
                                        color: Color(0x66FFFFFF),
                                        child: Center(
                                          child: SizedBox(
                                            width: 22,
                                            height: 22,
                                            child: CircularProgressIndicator(
                                              strokeWidth: 2,
                                              color: _brand,
                                            ),
                                          ),
                                        ),
                                      ),
                                  ],
                                ),
                        ),
                        const SizedBox(height: 16),
                        Text(
                          '主题',
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            color: _muted,
                          ),
                        ),
                        const SizedBox(height: 8),
                        Row(
                          children: [
                            for (final theme in SharePosterTheme.values) ...[
                              if (theme != SharePosterTheme.values.first)
                                const SizedBox(width: 10),
                              Expanded(
                                child: _StyleOptionTile(
                                  selected: _theme == theme,
                                  title: theme.label,
                                  leading: _ThemeThumb(theme: theme),
                                  onTap: () => _selectTheme(theme),
                                ),
                              ),
                            ],
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                SizedBox(
                  height: 44,
                  child: FilledButton(
                    onPressed: () => Navigator.pop(
                      context,
                      SharePosterStyleChoice(
                        template: SharePosterTemplate.classic,
                        theme: _theme,
                      ),
                    ),
                    style: FilledButton.styleFrom(
                      backgroundColor: _brand,
                      foregroundColor: Colors.white,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10),
                      ),
                    ),
                    child: const Text('生成海报'),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _StyleOptionTile extends StatelessWidget {
  const _StyleOptionTile({
    required this.selected,
    required this.title,
    required this.leading,
    required this.onTap,
  });

  final bool selected;
  final String title;
  final Widget leading;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: selected
          ? AppColors.of(context).blueSoft
          : AppColors.of(context).inputBg,
      borderRadius: BorderRadius.circular(10),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(10),
        child: Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: selected
                  ? AppColors.of(context).blue
                  : AppColors.of(context).line,
            ),
          ),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
          child: Row(
            children: [
              leading,
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  title,
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                    color: AppColors.of(context).text,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ThemeThumb extends StatelessWidget {
  const _ThemeThumb({required this.theme});

  final SharePosterTheme theme;

  @override
  Widget build(BuildContext context) {
    final dark = theme == SharePosterTheme.dark;
    return Container(
      width: 28,
      height: 28,
      decoration: BoxDecoration(
        color: dark ? const Color(0xFF070B14) : Colors.white,
        borderRadius: BorderRadius.circular(7),
        border: Border.all(color: AppColors.of(context).line),
      ),
      alignment: Alignment.center,
      child: Container(
        width: 12,
        height: 3,
        decoration: BoxDecoration(
          color: dark
              ? const Color(0xFFC8D9CC)
              : AppColors.of(context).text,
          borderRadius: BorderRadius.circular(1),
        ),
      ),
    );
  }
}

void _paintCover(
  Canvas canvas,
  ui.Image image,
  Rect dest, {
  required bool contain,
  Color containFill = Colors.white,
  bool circular = false,
}) {
  canvas.save();
  if (circular) {
    canvas.clipPath(Path()..addOval(dest));
  } else {
    canvas.clipRect(dest);
  }
  if (contain) {
    canvas.drawRect(dest, Paint()..color = containFill);
    final scale = math.min(dest.width / image.width, dest.height / image.height);
    final w = image.width * scale;
    final h = image.height * scale;
    canvas.drawImageRect(
      image,
      Rect.fromLTWH(0, 0, image.width.toDouble(), image.height.toDouble()),
      Rect.fromLTWH(dest.left + (dest.width - w) / 2, dest.top + (dest.height - h) / 2, w, h),
      Paint()..filterQuality = FilterQuality.medium,
    );
  } else {
    canvas.drawImageRect(
      image,
      _coverSourceRect(image, dest.size),
      dest,
      Paint()..filterQuality = FilterQuality.medium,
    );
  }
  canvas.restore();
}

Rect _coverSourceRect(ui.Image image, Size dest) {
  final iw = image.width.toDouble();
  final ih = image.height.toDouble();
  final scale = math.max(dest.width / iw, dest.height / ih);
  final sw = dest.width / scale;
  final sh = dest.height / scale;
  return Rect.fromLTWH((iw - sw) / 2, (ih - sh) / 2, sw, sh);
}

Future<ui.Image?> _loadCover(String? url, String? pageUrl) async {
  final raw = url?.trim() ?? '';
  if (raw.isEmpty) return null;
  final resolved = resolveMediaUrl(raw);
  final uri = Uri.tryParse(resolved);
  if (uri == null || !uri.hasScheme) return null;
  try {
    final provider = NetworkImage(
      resolved,
      headers: mediaHttpHeadersFor(resolved, pageUrl: pageUrl),
    );
    final stream = provider.resolve(const ImageConfiguration());
    final completer = Completer<ui.Image?>();
    late final ImageStreamListener listener;
    listener = ImageStreamListener(
      (info, _) {
        stream.removeListener(listener);
        final copy = info.image.clone();
        if (!completer.isCompleted) {
          completer.complete(copy);
        } else {
          copy.dispose();
        }
      },
      onError: (Object error, StackTrace? _) {
        debugPrint('quote cover load failed: $error');
        if (!completer.isCompleted) completer.complete(null);
        stream.removeListener(listener);
      },
    );
    stream.addListener(listener);
    return completer.future;
  } catch (error) {
    debugPrint('quote cover load failed: $error');
    return null;
  }
}

String _plainQuote(String quote) {
  var text = quote.trim();
  if (text.startsWith('「')) text = text.substring(1);
  if (text.endsWith('」')) text = text.substring(0, text.length - 1);
  return text;
}

void _paintEdgeFade(
  Canvas canvas,
  Rect quoteRect, {
  Color edgeColor = Colors.white,
  double bottomEdge = 28.0,
}) {
  const edge = 28.0;
  final opaque = edgeColor;
  final clear = edgeColor.withValues(alpha: 0);
  final top = Paint()
    ..shader = LinearGradient(
      begin: Alignment.topCenter,
      end: Alignment.bottomCenter,
      colors: [opaque, clear],
    ).createShader(
      Rect.fromLTWH(quoteRect.left, quoteRect.top, quoteRect.width, edge),
    );
  canvas.drawRect(
    Rect.fromLTWH(quoteRect.left, quoteRect.top, quoteRect.width, edge),
    top,
  );
  final bottom = Paint()
    ..shader = LinearGradient(
      begin: Alignment.bottomCenter,
      end: Alignment.topCenter,
      colors: [opaque, clear],
    ).createShader(
      Rect.fromLTWH(
        quoteRect.left,
        quoteRect.bottom - bottomEdge,
        quoteRect.width,
        bottomEdge,
      ),
    );
  canvas.drawRect(
    Rect.fromLTWH(
      quoteRect.left,
      quoteRect.bottom - bottomEdge,
      quoteRect.width,
      bottomEdge,
    ),
    bottom,
  );
}

class _QuoteShareLoading {
  _QuoteShareLoading(this._entry);

  final OverlayEntry? _entry;
  var _dismissed = false;

  static _QuoteShareLoading show(BuildContext context) {
    if (!context.mounted) return _QuoteShareLoading(null);
    final overlay = Overlay.maybeOf(context, rootOverlay: true);
    if (overlay == null) return _QuoteShareLoading(null);
    final entry = OverlayEntry(
      builder: (context) => const AbsorbPointer(
        child: Center(
          child: Material(
            color: Color(0xFF1F242E),
            borderRadius: BorderRadius.all(Radius.circular(12)),
            child: Padding(
              padding: EdgeInsets.all(16),
              child: SizedBox(
                width: 22,
                height: 22,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: Colors.white,
                ),
              ),
            ),
          ),
        ),
      ),
    );
    overlay.insert(entry);
    return _QuoteShareLoading(entry);
  }

  void dismiss() {
    if (_dismissed) return;
    _dismissed = true;
    final entry = _entry;
    if (entry != null && entry.mounted) entry.remove();
  }
}

Future<void> _shareWithFallback(ShareParams params) async {
  try {
    await SharePlus.instance.share(params);
  } catch (error) {
    final origin = params.sharePositionOrigin;
    if (origin == null || origin == Rect.zero) rethrow;
    debugPrint('quote share retry without origin: $error');
    await SharePlus.instance.share(
      ShareParams(
        files: params.files,
        fileNameOverrides: params.fileNameOverrides,
      ),
    );
  }
}

Rect _effectiveShareOrigin(Rect? buttonOrigin, Size? screenSize) {
  if (screenSize == null) {
    return buttonOrigin ?? Rect.zero;
  }
  final screen = Rect.fromLTWH(0, 0, screenSize.width, screenSize.height);
  if (buttonOrigin != null &&
      buttonOrigin.width > 0 &&
      buttonOrigin.height > 0 &&
      screen.overlaps(buttonOrigin.inflate(1))) {
    return buttonOrigin;
  }
  return Rect.fromLTWH(
    screenSize.width * 0.5 - 1,
    screenSize.height * 0.82,
    2,
    2,
  );
}
