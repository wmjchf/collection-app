import 'package:shared_preferences/shared_preferences.dart';

/// 阅读页引导（选中文字 → 笔记）：本地看过即不再出。
class ReadingSelectCoachPrefs {
  ReadingSelectCoachPrefs._();

  static String _key(int? userId) => userId == null
      ? 'reading_select_coach_seen_v2'
      : 'reading_select_coach_seen_v2_$userId';

  static Future<bool> isSeen({int? userId}) async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_key(userId)) ?? false;
  }

  static Future<void> markSeen({int? userId}) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_key(userId), true);
  }
}
