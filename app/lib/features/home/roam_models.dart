class RoamSnippet {
  const RoamSnippet({
    required this.id,
    required this.kind,
    required this.text,
    required this.itemId,
    this.quote,
    this.annotationId,
    this.annotationSource,
    this.itemTitle,
    this.entryTitle,
    this.createdAt,
  });

  /// highlight=标注原文，note=批注，thought=想法，article=笔记文章（MD）
  final String id;
  final String kind;
  final String text;
  final String? quote;
  final int itemId;
  final int? annotationId;
  /// `body` 或 `transcript:<segmentKey>`；感想/文章为 null
  final String? annotationSource;
  final String? itemTitle;
  /// 想法/文章自身标题（非条目标题）
  final String? entryTitle;
  final DateTime? createdAt;

  bool get isNote => kind == 'note';
  bool get isThought => kind == 'thought';
  bool get isArticle => kind == 'article';
  /// 想法或成文：点开进阅读页并打开笔记
  bool get isNoteEntry => isThought || isArticle;
  bool get isTranscriptAnnotation =>
      (annotationSource ?? '').startsWith('transcript:');

  String get kindLabel {
    if (isArticle) return '文章';
    if (isThought) return '写点什么吧';
    if (isNote) return '批注';
    return '高亮';
  }

  factory RoamSnippet.fromJson(Map<String, dynamic> json) {
    return RoamSnippet(
      id: json['id']?.toString() ?? '',
      kind: json['kind'] as String? ?? 'highlight',
      text: (json['text'] as String? ?? '').trim(),
      quote: (json['quote'] as String?)?.trim(),
      itemId: (json['itemId'] as num).toInt(),
      annotationId: (json['annotationId'] as num?)?.toInt(),
      annotationSource: (json['annotationSource'] as String?)?.trim(),
      itemTitle: json['itemTitle'] as String?,
      entryTitle: (json['entryTitle'] as String?)?.trim(),
      createdAt: _parseTime(json['createdAt']),
    );
  }

  static DateTime? _parseTime(dynamic raw) {
    if (raw is String && raw.isNotEmpty) return DateTime.tryParse(raw);
    return null;
  }
}

class RoamSectionData {
  const RoamSectionData({
    required this.total,
    required this.items,
  });

  final int total;
  final List<RoamSnippet> items;

  factory RoamSectionData.fromJson(Map<String, dynamic> json) {
    final list = json['items'] as List<dynamic>? ?? const [];
    return RoamSectionData(
      total: (json['total'] as num?)?.toInt() ?? 0,
      items: list
          .whereType<Map<String, dynamic>>()
          .map(RoamSnippet.fromJson)
          .toList(),
    );
  }
}
