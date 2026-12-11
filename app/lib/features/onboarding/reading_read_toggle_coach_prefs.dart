import 'package:shared_preferences/shared_preferences.dart';

/// 阅读页底栏已读↔未读切换引导：本地看过即不再出。
class ReadingReadToggleCoachPrefs {
  ReadingReadToggleCoachPrefs._();

  static String _key(int? userId) => userId == null
      ? 'reading_read_toggle_coach_seen_v1'
      : 'reading_read_toggle_coach_seen_v1_$userId';

  static Future<bool> isSeen({int? userId}) async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_key(userId)) ?? false;
  }

  static Future<void> markSeen({int? userId}) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_key(userId), true);
  }
}
