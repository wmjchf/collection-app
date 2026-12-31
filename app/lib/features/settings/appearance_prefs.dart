import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 外观：跟随系统 / 浅色 / 深色。默认跟随系统。
enum AppearanceMode { system, light, dark }

extension AppearanceModeX on AppearanceMode {
  String get storageValue => switch (this) {
        AppearanceMode.system => 'system',
        AppearanceMode.light => 'light',
        AppearanceMode.dark => 'dark',
      };

  String get label => switch (this) {
        AppearanceMode.system => '跟随系统',
        AppearanceMode.light => '浅色',
        AppearanceMode.dark => '深色',
      };

  ThemeMode get themeMode => switch (this) {
        AppearanceMode.system => ThemeMode.system,
        AppearanceMode.light => ThemeMode.light,
        AppearanceMode.dark => ThemeMode.dark,
      };

  static AppearanceMode fromStorage(String? raw) {
    return switch (raw) {
      'light' => AppearanceMode.light,
      'dark' => AppearanceMode.dark,
      _ => AppearanceMode.system,
    };
  }
}

class AppearancePrefs extends ChangeNotifier {
  AppearancePrefs._();

  static final AppearancePrefs instance = AppearancePrefs._();

  static const _key = 'appearance_mode';

  AppearanceMode _mode = AppearanceMode.system;
  bool _loaded = false;
  Future<void>? _loading;

  AppearanceMode get mode => _mode;
  ThemeMode get themeMode => _mode.themeMode;
  bool get loaded => _loaded;

  Future<void> ensureLoaded() {
    if (_loaded) return Future.value();
    return _loading ??= _load();
  }

  Future<void> _load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      _mode = AppearanceModeX.fromStorage(prefs.getString(_key));
    } catch (_) {
      _mode = AppearanceMode.system;
    }
    _loaded = true;
    _loading = null;
    notifyListeners();
  }

  Future<void> setMode(AppearanceMode mode) async {
    if (_mode == mode && _loaded) return;
    _mode = mode;
    _loaded = true;
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_key, mode.storageValue);
    } catch (_) {}
  }
}
