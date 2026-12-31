import 'package:flutter/material.dart';
import 'package:super_collection/core/network/api_client.dart';
import 'package:super_collection/core/network/media_http_headers.dart';
import 'package:super_collection/core/ui/app_subpage_app_bar.dart';
import 'package:super_collection/core/ui/parse_progress_banner.dart';
import 'package:super_collection/core/ui/parse_progress_controller.dart';
import 'package:super_collection/features/auth/auth_repository.dart';
import 'package:super_collection/features/shortcuts/app_navigator.dart';
import 'package:super_collection/features/shortcuts/shortcut_inbound.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:super_collection/core/ui/app_colors.dart';

/// App 内分享对照页：排版/内容对齐 `/s/{code}` HTML；背景随 App 外观。
/// 标题下「阅读原文」；底栏常驻「收藏原文」。
class ShareLandingPage extends StatefulWidget {
  const ShareLandingPage({super.key, required this.code});

  final String code;

  @override
  State<ShareLandingPage> createState() => _ShareLandingPageState();
}

class _ShareLandingPageState extends State<ShareLandingPage> {
  Color get _bg => AppColors.of(context).bg;
  Color get _text => AppColors.of(context).text;
  Color get _muted => AppColors.of(context).faint;
  Color get _blue => AppColors.of(context).blue;
  Color get _kind => AppColors.of(context).kind;
  Color get _note => AppColors.of(context).note;
  static const _inset = 22.0;

  bool _loading = true;
  String? _error;
  _ShareSnapshot? _snap;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final code = widget.code.trim();
    if (code.isEmpty) {
      setState(() {
        _loading = false;
        _error = '分享不存在';
      });
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final raw = await ApiClient().get(
        '/api/public/shares/${Uri.encodeComponent(code)}',
        skipAuthRefresh: true,
        handleExpiry: false,
      );
      if (!mounted) return;
      setState(() {
        _snap = _ShareSnapshot.fromJson(raw);
        _loading = false;
      });
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = e.statusCode == 404 ? '分享不存在' : e.message;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = '加载失败，请稍后重试';
      });
    }
  }

  String get _displayTitle {
    final t = (_snap?.title ?? '').trim();
    if (t.isEmpty) return '《未命名内容》';
    if (t.startsWith('《') && t.endsWith('》')) return t;
    return '《$t》';
  }

  String get _kindLabel {
    switch (_snap?.kind) {
      case 'quote':
        return '高亮';
      case 'summary':
        return 'AI 总结';
      case 'note':
        return '写点什么吧';
      case 'article':
        return '文章';
      case 'annotation':
        return '批注';
      default:
        return '';
    }
  }

  String _stripCornerQuotes(String raw) {
    var q = raw.trim();
    if (q.startsWith('「')) q = q.substring(1);
    if (q.endsWith('」')) q = q.substring(0, q.length - 1);
    return q.trim();
  }

  Future<void> _openOriginal() async {
    final raw = (_snap?.url ?? '').trim();
    if (raw.isEmpty) {
      AppNavigator.showSnackBar('这篇分享没有原文链接');
      return;
    }
    final uri = Uri.tryParse(raw);
    if (uri == null) {
      AppNavigator.showSnackBar('原文链接无效');
      return;
    }
    final ok = await launchUrl(uri, mode: LaunchMode.externalApplication);
    if (!ok && mounted) {
      AppNavigator.showSnackBar('无法打开原文');
    }
  }

  Future<void> _collect() async {
    final url = (_snap?.url ?? '').trim();
    if (url.isEmpty) {
      AppNavigator.showSnackBar('这篇分享没有可收藏的原文链接');
      return;
    }
    if (_saving) return;
    final session = await AuthRepository().readSession();
    if (session == null) {
      AppNavigator.showSnackBar('请先登录，登录后可收藏原文');
      return;
    }
    setState(() => _saving = true);
    try {
      await ShortcutInbound.saveHttpUrl(url, source: 'share_landing');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final showCollectBar = !_loading && _error == null;
    final hasUrl = ((_snap?.url ?? '').trim()).isNotEmpty;
    return Scaffold(
      backgroundColor: _bg,
      appBar: const AppSubpageAppBar(title: '分享'),
      body: _loading
          ? Center(child: CircularProgressIndicator(color: _blue))
          : _error != null
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Text(
                      _error!,
                      textAlign: TextAlign.center,
                      style: TextStyle(color: _muted, fontSize: 15),
                    ),
                  ),
                )
              : _buildBody(),
      bottomNavigationBar: showCollectBar
          ? SafeArea(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                    child: ParseProgressBanner(
                      controller: ParseProgressController.instance,
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(22, 0, 22, 16),
                    child: FilledButton(
                      onPressed: (_saving || !hasUrl) ? null : _collect,
                      style: FilledButton.styleFrom(
                        backgroundColor: _blue,
                        foregroundColor: Colors.white,
                        disabledBackgroundColor: _blue.withValues(alpha: 0.35),
                        disabledForegroundColor: Colors.white70,
                        minimumSize: const Size.fromHeight(48),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(999),
                        ),
                      ),
                      child: Text(
                        _saving ? '收藏中…' : '收藏原文',
                        style: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            )
          : null,
    );
  }

  Widget _buildBody() {
    final snap = _snap!;
    final quote = _stripCornerQuotes(snap.quote);
    final note = (snap.note ?? '').trim();
    final entry = (snap.entryTitle ?? '').trim();
    final kindAboveNote = snap.kind == 'annotation' && note.isNotEmpty;
    // 写点什么吧：类型与标题合成一行（同类型标字号），对齐海报/漫游
    final foldThought = snap.kind == 'note';
    final kind = foldThought
        ? (entry.isEmpty ? '写点什么吧' : '写点什么吧 · $entry')
        : _kindLabel;
    final showEntrySeparate = entry.isNotEmpty && !foldThought;
    final cover = (snap.coverUrl ?? '').trim();
    final hasUrl = (snap.url ?? '').trim().isNotEmpty;
    final showHeading =
        (!kindAboveNote && kind.isNotEmpty) || showEntrySeparate;

    return ListView(
      padding: const EdgeInsets.fromLTRB(_inset, 12, _inset, 28),
      children: [
        if (cover.isNotEmpty) ...[
          AspectRatio(
            aspectRatio: 2,
            child: ColoredBox(
              color: AppColors.of(context).skeleton,
              child: Image.network(
                resolveMediaUrl(cover),
                fit: BoxFit.cover,
                width: double.infinity,
                headers: mediaHttpHeadersFor(
                  resolveMediaUrl(cover),
                  pageUrl: snap.url,
                ),
                gaplessPlayback: true,
                filterQuality: FilterQuality.low,
                errorBuilder: (context, error, stackTrace) =>
                    const SizedBox.shrink(),
              ),
            ),
          ),
        ],
        Padding(
          padding: EdgeInsets.only(top: cover.isNotEmpty ? 28 : 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (showHeading) ...[
                Wrap(
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 10,
                  runSpacing: 6,
                  children: [
                    if (!kindAboveNote && kind.isNotEmpty)
                      Text(
                        kind,
                        style: TextStyle(
                          color: _kind,
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          letterSpacing: 1.2,
                          height: 1.2,
                        ),
                      ),
                    if (showEntrySeparate)
                      Text(
                        entry,
                        style: TextStyle(
                          color: _text,
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                          height: 1.3,
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 12),
              ],
              if (quote.isNotEmpty)
                Text(
                  quote,
                  style: TextStyle(
                    color: _text,
                    fontSize: 16,
                    height: 1.8,
                    letterSpacing: 0.2,
                    fontWeight: FontWeight.w400,
                  ),
                ),
              if (note.isNotEmpty) ...[
                const SizedBox(height: 20),
                if (kindAboveNote)
                  Padding(
                    padding: EdgeInsets.only(bottom: 8),
                    child: Text(
                      '批注',
                      style: TextStyle(
                        color: _kind,
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        letterSpacing: 1.2,
                        height: 1.2,
                      ),
                    ),
                  ),
                Text(
                  note,
                  style: TextStyle(
                    color: _note,
                    fontSize: 14,
                    height: 1.7,
                    fontWeight: FontWeight.w400,
                  ),
                ),
              ],
              const SizedBox(height: 36),
              Text(
                _displayTitle,
                style: TextStyle(
                  color: _text,
                  fontSize: 18,
                  fontWeight: FontWeight.w600,
                  height: 1.4,
                ),
              ),
              if (hasUrl) ...[
                const SizedBox(height: 14),
                GestureDetector(
                  onTap: _openOriginal,
                  behavior: HitTestBehavior.opaque,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        '阅读原文',
                        style: TextStyle(
                          color: _blue,
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                          letterSpacing: 0.56,
                          height: 1.3,
                        ),
                      ),
                      Padding(
                        padding: EdgeInsets.only(left: 4),
                        child: Text(
                          '›',
                          style: TextStyle(
                            color: AppColors.of(context).blue,
                            fontSize: 15,
                            fontWeight: FontWeight.w500,
                            height: 1,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

class _ShareSnapshot {
  const _ShareSnapshot({
    required this.title,
    required this.quote,
    required this.kind,
    this.entryTitle,
    this.url,
    this.coverUrl,
    this.note,
  });

  final String? title;
  final String? entryTitle;
  final String? url;
  final String? coverUrl;
  final String quote;
  final String? note;
  final String kind;

  factory _ShareSnapshot.fromJson(Map<String, dynamic> json) {
    return _ShareSnapshot(
      title: json['title'] as String?,
      entryTitle: json['entryTitle'] as String?,
      url: json['url'] as String?,
      coverUrl: json['coverUrl'] as String?,
      quote: (json['quote'] as String?) ?? '',
      note: json['note'] as String?,
      kind: (json['kind'] as String?) ?? 'quote',
    );
  }
}
