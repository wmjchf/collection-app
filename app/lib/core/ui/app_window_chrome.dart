import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:super_collection/features/settings/appearance_prefs.dart';

/// 把原生窗口底色跟当前 App 外观对齐，避免系统浅色时切深色露出浅底。
abstract final class AppWindowChrome {
  static const _channel = MethodChannel('super_collection/window');

  static String? _lastKey;

  static Future<void> sync({
    required AppearanceMode mode,
    required Brightness brightness,
  }) async {
    if (kIsWeb) return;
    final dark = brightness == Brightness.dark;
    final key = '${mode.storageValue}:${dark ? 'dark' : 'light'}';
    if (_lastKey == key) return;
    _lastKey = key;
    try {
      await _channel.invokeMethod<void>('setAppearance', {
        'mode': mode.storageValue,
        'dark': dark,
      });
    } catch (_) {
      _lastKey = null;
    }
  }
}
