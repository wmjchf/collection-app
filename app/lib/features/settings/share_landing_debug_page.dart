import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:super_collection/core/config/api_config.dart';
import 'package:super_collection/core/ui/app_toast.dart';
import 'package:super_collection/features/share/share_landing_page.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:super_collection/core/ui/app_colors.dart';

/// 仅 debug：输入短码预览 App 对照页 / HTML 落地页。
class ShareLandingDebugPage extends StatefulWidget {
  const ShareLandingDebugPage({super.key});

  @override
  State<ShareLandingDebugPage> createState() => _ShareLandingDebugPageState();
}

class _ShareLandingDebugPageState extends State<ShareLandingDebugPage> {
  final _controller = TextEditingController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  String? _normalizedCode() {
    var raw = _controller.text.trim();
    final m = RegExp(r'/s/([0-9A-Za-z]{6,16})/?').firstMatch(raw);
    if (m != null) raw = m.group(1)!;
    raw = raw.replaceAll(RegExp(r'[^0-9A-Za-z]'), '');
    if (raw.length < 6 || raw.length > 16) return null;
    return raw;
  }

  void _openAppPage() {
    final code = _normalizedCode();
    if (code == null) {
      AppToast.show(context, '请输入有效短码（6～16 位）');
      return;
    }
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => ShareLandingPage(code: code),
      ),
    );
  }

  Future<void> _openHtmlPage() async {
    final code = _normalizedCode();
    if (code == null) {
      AppToast.show(context, '请输入有效短码（6～16 位）');
      return;
    }
    final base = ApiConfig.baseUrl.replaceAll(RegExp(r'/$'), '');
    final uri = Uri.parse('$base/s/$code');
    final ok = await launchUrl(uri, mode: LaunchMode.externalApplication);
    if (!ok && mounted) {
      AppToast.show(context, '无法打开浏览器');
    }
  }

  Future<void> _paste() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final text = (data?.text ?? '').trim();
    if (text.isEmpty) {
      if (mounted) AppToast.show(context, '剪贴板为空');
      return;
    }
    setState(() => _controller.text = text);
  }

  @override
  Widget build(BuildContext context) {
    assert(kDebugMode, 'ShareLandingDebugPage is debug-only');
    return Scaffold(
      backgroundColor: AppColors.of(context).bg,
      appBar: AppBar(
        title: const Text('分享落地页调试'),
        backgroundColor: AppColors.of(context).bg,
        elevation: 0,
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
        children: [
          Text(
            'API：${ApiConfig.baseUrl}',
            style: TextStyle(fontSize: 13, color: AppColors.of(context).muted),
          ),
          const SizedBox(height: 16),
          TextField(
            controller: _controller,
            autofocus: true,
            decoration: InputDecoration(
              labelText: '短码或 /s/… 链接',
              hintText: '例如 Ab12Cd34Ef',
              filled: true,
              fillColor: AppColors.of(context).card,
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: BorderSide.none,
              ),
              suffixIcon: IconButton(
                tooltip: '粘贴',
                onPressed: _paste,
                icon: const Icon(Icons.content_paste_outlined),
              ),
            ),
            textInputAction: TextInputAction.done,
            onSubmitted: (_) => _openAppPage(),
          ),
          const SizedBox(height: 20),
          FilledButton(
            onPressed: _openAppPage,
            style: FilledButton.styleFrom(
              minimumSize: const Size.fromHeight(48),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
            ),
            child: const Text('打开 App 对照页'),
          ),
          const SizedBox(height: 12),
          OutlinedButton(
            onPressed: _openHtmlPage,
            style: OutlinedButton.styleFrom(
              minimumSize: const Size.fromHeight(48),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
            ),
            child: const Text('打开 HTML 落地页'),
          ),
        ],
      ),
    );
  }
}
