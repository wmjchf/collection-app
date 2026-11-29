import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:share_plus/share_plus.dart';
import 'package:super_collection/core/config/app_brand.dart';
import 'package:super_collection/core/network/media_http_headers.dart';
import 'package:super_collection/features/items/article_markdown.dart';
import 'package:super_collection/features/items/cover_image.dart';
import 'package:super_collection/features/items/items_repository.dart';
import 'package:super_collection/features/items/justified_text.dart';

const _quoteStyle = TextStyle(
  color: Color(0xFF1F242E),
  fontSize: 16,
  height: 1.8,
  letterSpacing: 0.2,
  fontWeight: FontWeight.w400,
);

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
const _platformStyle = TextStyle(
  color: Color(0xFF9AA0A8),
  fontSize: 12,
  height: 1.25,
  fontWeight: FontWeight.w500,
);

/// 分享图正文来源，卡片上用类型名区分。
enum ReadingShareKind {
  quote,
  summary,
  note,
  article,
  annotation;

  /// 空串表示海报上不画类型行（想法不标类型，只留标题或正文）。
  String get label => switch (this) {
        ReadingShareKind.quote => '高亮',
        ReadingShareKind.summary => 'AI 总结',
        ReadingShareKind.note => '',
        ReadingShareKind.article => '文章',
        ReadingShareKind.annotation => '批注',
      };
}

/// 与漫游卡批注块一致（`RoamQuoteCard`）。
const _annotationStyle = TextStyle(
  color: Color(0xFF5C6370),
  fontSize: 13,
  height: 1.45,
  fontWeight: FontWeight.w400,
);

const _annotationGap = 20.0;
const _annotationPadL = 8.0;
const _annotationPadR = 10.0;
const _annotationPadV = 8.0;
const _annotationRadius = 8.0;
const _annotationBg = Color(0xFFF5F7FA);

const _noteChipPadH = 6.0;
const _noteChipPadV = 2.0;
const _noteChipRadius = 4.0;
const _noteChipBg = Color(0xFFE5EDFF);
const _noteChipStyle = TextStyle(
  color: Color(0xFF2F6FED),
  fontSize: 11,
  height: 1.2,
  fontWeight: FontWeight.w600,
);

const _kindStyle = TextStyle(
  color: Color(0xFF8FA394),
  fontSize: 12,
  height: 1.2,
  letterSpacing: 1.2,
  fontWeight: FontWeight.w600,
);

const _entryTitleStyle = TextStyle(
  color: Color(0xFF1F242E),
  fontSize: 15,
  height: 1.3,
  fontWeight: FontWeight.w600,
);

const _entryTitleGap = 12.0;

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
/// 出图完成前在屏幕中央转圈，系统面板弹出前关掉。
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
  Rect? sharePositionOrigin,
  Size? screenSize,
}) async {
  if (_quoteShareInFlight) return;
  _quoteShareInFlight = true;
  final loading = _QuoteShareLoading.show(context);
  try {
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
      title: title?.trim() ?? '',
      coverUrl: coverUrl,
      pageUrl: pageUrl,
      sourceHost: sourceHost?.trim() ?? '',
      entryTitle: entry,
      qrUrl: qrUrl,
      kind: shareKind,
      note: annotation,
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
  double pixelRatio = 3,
}) async {
  final plain = _plainQuote(quote);
  final quotePainter = TextPainter(
    text: TextSpan(text: plain, style: _quoteStyle),
    textDirection: TextDirection.ltr,
  )..layout(maxWidth: _cardWidth - _quotePadX * 2);
  final overflows = kind != ReadingShareKind.summary &&
      quotePainter.height > _quoteMaxHeight + 1;
  final quoteHeight = overflows ? _quoteMaxHeight : quotePainter.height;
  final quoteWidth = _cardWidth - _quotePadX * 2;
  final kindLabel = kind.label;
  final showKind = kindLabel.isNotEmpty;
  final entryText = entryTitle.trim();
  final hasEntryTitle = entryText.isNotEmpty;
  final contentInnerW = _cardWidth - _quotePadX * 2;
  const kindGap = 12.0;
  const kindInlineGap = 10.0;
  // 批注：类型标压在批注正文上方，不占摘句顶栏。
  final kindAboveAnnotation =
      kind == ReadingShareKind.annotation && note.trim().isNotEmpty;
  final showKindInHeader = showKind && !kindAboveAnnotation;
  // 有想法/文章标题时：类型标与标题同一行，类型在前。
  final inlineKindWithTitle = showKindInHeader && hasEntryTitle;
  final annotationTextW =
      contentInnerW - _annotationPadL - _annotationPadR;
  TextPainter? kindPainter;
  if (showKind) {
    kindPainter = TextPainter(
      text: TextSpan(
        text: kindLabel,
        style: kindAboveAnnotation ? _noteChipStyle : _kindStyle,
      ),
      textDirection: TextDirection.ltr,
    )..layout(
        maxWidth: kindAboveAnnotation
            ? math.max(0.0, annotationTextW - _noteChipPadH * 2)
            : contentInnerW,
      );
  }
  TextPainter? entryPainter;
  if (hasEntryTitle) {
    final entryMax = inlineKindWithTitle
        ? math.max(
            0.0,
            contentInnerW - kindPainter!.width - kindInlineGap,
          )
        : contentInnerW;
    entryPainter = TextPainter(
      text: TextSpan(text: entryText, style: _entryTitleStyle),
      textDirection: TextDirection.ltr,
    )..layout(maxWidth: entryMax);
  }
  final double headerBlock;
  if (inlineKindWithTitle) {
    headerBlock =
        math.max(kindPainter!.height, entryPainter!.height) + _entryTitleGap;
  } else if (showKindInHeader) {
    headerBlock = kindPainter!.height + kindGap;
  } else if (hasEntryTitle) {
    headerBlock = entryPainter!.height + _entryTitleGap;
  } else {
    headerBlock = 0.0;
  }
  final cover = await _loadCover(coverUrl, pageUrl);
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
      text: TextSpan(
        text: title,
        style: const TextStyle(
          color: Color(0xFF1F242E),
          fontSize: 15,
          height: 1.4,
          fontWeight: FontWeight.w600,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout(maxWidth: titleMaxWidth);
  }
  TextPainter? hostPainter;
  if (hasHost) {
    hostPainter = TextPainter(
      text: TextSpan(text: hostText, style: _platformStyle),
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
          _annotationStyle,
          annotationTextW,
        );
  final annotationPainters = <TextPainter>[
    for (final line in annotationLines)
      TextPainter(
        text: TextSpan(
          text: line.text.isEmpty ? ' ' : line.text,
          style: line.spacing == 0
              ? _annotationStyle
              : _annotationStyle.copyWith(letterSpacing: line.spacing),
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
      ? kindPainter.height + _noteChipPadV * 2 + 8.0
      : 0.0;
  final annotationInnerH = annotationKindBlock + annotationHeight;
  final annotationBlock = annotationPainters.isEmpty
      ? 0.0
      : _annotationGap + _annotationPadV * 2 + annotationInnerH;

  final coverBlock = cover == null ? 0.0 : _coverHeight;
  final headerTop = coverBlock + _padTop;
  final quoteTop = headerTop + headerBlock;
  final contentW = _cardWidth;
  final contentH = quoteTop +
      quoteHeight +
      annotationBlock +
      _footerGap +
      footerHeight +
      _padBottom;

  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  canvas.scale(pixelRatio);
  canvas.drawRect(
    Rect.fromLTWH(0, 0, contentW, contentH),
    Paint()..color = Colors.white,
  );

  if (cover != null) {
    _paintCover(
      canvas,
      cover,
      Rect.fromLTWH(0, 0, contentW, _coverHeight),
      contain: CoverImage.isBrandIconUrl(coverUrl),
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
    );
  }
  if (annotationPainters.isNotEmpty) {
    final bgTop = quoteTop + quoteHeight + _annotationGap;
    final bgRect = RRect.fromRectAndRadius(
      Rect.fromLTWH(
        _quotePadX,
        bgTop,
        quoteWidth,
        _annotationPadV * 2 + annotationInnerH,
      ),
      const Radius.circular(_annotationRadius),
    );
    canvas.drawRRect(bgRect, Paint()..color = _annotationBg);
    var annotationTop = bgTop + _annotationPadV;
    final textLeft = _quotePadX + _annotationPadL;
    if (kindAboveAnnotation && kindPainter != null) {
      final chipW = kindPainter.width + _noteChipPadH * 2;
      final chipH = kindPainter.height + _noteChipPadV * 2;
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(textLeft, annotationTop, chipW, chipH),
          const Radius.circular(_noteChipRadius),
        ),
        Paint()..color = _noteChipBg,
      );
      kindPainter.paint(
        canvas,
        Offset(
          textLeft + _noteChipPadH,
          annotationTop +
              _noteChipPadV -
              (glyphTop(kindPainter) ?? 0),
        ),
      );
      annotationTop += chipH + 8.0;
    }
    for (final painter in annotationPainters) {
      painter.paint(canvas, Offset(textLeft, annotationTop));
      annotationTop += painter.height;
    }
  }

  final footerTop = quoteTop + quoteHeight + annotationBlock + _footerGap;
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
    eyeStyle: const QrEyeStyle(
      eyeShape: QrEyeShape.circle,
      color: Color(0xFF1F242E),
    ),
    dataModuleStyle: const QrDataModuleStyle(
      dataModuleShape: QrDataModuleShape.circle,
      color: Color(0xFF1F242E),
    ),
  ).paint(canvas, const Size(_qrSize, _qrSize));
  canvas.restore();

  quotePainter.dispose();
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

void _paintCover(
  Canvas canvas,
  ui.Image image,
  Rect dest, {
  required bool contain,
  bool circular = false,
}) {
  canvas.save();
  if (circular) {
    canvas.clipPath(Path()..addOval(dest));
  } else {
    canvas.clipRect(dest);
  }
  if (contain) {
    canvas.drawRect(dest, Paint()..color = Colors.white);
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

void _paintEdgeFade(Canvas canvas, Rect quoteRect) {
  const edge = 28.0;
  final top = Paint()
    ..shader = const LinearGradient(
      begin: Alignment.topCenter,
      end: Alignment.bottomCenter,
      colors: [Colors.white, Color(0x00FFFFFF)],
    ).createShader(Rect.fromLTWH(quoteRect.left, quoteRect.top, quoteRect.width, edge));
  canvas.drawRect(
    Rect.fromLTWH(quoteRect.left, quoteRect.top, quoteRect.width, edge),
    top,
  );
  final bottom = Paint()
    ..shader = const LinearGradient(
      begin: Alignment.bottomCenter,
      end: Alignment.topCenter,
      colors: [Colors.white, Color(0x00FFFFFF)],
    ).createShader(
      Rect.fromLTWH(
        quoteRect.left,
        quoteRect.bottom - edge,
        quoteRect.width,
        edge,
      ),
    );
  canvas.drawRect(
    Rect.fromLTWH(
      quoteRect.left,
      quoteRect.bottom - edge,
      quoteRect.width,
      edge,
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
