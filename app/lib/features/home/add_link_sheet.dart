import 'package:flutter/material.dart';
import 'package:super_collection/core/analytics/analytics.dart';
import 'package:super_collection/core/network/api_client.dart';
import 'package:super_collection/core/ui/app_orientation.dart';
import 'package:super_collection/core/ui/app_toast.dart';
import 'package:super_collection/core/ui/parse_progress_tracker.dart';
import 'package:super_collection/core/utils/clipboard_utils.dart';
import 'package:super_collection/core/utils/link_utils.dart';
import 'package:super_collection/features/items/item_reading_page.dart';
import 'package:super_collection/features/items/items_repository.dart';
import 'package:super_collection/features/settings/quota_gate.dart';
import 'package:super_collection/core/ui/app_colors.dart';

/// 弹出「添加链接」：手机底部弹层；平板居中弹框。
/// 可预填 [initialUrl]；若为空则尝试读取剪贴板中的 URL。
Future<void> showAddLinkSheet(
  BuildContext context, {
  String? initialUrl,
}) async {
  var url = initialUrl?.trim() ?? '';
  if (url.isEmpty) {
    url = await readClipboardHttpUrl() ?? '';
  }

  if (!context.mounted) return;

  if (AppOrientation.isTablet(context)) {
    await showGeneralDialog<void>(
      context: context,
      barrierDismissible: true,
      barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
      barrierColor: const Color(0x73000000),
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
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 440),
                  child: AddLinkSheet(
                    initialUrl: url,
                    centered: true,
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
    return;
  }

  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    barrierColor: const Color(0x73000000),
    useSafeArea: false,
    builder: (context) {
      return Padding(
        padding: EdgeInsets.only(
          bottom: MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: AddLinkSheet(initialUrl: url),
      );
    },
  );
}

class AddLinkSheet extends StatefulWidget {
  const AddLinkSheet({
    super.key,
    this.initialUrl = '',
    this.centered = false,
  });

  final String initialUrl;

  /// 平板居中弹框：四角圆角、无拖拽条
  final bool centered;

  @override
  State<AddLinkSheet> createState() => _AddLinkSheetState();
}

class _AddLinkSheetState extends State<AddLinkSheet> {
  Color get _text => AppColors.of(context).text;
  Color get _muted => AppColors.of(context).muted;
  Color get _fieldBg => AppColors.of(context).inputBg;
  Color get _blue => AppColors.of(context).blue;
  Color get _blueLoading => AppColors.of(context).blue;
  Color get _handle => AppColors.of(context).handle;

  late final TextEditingController _controller;
  final _items = ItemsRepository();
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.initialUrl);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _close() {
    if (_saving) return;
    Navigator.of(context).pop();
  }

  Future<void> _onSave() async {
    if (_saving) return;
    final url = _controller.text.trim();
    if (!isValidHttpUrl(url)) {
      setState(() => _error = '请输入有效的 http(s) 链接');
      return;
    }

    setState(() {
      _saving = true;
      _error = null;
    });

    try {
      final navigator = Navigator.of(context);
      ParseProgressTracker.begin();
      Analytics.instance.itemSaveStart(source: 'paste');
      final result = await _items.createItem(url);
      if (!mounted) return;
      Analytics.instance.itemSaveSuccess(
        source: 'paste',
        itemId: result.item.id,
        platform: result.item.platform,
        existed: result.existed,
      );
      navigator.pop();
      if (result.existed && result.item.isSuccess) {
        ParseProgressTracker.cancel();
        AppToast.show(context, '该链接已收藏');
      } else {
        // ignore: unawaited_futures
        ParseProgressTracker.watchItem(
          result.item.id,
          initialStatus: result.item.status,
          platform: result.item.platform,
          url: result.item.canonicalUrl ?? result.item.url,
        );
        AppToast.show(
          context,
          result.existed ? '该链接已收藏，继续解析…' : '已保存：${result.item.title ?? ''}',
        );
      }
      navigator.push(
        MaterialPageRoute<void>(
          builder: (_) => ItemReadingPage(
            itemId: result.item.id,
            initialItem: result.item,
            openEntry: 'paste',
          ),
        ),
      );
    } on ApiException catch (e) {
      ParseProgressTracker.cancel();
      Analytics.instance.itemSaveFail(
        source: 'paste',
        errorCode: e.code ?? e.message,
      );
      if (!mounted) return;
      setState(() => _saving = false);
      if (e.isQuotaExceeded || e.isPlanRequired) {
        await handleApiException(context, e);
      } else {
        setState(() => _error = e.message);
      }
    } catch (_) {
      ParseProgressTracker.cancel();
      Analytics.instance.itemSaveFail(source: 'paste', errorCode: 'unknown');
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = '保存失败，请检查网络或后端是否启动';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final bottom = widget.centered ? 0.0 : MediaQuery.paddingOf(context).bottom;
    final radius = widget.centered
        ? BorderRadius.circular(16)
        : const BorderRadius.vertical(top: Radius.circular(20));

    return PopScope(
      canPop: !_saving,
      child: Container(
        width: double.infinity,
        decoration: BoxDecoration(
          color: AppColors.of(context).card,
          borderRadius: radius,
        ),
        padding: EdgeInsets.fromLTRB(
          20,
          widget.centered ? 20 : 12,
          20,
          28 + bottom,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (!widget.centered) ...[
              Container(
                width: 40,
                height: 4,
                decoration: BoxDecoration(
                  color: _handle,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              const SizedBox(height: 14),
            ],
            SizedBox(
              height: 28,
              child: Row(
                children: [
                  Text(
                    '添加链接',
                    style: TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w700,
                      color: _text,
                    ),
                  ),
                  const Spacer(),
                  GestureDetector(
                    onTap: _close,
                    behavior: HitTestBehavior.opaque,
                    child: Text(
                      '取消',
                      style: TextStyle(
                        fontSize: 15,
                        color: _saving ? _muted.withValues(alpha: 0.4) : _muted,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 14),
            Align(
              alignment: Alignment.centerLeft,
              child: Text(
                '链接',
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w500,
                  color: _muted,
                ),
              ),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _controller,
              enabled: !_saving,
              keyboardType: TextInputType.url,
              textInputAction: TextInputAction.done,
              style: TextStyle(fontSize: 13, color: _text),
              onChanged: (_) {
                if (_error != null) setState(() => _error = null);
              },
              onSubmitted: (_) => _onSave(),
              decoration: InputDecoration(
                hintText: '粘贴或输入链接',
                hintStyle: TextStyle(
                  fontSize: 13,
                  color: _muted.withValues(alpha: 0.7),
                ),
                filled: true,
                fillColor: _fieldBg,
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 14,
                ),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: BorderSide.none,
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: BorderSide.none,
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: BorderSide(color: _blue, width: 1.5),
                ),
                disabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: BorderSide.none,
                ),
              ),
            ),
            if (_error != null) ...[
              const SizedBox(height: 8),
              Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  _error!,
                  style: TextStyle(fontSize: 12, color: AppColors.of(context).danger),
                ),
              ),
            ],
            const SizedBox(height: 14),
            SizedBox(
              width: double.infinity,
              height: 48,
              child: FilledButton(
                onPressed: _saving ? null : _onSave,
                style: FilledButton.styleFrom(
                  backgroundColor: _blue,
                  disabledBackgroundColor: _blueLoading,
                  disabledForegroundColor: Colors.white,
                  foregroundColor: Colors.white,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                ),
                child: _saving
                    ? const Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Colors.white,
                            ),
                          ),
                          SizedBox(width: 10),
                          Text(
                            '保存中…',
                            style: TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ],
                      )
                    : const Text(
                        '保存',
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
              ),
            ),
            if (_saving) ...[
              const SizedBox(height: 12),
              Text(
                '正在获取标题并保存',
                style: TextStyle(fontSize: 12, color: _muted),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
