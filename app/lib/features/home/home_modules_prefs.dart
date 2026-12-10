import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:super_collection/core/analytics/analytics.dart';

/// 首页形态（互斥）：未读+漫游 ↔ 所有（整库）。
enum HomeLayoutMode {
  /// 首页：未读 + 漫游；收藏系统分类含「所有」
  unreadAndRoam,

  /// 首页：全部收藏；收藏系统分类含「未读」、不含「所有」
  library,
}

extension HomeLayoutModeX on HomeLayoutMode {
  bool get isLibrary => this == HomeLayoutMode.library;
  bool get isUnreadAndRoam => this == HomeLayoutMode.unreadAndRoam;

  String get storageValue => switch (this) {
        HomeLayoutMode.unreadAndRoam => 'unread_roam',
        HomeLayoutMode.library => 'library',
      };

  static HomeLayoutMode fromStorage(String? raw) {
    if (raw == HomeLayoutMode.unreadAndRoam.storageValue) {
      return HomeLayoutMode.unreadAndRoam;
    }
    return HomeLayoutMode.library;
  }
}

/// 首页布局 + 整库时间筛选（本地记住）。
class HomeModulesPrefs extends ChangeNotifier {
  HomeModulesPrefs._();

  static final HomeModulesPrefs instance = HomeModulesPrefs._();

  static const _keyMode = 'home_layout_mode';
  static const _keyLibraryLegacy = 'home_module_library';
  static const _keyUnreadLegacy = 'home_module_unread';
  static const _keyRoamLegacy = 'home_module_roam';
  static const _keyTimeRange = 'home_module_time_range';
  static const _keyMediaKindLegacy = 'home_module_media_kind';
  static const _timeCodes = {'today', 'week', 'month'};

  HomeLayoutMode _mode = HomeLayoutMode.unreadAndRoam;
  String? _timeRange;
  bool _loaded = false;
  Future<void>? _loading;

  HomeLayoutMode get mode => _mode;
  bool get showLibrary => _mode.isLibrary;
  bool get showUnreadAndRoam => _mode.isUnreadAndRoam;

  /// null = 全部；today / week / month（仅整库模式）
  String? get timeRange => _timeRange;
  bool get loaded => _loaded;

  /// 收藏页系统分类顺序（固定；不随首页形态互补）
  List<String> get collectionSystemFilterOrder =>
      const ['today', 'recent_read'];

  Future<void> ensureLoaded() {
    if (_loaded) return Future.value();
    return _loading ??= _load();
  }

  Future<void> _load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (prefs.containsKey(_keyMode)) {
        _mode = HomeLayoutModeX.fromStorage(prefs.getString(_keyMode));
      } else {
        // 新用户默认未读+漫游；兼容上一版：显式开过 library → 整库
        final lib = prefs.getBool(_keyLibraryLegacy);
        _mode = lib == true
            ? HomeLayoutMode.library
            : HomeLayoutMode.unreadAndRoam;
      }
      final raw = prefs.getString(_keyTimeRange);
      if (raw != null && _timeCodes.contains(raw)) {
        _timeRange = raw;
      } else {
        _timeRange = null;
      }
      // 清掉旧「文章/图集/视频」记忆，避免误当成时间筛
      if (prefs.containsKey(_keyMediaKindLegacy)) {
        await prefs.remove(_keyMediaKindLegacy);
      }
    } catch (_) {
      _mode = HomeLayoutMode.unreadAndRoam;
      _timeRange = null;
    }
    _loaded = true;
    _loading = null;
    notifyListeners();
  }

  Future<void> setMode(HomeLayoutMode mode) async {
    if (_mode == mode && _loaded) return;
    _mode = mode;
    _loaded = true;
    notifyListeners();
    Analytics.instance.homeLayoutSet(mode.storageValue);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_keyMode, mode.storageValue);
    } catch (_) {}
  }

  Future<void> setTimeRange(String? range) async {
    final next = (range != null && _timeCodes.contains(range)) ? range : null;
    if (_timeRange == next && _loaded) return;
    _timeRange = next;
    _loaded = true;
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      if (next == null) {
        await prefs.remove(_keyTimeRange);
      } else {
        await prefs.setString(_keyTimeRange, next);
      }
    } catch (_) {}
  }
}
