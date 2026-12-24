import 'package:flutter/material.dart';
import 'package:super_collection/features/home/roam_models.dart';
import 'package:super_collection/features/items/item_reading_page.dart';
import 'package:super_collection/features/items/item_transcript_page.dart';
import 'package:super_collection/features/items/items_repository.dart';
import 'package:super_collection/features/items/reading_item_notes_sheet.dart';
import 'package:super_collection/features/items/reading_quote_share.dart';
import 'package:super_collection/features/settings/usage_repository.dart';

/// 漫游卡片文章标题：直接进该收藏阅读页。
Future<bool?> openRoamItemReading(
  BuildContext context,
  RoamSnippet snippet, {
  ItemsRepository? itemsRepository,
}) async {
  final repo = itemsRepository ?? ItemsRepository();
  final item = await repo.getItem(snippet.itemId);
  if (!context.mounted) return null;
  return Navigator.of(context).push<bool>(
    MaterialPageRoute(
      builder: (_) => ItemReadingPage(
        itemId: item.id,
        initialItem: item,
        openEntry: 'roam',
      ),
    ),
  );
}

/// 漫游点开：想法/文章进独立笔记页；文稿标注底部滑出文稿；其余进阅读页。
Future<bool?> openRoamSnippet(
  BuildContext context,
  RoamSnippet snippet, {
  ItemsRepository? itemsRepository,
}) async {
  final repo = itemsRepository ?? ItemsRepository();
  final item = await repo.getItem(snippet.itemId);
  if (!context.mounted) return null;

  final source = (snippet.annotationSource ?? '').trim();
  if (source.startsWith('transcript:')) {
    final key = source.substring('transcript:'.length).trim();
    final seg = key.isEmpty ? null : item.segmentTranscript(key);
    final text = (seg?.text ?? '').trim();
    if (text.isNotEmpty) {
      await showItemTranscriptSheet(
        context,
        text: text,
        cues: seg?.cues ?? const [],
        itemId: item.id,
        segmentKey: key,
        focusAnnotationId: snippet.annotationId,
        shareTitle: (item.title ?? '').trim(),
        shareCoverUrl: item.shareCoverUrl,
        sharePageUrl: item.sourcePageUrl,
        shareSourceHost: shareSourceHost(item.canonicalUrl ?? item.url),
      );
      return null;
    }
  }

  if (snippet.isNoteEntry) {
    final annotations = await repo.listAnnotations(item.id);
    if (!context.mounted) return null;
    var isPro = false;
    try {
      isPro = (await UsageRepository().fetchUsage()).isPro;
    } catch (_) {}
    if (!context.mounted) return null;
    final result = await showReadingItemNotesSheet(
      context,
      itemId: item.id,
      annotations: annotations,
      initialNote: item.note,
      showArticleFilter: item.hasVideo || item.isImageGallery,
      isPro: isPro,
      initialFilter: snippet.isArticle
          ? ReadingNotesFilter.article
          : ReadingNotesFilter.thought,
      asPage: true,
    );
    if (!context.mounted) return null;
    final locate = result?.locateAnnotation;
    if (locate != null) {
      return Navigator.of(context).push<bool>(
        MaterialPageRoute(
          builder: (_) => ItemReadingPage(
            itemId: item.id,
            initialItem: item,
            openEntry: 'roam',
            focusAnnotationId: locate.id,
          ),
        ),
      );
    }
    return null;
  }

  return Navigator.of(context).push<bool>(
    MaterialPageRoute(
      builder: (_) => ItemReadingPage(
        itemId: item.id,
        initialItem: item,
        openEntry: 'roam',
        focusAnnotationId: snippet.annotationId,
      ),
    ),
  );
}
