/// iPad 阅读列与助手并排时，点原句回正文。
class ReadingQuoteLocate {
  ReadingQuoteLocate._();

  static final Map<int, void Function(String quote)> _handlers = {};

  static void bind(int itemId, void Function(String quote) handler) {
    if (itemId <= 0) return;
    _handlers[itemId] = handler;
  }

  static void unbind(int itemId, void Function(String quote) handler) {
    if (_handlers[itemId] == handler) {
      _handlers.remove(itemId);
    }
  }

  static bool locate(int itemId, String quote) {
    final handler = _handlers[itemId];
    if (handler == null) return false;
    handler(quote);
    return true;
  }
}
