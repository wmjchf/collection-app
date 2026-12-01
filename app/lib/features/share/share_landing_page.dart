import 'package:flutter/material.dart';
import 'package:super_collection/core/network/api_client.dart';
import 'package:super_collection/core/config/app_brand.dart';
import 'package:super_collection/features/auth/auth_repository.dart';
import 'package:super_collection/features/shortcuts/app_navigator.dart';
import 'package:super_collection/features/shortcuts/shortcut_inbound.dart';

/// App 内分享对照页：内容对齐 `/s/{code}` 落地页，底部一键收藏原文。
class ShareLandingPage extends StatefulWidget {
  const ShareLandingPage({super.key, required this.code});

  final String code;

  @override
  State<ShareLandingPage> createState() => _ShareLandingPageState();
}

class _ShareLandingPageState extends State<ShareLandingPage> {
  static const _field = Color(0xFF070B14);
  static const _text = Color(0xFFEEF2F8);
  static const _muted = Color(0x94EEF2F8);
  static const _brand = Color(0xFF9BB8F5);
  static const _kind = Color(0xFF8FA394);
  static const _note = Color(0x9EEEF2F8);
  static const _blue = Color(0xFF2F6FED);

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
      case 'article':
        return '文章';
      case 'annotation':
        return '批注';
      default:
        return '';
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
    return Scaffold(
      backgroundColor: _field,
      appBar: AppBar(
        backgroundColor: _field,
        foregroundColor: _text,
        elevation: 0,
        title: Text(
          AppBrand.name,
          style: const TextStyle(
            fontSize: 18,
            fontWeight: FontWeight.w600,
            letterSpacing: 2.5,
            color: _brand,
          ),
        ),
      ),
      body: _loading
          ? const Center(
              child: CircularProgressIndicator(color: _brand),
            )
          : _error != null
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Text(
                      _error!,
                      textAlign: TextAlign.center,
                      style: const TextStyle(color: _muted, fontSize: 15),
                    ),
                  ),
                )
              : _buildBody(),
      bottomNavigationBar: _snap == null || _error != null
          ? null
          : SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(22, 8, 22, 16),
                child: FilledButton(
                  onPressed: _saving ? null : _collect,
                  style: FilledButton.styleFrom(
                    backgroundColor: _blue,
                    foregroundColor: Colors.white,
                    disabledBackgroundColor: _blue.withValues(alpha: 0.5),
                    minimumSize: const Size.fromHeight(48),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(999),
                    ),
                  ),
                  child: Text(
                    _saving ? '收藏中…' : '一键收藏',
                    style: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ),
            ),
    );
  }

  Widget _buildBody() {
    final snap = _snap!;
    final quote = snap.quote.trim();
    final note = (snap.note ?? '').trim();
    final entry = (snap.entryTitle ?? '').trim();
    final kind = _kindLabel;
    final kindAboveNote = snap.kind == 'annotation' && note.isNotEmpty;
    final cover = (snap.coverUrl ?? '').trim();

    return ListView(
      padding: const EdgeInsets.fromLTRB(22, 8, 22, 24),
      children: [
        if (cover.isNotEmpty) ...[
          ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: AspectRatio(
              aspectRatio: 2,
              child: Image.network(
                cover,
                fit: BoxFit.cover,
                errorBuilder: (context, error, stackTrace) =>
                    const SizedBox.shrink(),
              ),
            ),
          ),
          const SizedBox(height: 28),
        ],
        if ((!kindAboveNote && kind.isNotEmpty) || entry.isNotEmpty) ...[
          Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 10,
            runSpacing: 6,
            children: [
              if (!kindAboveNote && kind.isNotEmpty)
                Text(
                  kind,
                  style: const TextStyle(
                    color: _kind,
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    letterSpacing: 1.2,
                  ),
                ),
              if (entry.isNotEmpty)
                Text(
                  entry,
                  style: const TextStyle(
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
            style: const TextStyle(
              color: _text,
              fontSize: 16,
              height: 1.8,
              fontWeight: FontWeight.w400,
            ),
          ),
        if (note.isNotEmpty) ...[
          const SizedBox(height: 20),
          if (kindAboveNote)
            const Padding(
              padding: EdgeInsets.only(bottom: 8),
              child: Text(
                '批注',
                style: TextStyle(
                  color: _kind,
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  letterSpacing: 1.2,
                ),
              ),
            ),
          Text(
            note,
            style: const TextStyle(
              color: _note,
              fontSize: 14,
              height: 1.7,
            ),
          ),
        ],
        const SizedBox(height: 36),
        Text(
          _displayTitle,
          style: const TextStyle(
            color: _text,
            fontSize: 18,
            fontWeight: FontWeight.w600,
            height: 1.4,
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
