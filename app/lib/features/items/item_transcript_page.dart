import 'dart:async';
import 'dart:ui' show BoxHeightStyle, BoxWidthStyle;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:super_collection/core/network/api_client.dart';
import 'package:super_collection/core/ui/app_bottom_sheet.dart';
import 'package:super_collection/core/ui/app_confirm_dialog.dart';
import 'package:super_collection/core/ui/app_orientation.dart';
import 'package:super_collection/core/ui/app_toast.dart';
import 'package:super_collection/core/ui/pro_copy.dart';
import 'package:super_collection/features/items/annotation_note_style.dart';
import 'package:super_collection/features/items/item_models.dart';
import 'package:super_collection/features/items/items_repository.dart';
import 'package:super_collection/features/items/reading_annotation_sheet.dart';
import 'package:super_collection/features/items/reading_quote_share.dart';
import 'package:super_collection/features/items/reading_font_prefs.dart';
import 'package:super_collection/features/items/transcript_display.dart';
import 'package:super_collection/features/items/transcript_models.dart';
import 'package:super_collection/features/settings/usage_repository.dart';
import 'package:super_collection/core/ui/app_colors.dart';

/// 转写文稿全文：底部滑出（可划线高亮 / 批注 / 复制 / 删除）
Future<void> showItemTranscriptSheet(
  BuildContext context, {
  required String text,
  List<TranscriptCue> cues = const [],
  double fontSize = ReadingFontPrefs.defaultSize,
  int? itemId,
  String? segmentKey,
  int? focusAnnotationId,
  Future<void> Function(String quote, Rect? shareOrigin)? onShareQuote,
  String? shareTitle,
  String? shareCoverUrl,
  String? sharePageUrl,
  String? shareSourceHost,
}) {
  return showAppBottomSheet<void>(
    context: context,
    padding: EdgeInsets.zero,
    includeSafeArea: false,
    builder: (context) {
      final h = MediaQuery.sizeOf(context).height * 0.92;
      return SizedBox(
        height: h,
        child: ItemTranscriptPage(
          text: text,
          cues: cues,
          fontSize: fontSize,
          itemId: itemId,
          segmentKey: segmentKey,
          focusAnnotationId: focusAnnotationId,
          onShareQuote: onShareQuote,
          shareTitle: shareTitle,
          shareCoverUrl: shareCoverUrl,
          sharePageUrl: sharePageUrl,
          shareSourceHost: shareSourceHost,
        ),
      );
    },
  );
}

/// 文稿面板内容（由 [showItemTranscriptSheet] 弹出）
class ItemTranscriptPage extends StatefulWidget {
  const ItemTranscriptPage({
    super.key,
    required this.text,
    this.cues = const [],
    this.fontSize = ReadingFontPrefs.defaultSize,
    this.itemId,
    this.segmentKey,
    this.focusAnnotationId,
    this.onShareQuote,
    this.shareTitle,
    this.shareCoverUrl,
    this.sharePageUrl,
    this.shareSourceHost,
  });

  final String text;
  final List<TranscriptCue> cues;
  final double fontSize;
  /// 有 itemId + segmentKey 时支持持久化高亮/批注
  final int? itemId;
  final String? segmentKey;
  /// 打开后滚动到该高亮/批注（如漫游进入）
  final int? focusAnnotationId;
  /// 已有高亮/批注的摘句分享。传入后优先于下方字段。
  final Future<void> Function(String quote, Rect? shareOrigin)? onShareQuote;
  final String? shareTitle;
  final String? shareCoverUrl;
  final String? sharePageUrl;
  final String? shareSourceHost;

  @override
  State<ItemTranscriptPage> createState() => _ItemTranscriptPageState();
}

class _ItemTranscriptPageState extends State<ItemTranscriptPage> {
  Color get _text => AppColors.of(context).text;
  Color get _muted => AppColors.of(context).muted;
  Color get _highlight => AppColors.of(context).highlight;
  Color get _handle => AppColors.of(context).handle;
  Color get _blue => AppColors.of(context).blue;

  final _repo = ItemsRepository();
  final _scrollController = ScrollController();
  List<ItemAnnotation> _annotations = const [];
  bool _isPro = false;
  bool _focusScrollDone = false;
  static int _optimisticAnnId = -1;

  String get _body => widget.text.trim();

  String? get _source {
    final key = (widget.segmentKey ?? '').trim();
    if (widget.itemId == null || key.isEmpty) return null;
    return 'transcript:$key';
  }

  bool get _canAnnotate => _source != null;

  TextStyle get _bodyTextStyle {
    final size = ReadingFontPrefs.clamp(widget.fontSize);
    return TextStyle(
      fontSize: size,
      height: 2.0,
      letterSpacing: 0.15,
      color: AppColors.of(context).text,
    );
  }

  @override
  void initState() {
    super.initState();
    final cached = UsageRefresh.snapshot;
    if (cached != null) {
      _isPro = cached.isPro;
    }
    _load();
    _scheduleFocusScrollFallback();
  }

  OverlayEntry? _highlightMenu;

  @override
  void dispose() {
    _dismissHighlightMenu();
    _scrollController.dispose();
    super.dispose();
  }

  void _dismissHighlightMenu() {
    _highlightMenu?.remove();
    _highlightMenu = null;
  }

  Future<void> _load() async {
    try {
      final usage = await UsageRefresh.ensure();
      if (mounted) {
        setState(() => _isPro = usage.isPro);
      }
    } catch (_) {}
    if (!_canAnnotate) return;
    try {
      final list = await _repo.listAnnotations(widget.itemId!);
      if (!mounted) return;
      final source = _source!;
      setState(() {
        _annotations = list
            .where((a) => a.source == source)
            .toList(growable: false);
      });
      _scheduleFocusScrollFallback();
    } catch (_) {}
  }

  void _onFocusAnnotationRect(Rect localRect, RenderBox stackBox) {
    if (_focusScrollDone || !mounted) return;
    if (!_scrollController.hasClients) return;
    _focusScrollDone = true;

    final scrollCtx =
        _scrollController.position.context.notificationContext;
    final scrollBox = scrollCtx?.findRenderObject() as RenderBox?;
    if (scrollBox == null || !scrollBox.hasSize) return;

    final global = stackBox.localToGlobal(localRect.topLeft);
    final viewportTop = scrollBox.localToGlobal(Offset.zero).dy;
    const align = 0.22;
    final desired = scrollBox.size.height * align;
    final delta = (global.dy - viewportTop) - desired;
    final target = (_scrollController.offset + delta).clamp(
      0.0,
      _scrollController.position.maxScrollExtent,
    );
    _scrollController.jumpTo(target);
  }

  void _scheduleFocusScrollFallback() {
    final id = widget.focusAnnotationId;
    if (id == null || _focusScrollDone) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      Future<void>.delayed(const Duration(milliseconds: 480), () {
        if (!mounted || _focusScrollDone) return;
        _focusScrollByPainter(id);
      });
    });
  }

  void _focusScrollByPainter(int annotationId) {
    if (_focusScrollDone || !_scrollController.hasClients) return;
    final body = _body;
    if (body.isEmpty) return;
    ({int start, int end, ItemAnnotation ann})? target;
    for (final r in _ranges(body)) {
      if (r.ann.id == annotationId) {
        target = r;
        break;
      }
    }
    if (target == null) return;

    final width = MediaQuery.sizeOf(context).width - 44;
    final painter = TextPainter(
      text: TextSpan(
        text: body.substring(0, target.start),
        style: _bodyTextStyle,
      ),
      textDirection: TextDirection.ltr,
    )..layout(maxWidth: width);

    final targetOffset = (painter.height - 80)
        .clamp(0.0, _scrollController.position.maxScrollExtent);
    _focusScrollDone = true;
    _scrollController.jumpTo(targetOffset);
  }

  List<({int start, int end, ItemAnnotation ann})> _ranges(String text) {
    final ranges = <({int start, int end, ItemAnnotation ann})>[];
    for (final ann in _annotations) {
      int? start = ann.startOffset;
      int? end = ann.endOffset;
      if (start == null ||
          end == null ||
          start < 0 ||
          end > text.length ||
          start >= end) {
        final idx = text.indexOf(ann.selectedText);
        if (idx < 0) continue;
        start = idx;
        end = idx + ann.selectedText.length;
      }
      final trimmed = _trimRange(text, start, end);
      if (trimmed.start >= trimmed.end) continue;
      ranges.add((start: trimmed.start, end: trimmed.end, ann: ann));
    }
    ranges.sort((a, b) => a.start.compareTo(b.start));
    return ranges;
  }

  static final _speakerLabelRe = RegExp(r'说话人\s*\d+\s*[：:]');

  List<({int start, int end})> _speakerLabelRanges(String text) {
    return [
      for (final m in _speakerLabelRe.allMatches(text))
        (start: m.start, end: m.end),
    ];
  }

  TextStyle _speakerLabelStyle(TextStyle body) {
    final size = body.fontSize ?? 15;
    return body.copyWith(
      fontSize: (size - 2).clamp(12, size),
      height: 1.45,
      fontWeight: FontWeight.w700,
      color: AppColors.of(context).blue,
      letterSpacing: 0.15,
      backgroundColor: null,
    );
  }

  List<InlineSpan> _spans(String text, TextStyle style) {
    if (text.isEmpty) return const [];
    final highlights = _ranges(text);
    final labels = _speakerLabelRanges(text);
    if (highlights.isEmpty && labels.isEmpty) {
      return [TextSpan(text: text, style: style)];
    }

    final cuts = <int>{0, text.length};
    for (final h in highlights) {
      cuts.add(h.start);
      cuts.add(h.end);
    }
    for (final l in labels) {
      cuts.add(l.start);
      cuts.add(l.end);
    }
    final points = cuts.toList()..sort();
    final labelStyle = _speakerLabelStyle(style);
    final spans = <InlineSpan>[];

    for (var i = 0; i < points.length - 1; i++) {
      final a = points[i];
      final b = points[i + 1];
      if (a >= b) continue;
      final mid = (a + b) ~/ 2;
      final inLabel = labels.any((l) => mid >= l.start && mid < l.end);
      var inNote = false;
      for (final h in highlights) {
        if (mid < h.start || mid >= h.end) continue;
        if (AnnotationNoteStyle.hasNote(h.ann)) {
          inNote = true;
          break;
        }
      }
      var s = inLabel ? labelStyle : style;
      if (inNote) {
        s = s.copyWith(
          decoration: TextDecoration.underline,
          decorationStyle: TextDecorationStyle.dotted,
          decorationColor: _blue,
          decorationThickness: 1.6,
          backgroundColor: null,
        );
      }
      // 纯高亮底色由 Stack 圆角芯片绘制
      spans.add(TextSpan(text: text.substring(a, b), style: s));
    }
    return spans;
  }

  void _clearToolbar(EditableTextState state) {
    ContextMenuController.removeAny();
    state.hideToolbar();
    final value = state.textEditingValue;
    final end = value.selection.isValid ? value.selection.end : 0;
    state.userUpdateTextEditingValue(
      value.copyWith(selection: TextSelection.collapsed(offset: end)),
      SelectionChangedCause.toolbar,
    );
  }

  Future<ItemAnnotation?> _createHighlight(
    String text,
    int start,
    int end, {
    String? note,
    int? replaceOptimisticId,
  }) async {
    final selected = text.trim();
    final source = _source;
    if (selected.isEmpty || widget.itemId == null || source == null) {
      return null;
    }
    try {
      final ann = await _repo.createAnnotation(
        widget.itemId!,
        selectedText: selected,
        startOffset: start,
        endOffset: end,
        note: note,
        source: source,
      );
      if (!mounted) return null;
      setState(() {
        if (replaceOptimisticId != null) {
          _annotations = [
            for (final a in _annotations)
              if (a.id == replaceOptimisticId) ann else a,
          ];
        } else {
          _annotations = [..._annotations, ann];
        }
      });
      return ann;
    } on ApiException catch (e) {
      if (!mounted) return null;
      if (replaceOptimisticId != null) {
        setState(() {
          _annotations = [
            for (final a in _annotations)
              if (a.id != replaceOptimisticId) a,
          ];
        });
      }
      AppToast.show(context, e.message);
      return null;
    }
  }

  Future<void> _onHighlight(
    EditableTextState state,
    String text,
    int start,
    int end,
  ) async {
    final selected = text.trim();
    if (selected.isEmpty || !_canAnnotate) {
      _clearToolbar(state);
      return;
    }
    final optimisticId = _optimisticAnnId--;
    final optimistic = ItemAnnotation(
      id: optimisticId,
      itemId: widget.itemId!,
      source: _source!,
      selectedText: selected,
      startOffset: start,
      endOffset: end,
    );
    setState(() => _annotations = [..._annotations, optimistic]);
    _clearToolbar(state);
    final ann = await _createHighlight(
      text,
      start,
      end,
      replaceOptimisticId: optimisticId,
    );
    if (ann != null && mounted) {
      AppToast.show(context, '已高亮');
    }
  }

  Future<void> _onAddNote(
    EditableTextState state,
    String text,
    int start,
    int end,
  ) async {
    _clearToolbar(state);
    if (!_canAnnotate) return;
    final ann = await showCreateAnnotationNoteSheet(
      context,
      itemId: widget.itemId!,
      selectedText: text,
      startOffset: start,
      endOffset: end,
      source: _source,
      isPro: _isPro,
    );
    if (ann != null && mounted) {
      setState(() => _annotations = [..._annotations, ann]);
      AppToast.show(context, annotationSavedToast(isPro: _isPro));
    }
  }

  Future<void> _onCopy(EditableTextState state, String text) async {
    await Clipboard.setData(ClipboardData(text: text));
    _clearToolbar(state);
    if (!mounted) return;
    AppToast.show(context, '已复制');
  }

  Future<void> _copyAll() async {
    final text = _body;
    if (text.isEmpty) return;
    // 无批注时复制润色后文本（句号空格/分段）；有批注仍用原文，避免与划选偏移不一致
    final out = _canAnnotate ? text : TranscriptDisplay.polishForReading(text);
    await Clipboard.setData(ClipboardData(text: out));
    if (!mounted) return;
    AppToast.show(context, '已复制');
  }

  Future<void> _shareExistingQuote(
    String quote,
    Rect? shareOrigin, {
    String? note,
  }) async {
    final custom = widget.onShareQuote;
    final annotation = note?.trim() ?? '';
    if (custom != null && annotation.isEmpty) {
      await custom(quote, shareOrigin);
      return;
    }
    try {
      await shareReadingQuote(
        context: context,
        quote: quote,
        note: note,
        title: (widget.shareTitle ?? '').trim(),
        coverUrl: widget.shareCoverUrl,
        pageUrl: widget.sharePageUrl,
        sourceHost: widget.shareSourceHost,
        itemId: widget.itemId,
        sharePositionOrigin: shareOrigin,
        screenSize: MediaQuery.sizeOf(context),
      );
    } catch (error, stack) {
      debugPrint('quote share failed: $error\n$stack');
      if (mounted) AppToast.show(context, '分享失败，请稍后重试');
    }
  }

  Future<void> _deleteAnnotation(
    ItemAnnotation ann, {
    required bool highlightOnly,
    bool confirm = true,
  }) async {
    final itemId = widget.itemId;
    if (itemId == null || ann.id < 0) return;
    if (confirm) {
      final title = deleteAnnotationTitle(
        isPro: _isPro,
        highlightOnly: highlightOnly,
      );
      final message =
          highlightOnly ? '取消后该处不再高亮。' : '删除后不可恢复。';
      final confirmLabel = highlightOnly
          ? '确定'
          : deleteAnnotationLabel(
              isPro: _isPro,
              highlightOnly: false,
            );
      final ok = await showAppConfirmDialog(
        context,
        title: title,
        message: message,
        confirmLabel: confirmLabel,
      );
      if (ok != true || !mounted) return;
    }
    try {
      await _repo.deleteAnnotation(itemId, ann.id);
      if (!mounted) return;
      await _load();
      if (mounted) {
        AppToast.show(
          context,
          highlightOnly
              ? '已取消高亮'
              : (_isPro ? '已取消朱批' : '已取消批注'),
        );
      }
    } on ApiException catch (e) {
      if (mounted) AppToast.show(context, e.message);
    } catch (_) {
      if (mounted) {
        AppToast.show(context, '取消失败');
      }
    }
  }

  void _showAnnotationActions(ItemAnnotation ann, Rect globalRect) {
    if (widget.itemId == null || ann.id < 0) return;
    _dismissHighlightMenu();
    final quote = ann.selectedText.trim();
    final note = (ann.note ?? '').trim();
    final highlightOnly = !AnnotationNoteStyle.hasNote(ann);
    final overlay = Overlay.maybeOf(context);
    if (overlay == null) return;
    late final OverlayEntry entry;
    entry = OverlayEntry(
      builder: (ctx) {
        return Stack(
          children: [
            Positioned.fill(
              child: GestureDetector(
                behavior: HitTestBehavior.translucent,
                onTap: _dismissHighlightMenu,
                onPanDown: (_) => _dismissHighlightMenu(),
              ),
            ),
            TextSelectionToolbar(
              anchorAbove: Offset(globalRect.center.dx, globalRect.top),
              anchorBelow: Offset(globalRect.center.dx, globalRect.bottom),
              toolbarBuilder: (context, child) {
                return Material(
                  color: AppColors.of(context).text,
                  elevation: 6,
                  shadowColor: Colors.black26,
                  borderRadius: BorderRadius.circular(8),
                  child: child,
                );
              },
              children: [
                _ToolbarAction(
                  label: highlightOnly
                      ? '取消高亮'
                      : (_isPro ? '取消朱批' : '取消批注'),
                  onTap: () {
                    _dismissHighlightMenu();
                    unawaited(
                      _deleteAnnotation(
                        ann,
                        highlightOnly: highlightOnly,
                        confirm: false,
                      ),
                    );
                  },
                ),
                if (highlightOnly)
                  _ToolbarAction(
                    label: addAnnotationLabel(isPro: _isPro),
                    onTap: () {
                      _dismissHighlightMenu();
                      showAnnotationDetailSheet(
                        context,
                        itemId: widget.itemId!,
                        annotation: ann,
                        onChanged: _load,
                        isPro: _isPro,
                        onShare: _shareExistingQuote,
                      );
                    },
                  ),
                _ToolbarAction(
                  label: '复制',
                  onTap: () async {
                    _dismissHighlightMenu();
                    await Clipboard.setData(ClipboardData(text: quote));
                    if (mounted) AppToast.show(context, '已复制');
                  },
                ),
                _ToolbarAction(
                  label: '分享',
                  onTap: () {
                    _dismissHighlightMenu();
                    unawaited(
                      _shareExistingQuote(
                        quote,
                        null,
                        note: note.isEmpty ? null : note,
                      ),
                    );
                  },
                ),
              ],
            ),
          ],
        );
      },
    );
    _highlightMenu = entry;
    overlay.insert(entry);
  }

  void _openAnnotation(ItemAnnotation ann, Rect globalRect) {
    if (widget.itemId == null || ann.id < 0) return;
    // 高亮 / 批注：点按出操作栏，不再进编辑
    _showAnnotationActions(ann, globalRect);
  }

  Widget _selectionToolbar(
    BuildContext context,
    EditableTextState editableTextState,
  ) {
    final value = editableTextState.textEditingValue;
    final sel = _trimSelection(value.text, value.selection);
    if (!sel.isValid || sel.isCollapsed) {
      return const SizedBox.shrink();
    }
    final selected = sel.textInside(value.text);
    if (selected.trim().isEmpty) {
      return const SizedBox.shrink();
    }
    final anchors = editableTextState.contextMenuAnchors;
    final start = sel.start;
    final end = sel.end;
    return TextSelectionToolbar(
      anchorAbove: anchors.primaryAnchor,
      anchorBelow: anchors.secondaryAnchor ?? anchors.primaryAnchor,
      toolbarBuilder: (context, child) {
        return Material(
          color: AppColors.of(context).text,
          elevation: 6,
          shadowColor: Colors.black26,
          borderRadius: BorderRadius.circular(8),
          child: child,
        );
      },
      children: [
        if (_canAnnotate) ...[
          _ToolbarAction(
            label: '高亮',
            onTap: () => _onHighlight(
              editableTextState,
              selected,
              start,
              end,
            ),
          ),
          _ToolbarAction(
            label: addAnnotationLabel(isPro: _isPro),
            onTap: () => _onAddNote(
              editableTextState,
              selected,
              start,
              end,
            ),
          ),
        ],
        _ToolbarAction(
          label: '复制',
          onTap: () => _onCopy(editableTextState, selected),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final body = _body;
    final size = ReadingFontPrefs.clamp(widget.fontSize);
    final bodyStyle = _bodyTextStyle;
    final ranges = _ranges(body);
    final content = body.isEmpty
        ? Center(
            child: Text(
              '暂无文稿',
              style: TextStyle(fontSize: size, color: _muted),
            ),
          )
        : ListView(
            controller: _scrollController,
            padding: const EdgeInsets.fromLTRB(22, 12, 22, 40),
            children: [
              if (_canAnnotate)
                _TranscriptAnnotatedBody(
                  text: body,
                  spans: _spans(body, bodyStyle),
                  textStyle: bodyStyle,
                  annotations: ranges,
                  noteIndexById: AnnotationNoteStyle.noteIndexById(ranges),
                  contextMenuBuilder: _selectionToolbar,
                  onTapAnnotation: _openAnnotation,
                  focusAnnotationId: widget.focusAnnotationId,
                  onFocusAnnotationRect: _onFocusAnnotationRect,
                )
              else
                TranscriptDisplay(
                  text: body,
                  cues: widget.cues,
                  bodyStyle: bodyStyle,
                ),
            ],
          );

    final tablet = AppOrientation.isTablet(context);
    final sheetRadius = tablet
        ? BorderRadius.circular(20)
        : const BorderRadius.vertical(top: Radius.circular(20));

    return Material(
      color: AppColors.of(context).card,
      borderRadius: sheetRadius,
      clipBehavior: Clip.antiAlias,
      child: SafeArea(
        top: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const SizedBox(height: 12),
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
            Padding(
              padding: const EdgeInsets.fromLTRB(22, 10, 10, 4),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      '文稿',
                      style: TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w600,
                        color: _text,
                      ),
                    ),
                  ),
                  TextButton(
                    onPressed: body.isEmpty ? null : _copyAll,
                    style: TextButton.styleFrom(
                      foregroundColor: AppColors.of(context).blue,
                      disabledForegroundColor: _muted,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 8,
                      ),
                      minimumSize: Size.zero,
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                    child: const Text(
                      '复制',
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            Expanded(child: content),
          ],
        ),
      ),
    );
  }
}

/// 文稿可选中；高亮区域可点开详情（编辑批注 / 删除）。
class _TranscriptAnnotatedBody extends StatefulWidget {
  const _TranscriptAnnotatedBody({
    required this.text,
    required this.spans,
    required this.textStyle,
    required this.annotations,
    required this.noteIndexById,
    required this.contextMenuBuilder,
    required this.onTapAnnotation,
    this.focusAnnotationId,
    this.onFocusAnnotationRect,
  });

  final String text;
  final List<InlineSpan> spans;
  final TextStyle textStyle;
  final List<({int start, int end, ItemAnnotation ann})> annotations;
  final Map<int, int> noteIndexById;
  final EditableTextContextMenuBuilder contextMenuBuilder;
  final void Function(ItemAnnotation ann, Rect globalRect) onTapAnnotation;
  final int? focusAnnotationId;
  final void Function(Rect localRect, RenderBox stackBox)? onFocusAnnotationRect;

  @override
  State<_TranscriptAnnotatedBody> createState() =>
      _TranscriptAnnotatedBodyState();
}

class _TranscriptAnnotatedBodyState extends State<_TranscriptAnnotatedBody> {
  final GlobalKey _textKey = GlobalKey();
  final List<({Rect rect, ItemAnnotation ann, int? noteIndex})> _hits = [];
  int _measureToken = 0;
  int _measureMisses = 0;

  Color get _blue => AppColors.of(context).blue;
  Color get _highlight => AppColors.of(context).highlight;

  @override
  void didUpdateWidget(covariant _TranscriptAnnotatedBody oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.text != widget.text ||
        oldWidget.annotations.length != widget.annotations.length ||
        oldWidget.spans.length != widget.spans.length) {
      _measureMisses = 0;
      _scheduleMeasure();
    }
  }

  void _scheduleMeasure() {
    final token = ++_measureToken;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || token != _measureToken) return;
      _measure();
    });
  }

  RenderEditable? _findRenderEditable() {
    final root = _textKey.currentContext?.findRenderObject();
    if (root == null) return null;
    if (root is RenderEditable) return root;
    RenderEditable? found;
    void visit(RenderObject child) {
      if (found != null) return;
      if (child is RenderEditable) {
        found = child;
        return;
      }
      child.visitChildren(visit);
    }

    root.visitChildren(visit);
    return found;
  }

  void _measure() {
    if (widget.annotations.isEmpty) {
      if (_hits.isNotEmpty) setState(() => _hits.clear());
      return;
    }
    final editable = _findRenderEditable();
    final stackBox = context.findRenderObject() as RenderBox?;
    if (editable == null || stackBox == null || !stackBox.hasSize) {
      if (_measureMisses < 10) {
        _measureMisses++;
        _scheduleMeasure();
      }
      return;
    }
    _measureMisses = 0;
    final origin = editable.localToGlobal(Offset.zero, ancestor: stackBox);
    final next = <({Rect rect, ItemAnnotation ann, int? noteIndex})>[];
    for (final r in widget.annotations) {
      if (r.ann.id < 0) continue;
      final trimmed = _trimRange(widget.text, r.start, r.end);
      if (trimmed.start >= trimmed.end) continue;
      final boxes = editable
          .getBoxesForSelection(
            TextSelection(
              baseOffset: trimmed.start,
              extentOffset: trimmed.end,
            ),
          )
          .where((b) => (b.right - b.left) > 1 && (b.bottom - b.top) > 1)
          .toList(growable: false);
      if (boxes.isEmpty) continue;
      final noteIndex = AnnotationNoteStyle.hasNote(r.ann)
          ? widget.noteIndexById[r.ann.id]
          : null;
      for (var i = 0; i < boxes.length; i++) {
        final box = boxes[i];
        next.add((
          rect: Rect.fromLTRB(
            origin.dx + box.left,
            origin.dy + box.top,
            origin.dx + box.right,
            origin.dy + box.bottom,
          ),
          ann: r.ann,
          noteIndex: (noteIndex != null && i == boxes.length - 1)
              ? noteIndex
              : null,
        ));
      }
    }
    if (!mounted) return;
    setState(() {
      _hits
        ..clear()
        ..addAll(next);
    });

    final focusId = widget.focusAnnotationId;
    final onFocus = widget.onFocusAnnotationRect;
    if (focusId != null && onFocus != null) {
      for (final h in next) {
        if (h.ann.id == focusId) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (!mounted) return;
            onFocus(h.rect, stackBox);
          });
          break;
        }
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    _scheduleMeasure();
    // 与阅读页一致：占满内容栏宽度 + 两端对齐，避免左宽右窄
    return LayoutBuilder(
      builder: (context, constraints) {
        return SizedBox(
          width: constraints.maxWidth,
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              for (final hit in _hits)
                if (AnnotationNoteStyle.isHighlightOnly(hit.ann))
                  AnnotationNoteStyle.highlightChip(
                    hit.rect,
                    color: AppColors.of(context).highlight,
                  ),
              TextSelectionTheme(
                data: TextSelectionThemeData(
                  selectionColor: _highlight,
                  selectionHandleColor: _blue,
                ),
                child: SelectableText.rich(
                  TextSpan(style: widget.textStyle, children: widget.spans),
                  key: _textKey,
                  // 左齐：两端对齐会在英文词间拉出大空档（句号后缺空格时更明显）
                  textAlign: TextAlign.start,
                  contextMenuBuilder: widget.contextMenuBuilder,
                  selectionWidthStyle: BoxWidthStyle.tight,
                  selectionHeightStyle:
                      BoxHeightStyle.includeLineSpacingMiddle,
                ),
              ),
              for (final hit in _hits)
                Positioned(
                  left: hit.rect.left,
                  top: hit.rect.top,
                  width: hit.rect.width,
                  height: hit.rect.height,
                  child: Builder(
                    builder: (hitContext) {
                      return GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: () {
                          final box =
                              hitContext.findRenderObject() as RenderBox?;
                          final global = box == null || !box.hasSize
                              ? Rect.zero
                              : box.localToGlobal(Offset.zero) & box.size;
                          widget.onTapAnnotation(hit.ann, global);
                        },
                        child: const ColoredBox(color: Color(0x00000000)),
                      );
                    },
                  ),
                ),
              for (final hit in _hits)
                if (hit.noteIndex != null)
                  Positioned(
                    left: hit.rect.right + 1,
                    top: hit.rect.top +
                        (hit.rect.height - AnnotationNoteBadge.size) / 2,
                    child: IgnorePointer(
                      child: AnnotationNoteBadge(index: hit.noteIndex!),
                    ),
                  ),
            ],
          ),
        );
      },
    );
  }
}

class _ToolbarAction extends StatelessWidget {
  const _ToolbarAction({required this.label, required this.onTap});

  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(6),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        child: Text(
          label,
          style: const TextStyle(
            color: Colors.white,
            fontSize: 13,
            fontWeight: FontWeight.w500,
          ),
        ),
      ),
    );
  }
}

({int start, int end}) _trimRange(String text, int start, int end) {
  var s = start.clamp(0, text.length);
  var e = end.clamp(0, text.length);
  while (s < e && _isTrimChar(text.codeUnitAt(s))) {
    s++;
  }
  while (e > s && _isTrimChar(text.codeUnitAt(e - 1))) {
    e--;
  }
  return (start: s, end: e);
}

TextSelection _trimSelection(String text, TextSelection sel) {
  if (!sel.isValid || sel.isCollapsed) return sel;
  final t = _trimRange(text, sel.start, sel.end);
  if (t.start == sel.start && t.end == sel.end) return sel;
  if (sel.baseOffset <= sel.extentOffset) {
    return TextSelection(baseOffset: t.start, extentOffset: t.end);
  }
  return TextSelection(baseOffset: t.end, extentOffset: t.start);
}

bool _isTrimChar(int code) {
  return code == 0x20 ||
      code == 0x09 ||
      code == 0x0A ||
      code == 0x0D ||
      code == 0x3000;
}
