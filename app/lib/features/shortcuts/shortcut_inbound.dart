import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:super_collection/core/analytics/analytics.dart';
import 'package:super_collection/core/network/api_client.dart';
import 'package:super_collection/core/network/client_page_fetch.dart';
import 'package:super_collection/core/ui/parse_progress_controller.dart';
import 'package:super_collection/core/ui/parse_progress_tracker.dart';
import 'package:super_collection/core/utils/clipboard_utils.dart';
import 'package:super_collection/core/utils/link_utils.dart';
import 'package:super_collection/features/auth/auth_repository.dart';
import 'package:super_collection/features/items/items_repository.dart';
import 'package:super_collection/features/share/share_landing_page.dart';
import 'package:super_collection/features/shortcuts/app_navigator.dart';

/// 处理 `supercollection://save` / `supercollection://save?url=` /
/// `supercollection://share?code=`，以及系统分享 / 快捷指令传入的 HTTP 链接。
class ShortcutInbound {
  ShortcutInbound._();

  static const _pendingKey = 'pending_shortcut_uri';
  static const _shareDedupWindow = Duration(seconds: 2);
  static bool _handling = false;
  static String? _lastShareCode;
  static DateTime? _lastShareAt;

  static bool get _overlayReady {
    final ctx = ClientPageFetch.overlayContext;
    return ctx != null && ctx.mounted;
  }

  static bool get _navReady => AppNavigator.key.currentState != null;

  static Future<void> handleUri(Uri uri, {String source = 'shortcut'}) async {
    if (uri.scheme != 'supercollection') {
      // 若以后 Universal Link 打开 `/s/{code}`，可在此分流
      return;
    }

    final isShare = uri.host == 'share' ||
        uri.path == '/share' ||
        uri.pathSegments.contains('share');
    if (isShare) {
      final code = (uri.queryParameters['code'] ?? '').trim();
      if (code.isEmpty) return;
      await openShareLanding(code);
      return;
    }

    final isSave = uri.host == 'save' ||
        uri.path == '/save' ||
        uri.pathSegments.contains('save');
    if (!isSave) return;

    final session = await AuthRepository().readSession();
    if (session == null) {
      await _storePending(uri, source: source);
      AppNavigator.showSnackBar('请先登录，登录后将自动保存链接');
      return;
    }

    // 冷启动时 deep link 往往早于 MainShell：此时无 Overlay，本机 WebView 抓页会失败，
    // 服务端又可能把短链图文误判成视频。先挂起，等主壳就绪再执行。
    if (!_overlayReady) {
      await _storePending(uri, source: source);
      return;
    }

    await _executeSave(uri, source: source);
  }

  /// 打开分享对照页；导航未就绪时挂起，等 [flushPending]。
  /// 同 code 短时去重，避免 getInitialLink + stream / pending flush 双开。
  static Future<void> openShareLanding(String code) async {
    final c = code.trim();
    if (c.isEmpty) return;

    final now = DateTime.now();
    if (_lastShareCode == c &&
        _lastShareAt != null &&
        now.difference(_lastShareAt!) < _shareDedupWindow) {
      return;
    }

    if (!_navReady) {
      await _storePending(
        Uri(scheme: 'supercollection', host: 'share', queryParameters: {
          'code': c,
        }),
        source: 'share_landing',
      );
      return;
    }

    _lastShareCode = c;
    _lastShareAt = now;
    final nav = AppNavigator.key.currentState!;
    await nav.push(
      MaterialPageRoute<void>(
        builder: (_) => ShareLandingPage(code: c),
      ),
    );
  }

  /// 系统分享等场景：直接保存 HTTP 链接（不读剪贴板、不清空剪贴板）。
  static Future<void> saveHttpUrl(String url, {String source = 'share'}) async {
    final trimmed = url.trim();
    if (!isValidHttpUrl(trimmed)) return;
    await handleUri(
      Uri(
        scheme: 'supercollection',
        host: 'save',
        queryParameters: {'url': trimmed},
      ),
      source: source,
    );
  }

  /// 登录成功或进入主壳后调用，消化待处理的快捷指令。
  static Future<void> flushPending() async {
    if (!_overlayReady) return;
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_pendingKey);
    if (raw == null || raw.isEmpty) return;
    await prefs.remove(_pendingKey);
    final source = prefs.getString('${_pendingKey}_source') ?? 'shortcut';
    await prefs.remove('${_pendingKey}_source');
    final uri = Uri.tryParse(raw);
    if (uri == null) return;
    await handleUri(uri, source: source);
  }

  static Future<void> _storePending(Uri uri, {required String source}) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_pendingKey, uri.toString());
    await prefs.setString('${_pendingKey}_source', source);
  }

  static Future<void> _executeSave(Uri uri, {required String source}) async {
    if (_handling) return;
    _handling = true;
    var saveSource = source;
    try {
      var url = uri.queryParameters['url']?.trim() ?? '';
      final usedClipboard = url.isEmpty;
      if (usedClipboard) {
        url = await _readClipboardUrl() ?? '';
        saveSource = 'shortcut';
      }
      if (!isValidHttpUrl(url)) {
        Analytics.instance.itemSaveFail(
          source: saveSource,
          errorCode: url.isEmpty ? 'empty_url' : 'invalid_url',
        );
        AppNavigator.showSnackBar(
          url.isEmpty
              ? (usedClipboard ? '剪贴板里没有链接' : '未识别到有效链接')
              : '链接无效，请检查后重试',
        );
        return;
      }

      Analytics.instance.itemSaveStart(source: saveSource);
      ParseProgressTracker.begin();
      final result = await ItemsRepository().createItem(url);
      Analytics.instance.itemSaveSuccess(
        source: saveSource,
        itemId: result.item.id,
        platform: result.item.platform,
        existed: result.existed,
      );
      // 仅「从剪贴板保存」时清空，避免系统分享误清用户剪贴板
      if (usedClipboard) {
        await clearClipboard();
      }
      await ParseProgressTracker.pingLists();
      if (result.existed && result.item.isSuccess) {
        ParseProgressTracker.cancel();
        AppNavigator.showSnackBar('该链接已收藏');
      } else {
        final fromShareLanding = saveSource == 'share_landing';
        // ignore: unawaited_futures
        ParseProgressTracker.watchItem(
          result.item.id,
          initialStatus: result.item.status,
          platform: result.item.platform,
          url: result.item.canonicalUrl ?? result.item.url,
          onSettled: fromShareLanding
              ? () async {
                  // 分享页：解析完成后再提示，避免入库瞬间就弹「已加入收藏」
                  if (ParseProgressController.instance.phase ==
                      ParseProgressPhase.success) {
                    AppNavigator.showSnackBar('已加入收藏');
                  }
                }
              : null,
        );
        if (!fromShareLanding) {
          AppNavigator.showSnackBar('已加入收藏');
        }
      }
    } on ApiException catch (e) {
      ParseProgressTracker.cancel();
      Analytics.instance.itemSaveFail(
        source: saveSource,
        errorCode: e.code ?? e.message,
      );
      AppNavigator.showSnackBar(e.message);
    } catch (_) {
      ParseProgressTracker.cancel();
      Analytics.instance.itemSaveFail(
        source: saveSource,
        errorCode: 'unknown',
      );
      AppNavigator.showSnackBar('保存失败，请稍后重试');
    } finally {
      _handling = false;
    }
  }

  static Future<String?> _readClipboardUrl() => readClipboardHttpUrl();
}
