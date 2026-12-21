/// 阅读页划中、交给助手研读的原句。
class AgentFocusQuote {
  const AgentFocusQuote({
    required this.text,
    this.start,
    this.end,
  });

  final String text;
  final int? start;
  final int? end;

  String get trimmed => text.trim();

  /// 发给服务端的划句；过长截断，避免撑爆上下文。
  String get forApi {
    final t = trimmed;
    if (t.length <= 1200) return t;
    return t.substring(0, 1200);
  }
}
