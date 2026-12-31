import 'package:flutter/material.dart';
import 'package:super_collection/core/ui/app_haptics.dart';
import 'package:super_collection/core/ui/pro_copy.dart';
import 'package:super_collection/features/home/home_format.dart';
import 'package:super_collection/features/items/item_list_tile.dart';
import 'package:super_collection/features/items/item_models.dart';
import 'package:super_collection/core/ui/app_colors.dart';

/// 首页「未读」三格预览（未读+漫游模式）。
class HomeUnreadSection extends StatelessWidget {
  const HomeUnreadSection({
    super.key,
    required this.isPro,
    required this.items,
    required this.onMore,
    required this.onOpen,
  });

  final bool isPro;
  final List<CollectionItem> items;
  final VoidCallback onMore;
  final ValueChanged<CollectionItem> onOpen;


  static const tileH = 88.0;
  static const tileGap = 8.0;
  static const slotCount = 3;
  static const bodyH = tileH * slotCount + tileGap * (slotCount - 1);

  String _subtitle(CollectionItem item) {
    final pageUrl = (item.canonicalUrl?.trim().isNotEmpty == true)
        ? item.canonicalUrl
        : item.url;
    final platform = platformLabel(item.platform, url: pageUrl);
    final status = switch (item.status) {
      'pending' => '解析中',
      'failed' => '解析失败',
      'success' => '已解析',
      _ => item.status,
    };
    return '$platform · $status';
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Text(
              unreadSectionTitle(isPro: isPro),
              style: TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w500,
                color: AppColors.of(context).text,
              ),
            ),
            const Spacer(),
            GestureDetector(
              onTap: () {
                AppHaptics.select();
                onMore();
              },
              behavior: HitTestBehavior.opaque,
              child: Padding(
                padding: EdgeInsets.symmetric(vertical: 2),
                child: Text(
                  '查看更多 ›',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w400,
                    color: AppColors.of(context).blue,
                  ),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        ColoredBox(
          color: AppColors.of(context).card,
          child: SizedBox(
            height: bodyH,
            width: double.infinity,
            child: items.isEmpty
                ? Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(
                        Icons.mark_email_unread_outlined,
                        size: 42,
                        color: AppColors.of(context).iconMuted,
                      ),
                      const SizedBox(height: 10),
                      Text(
                        unreadEmptyText(isPro: isPro),
                        textAlign: TextAlign.center,
                        style: TextStyle(fontSize: 14, color: AppColors.of(context).muted),
                      ),
                    ],
                  )
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      for (var i = 0; i < items.length && i < slotCount; i++) ...[
                        if (i > 0) const SizedBox(height: tileGap),
                        ItemListTile.fromItem(
                          items[i],
                          subtitle: _subtitle(items[i]),
                          onTap: () {
                            AppHaptics.select();
                            onOpen(items[i]);
                          },
                        ),
                      ],
                      if (items.length < slotCount)
                        Expanded(
                          child: Center(
                            child: Text(
                              '未读就这些了',
                              style: TextStyle(fontSize: 13, color: AppColors.of(context).muted),
                            ),
                          ),
                        ),
                    ],
                  ),
          ),
        ),
      ],
    );
  }
}
