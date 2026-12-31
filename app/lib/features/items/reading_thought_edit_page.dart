import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:super_collection/core/ui/app_confirm_dialog.dart';
import 'package:super_collection/core/ui/app_orientation.dart';
import 'package:super_collection/core/ui/app_subpage_app_bar.dart';
import 'package:super_collection/core/ui/app_toast.dart';
import 'package:super_collection/features/items/item_thoughts.dart';
import 'package:super_collection/features/items/items_repository.dart';
import 'package:super_collection/features/items/reading_font_prefs.dart';
import 'package:super_collection/features/items/reading_wiki_relate_sheet.dart';
import 'package:super_collection/core/ui/app_colors.dart';

class ThoughtEditResult {
  const ThoughtEditResult({
    required this.title,
    required this.text,
    this.format = ItemNoteFormat.plain,
    this.deleted = false,
  });

  const ThoughtEditResult.deleted()
      : title = '',
        text = '',
        format = ItemNoteFormat.plain,
        deleted = true;

  final String title;
  /// 纯文本正文。
  final String text;
  final ItemNoteFormat format;
  /// 用户在想法页点删除并确认。
  final bool deleted;
}

/// 兼容旧调用；页内始终可编辑，该枚举不再区分态。
enum ThoughtPageMode { reading, editing }

/// 「写点什么吧」页：始终编辑，返回时自动保存（有正文则回写）。
/// 手机全屏 push；平板居中浮卡（对齐设置子页）。
Future<ThoughtEditResult?> showReadingThoughtEditPage(
  BuildContext context, {
  String? initialTitle,
  String? initialText,
  ItemNoteFormat initialFormat = ItemNoteFormat.plain,
  /// 已废弃：始终编辑；保留参数以免旧调用报错。
  ThoughtPageMode initialMode = ThoughtPageMode.editing,
  /// 划选「关联」时排除当前收藏；来自笔记页时传入。
  int? relateItemId,
  ItemsRepository? repository,
  /// 右上角显示删除（已有条目）；新建不展示。
  bool canDelete = false,
}) {
  final page = ReadingThoughtEditPage(
    initialTitle: initialTitle ?? '',
    initialText: initialText ?? '',
    initialFormat: initialFormat,
    relateItemId: relateItemId,
    repository: repository,
    canDelete: canDelete,
  );

  if (!AppOrientation.isTablet(context)) {
    return Navigator.of(context).push<ThoughtEditResult>(
      MaterialPageRoute(builder: (_) => page),
    );
  }

  final size = MediaQuery.sizeOf(context);
  final width = (size.width * 0.48).clamp(420.0, 560.0);
  final height = (size.height * 0.78).clamp(420.0, 760.0);

  return showGeneralDialog<ThoughtEditResult>(
    context: context,
    barrierDismissible: false,
    barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
    barrierColor: Colors.black.withValues(alpha: 0.36),
    transitionDuration: const Duration(milliseconds: 220),
    pageBuilder: (ctx, animation, secondaryAnimation) {
      return SizedBox.expand(
        child: Center(
          child: Padding(
            padding: EdgeInsets.only(
              bottom: MediaQuery.viewInsetsOf(ctx).bottom,
            ),
            child: Material(
              color: Colors.transparent,
              child: SizedBox(
                width: width,
                height: height,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(16),
                  child: MediaQuery(
                    data: MediaQuery.of(ctx).copyWith(
                      size: Size(width, height),
                      padding: EdgeInsets.zero,
                      viewPadding: EdgeInsets.zero,
                    ),
                    child: page,
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    },
    transitionBuilder: (ctx, animation, secondaryAnimation, child) {
      final curved = CurvedAnimation(
        parent: animation,
        curve: Curves.easeOutCubic,
        reverseCurve: Curves.easeInCubic,
      );
      return FadeTransition(
        opacity: curved,
        child: ScaleTransition(
          scale: Tween<double>(begin: 0.96, end: 1).animate(curved),
          child: child,
        ),
      );
    },
  );
}

class ReadingThoughtEditPage extends StatefulWidget {
  const ReadingThoughtEditPage({
    super.key,
    required this.initialTitle,
    required this.initialText,
    this.initialFormat = ItemNoteFormat.plain,
    /// 已废弃：始终编辑。
    this.initialMode = ThoughtPageMode.editing,
    /// 嵌入笔记浮卡等场景：关闭时回调而不 [Navigator.pop]。
    this.onClose,
    this.relateItemId,
    this.repository,
    this.canDelete = false,
  });

  final String initialTitle;
  final String initialText;
  final ItemNoteFormat initialFormat;
  final ThoughtPageMode initialMode;
  final ValueChanged<ThoughtEditResult?>? onClose;
  final int? relateItemId;
  final ItemsRepository? repository;
  final bool canDelete;

  @override
  State<ReadingThoughtEditPage> createState() => _ReadingThoughtEditPageState();
}

class _ReadingThoughtEditPageState extends State<ReadingThoughtEditPage> {
  Color get _text => AppColors.of(context).text;
  Color get _blue => AppColors.of(context).blue;

  late final TextEditingController _title;
  late final TextEditingController _body;
  late final FocusNode _titleFocus;
  late final FocusNode _bodyFocus;
  /// 与阅读页正文同字号（ReadingFontPrefs）。
  double _bodyFontSize = ReadingFontPrefs.defaultSize;

  TextStyle get _bodyTextStyle => TextStyle(
        fontSize: _bodyFontSize,
        height: 1.85,
        letterSpacing: 0.2,
        color: _text,
        fontWeight: FontWeight.w400,
      );

  Future<void> _loadBodyFontSize() async {
    final size = await ReadingFontPrefs.load();
    if (!mounted || size == _bodyFontSize) return;
    setState(() => _bodyFontSize = size);
  }

  @override
  void initState() {
    super.initState();
    unawaited(_loadBodyFontSize());
    _title = TextEditingController(text: widget.initialTitle);
    _body = TextEditingController(text: widget.initialText);
    _titleFocus = FocusNode();
    _bodyFocus = FocusNode();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (widget.initialText.trim().isEmpty &&
          widget.initialTitle.trim().isEmpty) {
        _titleFocus.requestFocus();
      } else {
        _bodyFocus.requestFocus();
      }
    });
  }

  @override
  void dispose() {
    _title.dispose();
    _body.dispose();
    _titleFocus.dispose();
    _bodyFocus.dispose();
    super.dispose();
  }

  /// 有正文则带回结果（自动保存）；无正文则视为未保存。
  ThoughtEditResult? _resultFromEditors() {
    final text = _body.text.trim();
    if (text.isEmpty) return null;
    return ThoughtEditResult(
      title: _title.text.trim(),
      text: text,
      format: ItemNoteFormat.plain,
    );
  }

  Future<void> _close() async {
    final result = _resultFromEditors();
    final onClose = widget.onClose;
    if (onClose != null) {
      onClose(result);
    } else if (mounted) {
      Navigator.pop(context, result);
    }
  }

  Future<void> _onDelete() async {
    final ok = await showAppConfirmDialog(
      context,
      title: '删除写点什么吧？',
      message: '删除后不可恢复。',
      confirmLabel: '删除',
    );
    if (ok != true || !mounted) return;
    const result = ThoughtEditResult.deleted();
    final onClose = widget.onClose;
    if (onClose != null) {
      onClose(result);
    } else {
      Navigator.pop(context, result);
    }
  }

  Future<void> _onWikiRelate(String text, VoidCallback clearSelection) async {
    final selected = text.trim();
    clearSelection();
    if (selected.isEmpty || !mounted) return;
    await showReadingWikiRelateSheet(
      context,
      selectedText: selected,
      excludeItemId: widget.relateItemId,
      repository: widget.repository ?? ItemsRepository(),
    );
  }

  Widget _selectionToolbar({
    required TextSelectionToolbarAnchors anchors,
    required String selected,
    required VoidCallback clearSelection,
  }) {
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
        _ThoughtToolbarAction(
          label: '关联',
          onTap: () => unawaited(_onWikiRelate(selected, clearSelection)),
        ),
        _ThoughtToolbarAction(
          label: '复制',
          onTap: () async {
            await Clipboard.setData(ClipboardData(text: selected));
            clearSelection();
            if (mounted) AppToast.show(context, '已复制');
          },
        ),
      ],
    );
  }

  EditableTextContextMenuBuilder get _contextMenu {
    return (context, state) {
      final value = state.textEditingValue;
      final sel = value.selection;
      if (!sel.isValid || sel.isCollapsed) {
        return const SizedBox.shrink();
      }
      final selected = sel.textInside(value.text);
      if (selected.trim().isEmpty) {
        return const SizedBox.shrink();
      }
      return _selectionToolbar(
        anchors: state.contextMenuAnchors,
        selected: selected,
        clearSelection: () {
          ContextMenuController.removeAny();
          state.hideToolbar();
          state.userUpdateTextEditingValue(
            value.copyWith(
              selection: TextSelection.collapsed(offset: sel.end),
            ),
            SelectionChangedCause.toolbar,
          );
        },
      );
    };
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) async {
        if (didPop) return;
        await _close();
      },
      child: Scaffold(
        backgroundColor: AppColors.of(context).card,
        appBar: AppSubpageAppBar(
          title: '写点什么吧',
          onLeadingPressed: () => unawaited(_close()),
          actions: widget.canDelete
              ? [
                  IconButton(
                    tooltip: '删除',
                    onPressed: () => unawaited(_onDelete()),
                    icon: Icon(
                      Icons.delete_outline_rounded,
                      size: 22,
                      color: AppColors.of(context).danger,
                    ),
                  ),
                ]
              : null,
        ),
        body: GestureDetector(
          onTap: () => _bodyFocus.requestFocus(),
          behavior: HitTestBehavior.opaque,
          child: ListView(
            padding: const EdgeInsets.fromLTRB(22, 8, 22, 40),
            children: [
              TextField(
                controller: _title,
                focusNode: _titleFocus,
                maxLines: null,
                maxLength: 80,
                textInputAction: TextInputAction.next,
                onSubmitted: (_) => _bodyFocus.requestFocus(),
                contextMenuBuilder: _contextMenu,
                style: TextStyle(
                  fontSize: 28,
                  fontWeight: FontWeight.w700,
                  color: _text,
                  height: 1.25,
                  letterSpacing: -0.3,
                ),
                cursorColor: _blue,
                decoration: InputDecoration(
                  isDense: true,
                  border: InputBorder.none,
                  counterText: '',
                  hintText: '标题',
                  hintStyle: TextStyle(
                    fontSize: 28,
                    fontWeight: FontWeight.w700,
                    color: AppColors.of(context).iconMuted,
                    height: 1.25,
                    letterSpacing: -0.3,
                  ),
                  contentPadding: EdgeInsets.zero,
                ),
              ),
              const SizedBox(height: 14),
              TextField(
                controller: _body,
                focusNode: _bodyFocus,
                maxLines: null,
                minLines: 12,
                maxLength: 2000,
                textAlignVertical: TextAlignVertical.top,
                contextMenuBuilder: _contextMenu,
                style: _bodyTextStyle,
                cursorColor: _blue,
                decoration: const InputDecoration(
                  isDense: true,
                  border: InputBorder.none,
                  counterText: '',
                  contentPadding: EdgeInsets.zero,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ThoughtToolbarAction extends StatelessWidget {
  const _ThoughtToolbarAction({
    required this.label,
    required this.onTap,
  });

  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(6),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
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
