import 'package:flutter/material.dart';
import 'package:super_collection/core/network/media_http_headers.dart';
import 'package:super_collection/features/items/cover_image.dart';
import 'package:super_collection/core/ui/app_colors.dart';

/// 多图轮播；点击可全屏预览。
class ItemImageGallery extends StatefulWidget {
  const ItemImageGallery({
    super.key,
    required this.urls,
    this.pageUrl,
    this.borderRadius = 12,
    this.height = 360,
    this.fit = BoxFit.cover,
    this.overlayIndicators = false,
  });

  final List<String> urls;
  final String? pageUrl;
  final double borderRadius;
  final double height;
  /// 阅读页图集默认 cover 铺满；全图预览仍用 contain
  final BoxFit fit;
  /// true：页码与圆点叠在图上（图集阅读）；false：圆点在图下方
  final bool overlayIndicators;

  @override
  State<ItemImageGallery> createState() => _ItemImageGalleryState();
}

class _ItemImageGalleryState extends State<ItemImageGallery> {
  Color get _dot => AppColors.of(context).handle;
  Color get _dotActive => AppColors.of(context).text;

  late final PageController _controller;
  int _index = 0;

  List<String> get _list => widget.urls
      .map((e) => e.trim())
      .where((e) => e.isNotEmpty)
      .toList(growable: false);

  @override
  void initState() {
    super.initState();
    _controller = PageController();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _openPreview(int initialIndex) {
    final list = _list;
    if (list.isEmpty) return;
    final i = initialIndex.clamp(0, list.length - 1);
    showNetworkImagePreview(
      context,
      urls: list,
      initialIndex: i,
      pageUrl: widget.pageUrl,
    );
  }

  @override
  Widget build(BuildContext context) {
    final list = _list;
    if (list.isEmpty) return const SizedBox.shrink();

    if (list.length == 1) {
      return GestureDetector(
        onTap: () => _openPreview(0),
        child: _CarouselImage(
          url: list.first,
          pageUrl: widget.pageUrl,
          height: widget.height,
          borderRadius: widget.borderRadius,
          fit: widget.fit,
        ),
      );
    }

    final frame = ClipRRect(
      borderRadius: BorderRadius.circular(widget.borderRadius),
      child: SizedBox(
        height: widget.height,
        width: double.infinity,
        child: Stack(
          fit: StackFit.expand,
          children: [
            PageView.builder(
              controller: _controller,
              itemCount: list.length,
              onPageChanged: (i) => setState(() => _index = i),
              itemBuilder: (context, i) => GestureDetector(
                onTap: () => _openPreview(i),
                child: _CarouselImage(
                  url: list[i],
                  pageUrl: widget.pageUrl,
                  height: widget.height,
                  borderRadius: 0,
                  fit: widget.fit,
                ),
              ),
            ),
            Positioned(
              right: 10,
              top: 10,
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 8,
                  vertical: 4,
                ),
                decoration: BoxDecoration(
                  color: const Color(0x99000000),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text(
                  '${_index + 1}/${list.length}',
                  style: const TextStyle(
                    fontSize: 12,
                    color: Colors.white,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
            ),
            if (widget.overlayIndicators)
              Positioned(
                left: 0,
                right: 0,
                bottom: 12,
                child: _DotRow(
                  count: list.length,
                  index: _index,
                  active: Colors.white,
                  inactive: Colors.white.withValues(alpha: 0.45),
                ),
              ),
          ],
        ),
      ),
    );

    if (widget.overlayIndicators) return frame;

    return Column(
      children: [
        frame,
        const SizedBox(height: 10),
        _DotRow(
          count: list.length,
          index: _index,
          active: _dotActive,
          inactive: _dot,
        ),
      ],
    );
  }
}

class _DotRow extends StatelessWidget {
  const _DotRow({
    required this.count,
    required this.index,
    required this.active,
    required this.inactive,
  });

  final int count;
  final int index;
  final Color active;
  final Color inactive;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        for (var i = 0; i < count; i++) ...[
          if (i > 0) const SizedBox(width: 6),
          AnimatedContainer(
            duration: const Duration(milliseconds: 180),
            width: i == index ? 16 : 6,
            height: 6,
            decoration: BoxDecoration(
              color: i == index ? active : inactive,
              borderRadius: BorderRadius.circular(3),
            ),
          ),
        ],
      ],
    );
  }
}

class _CarouselImage extends StatelessWidget {
  const _CarouselImage({
    required this.url,
    this.pageUrl,
    required this.height,
    required this.borderRadius,
    this.fit = BoxFit.cover,
  });

  final String url;
  final String? pageUrl;
  final double height;
  final double borderRadius;
  final BoxFit fit;

  @override
  Widget build(BuildContext context) {
    final child = ColoredBox(
      color: AppColors.of(context).inputBg,
      child: Image.network(
        resolveMediaUrl(url),
        width: double.infinity,
        height: height,
        fit: fit,
        alignment: Alignment.center,
        headers: mediaHttpHeadersFor(
          resolveMediaUrl(url),
          pageUrl: pageUrl,
        ),
        errorBuilder: (_, __, ___) => CoverImage(
          url: null,
          height: height,
          borderRadius: borderRadius,
        ),
        loadingBuilder: (context, child, progress) {
          if (progress == null) return child;
          return CoverImage(
            url: null,
            height: height,
            borderRadius: borderRadius,
          );
        },
      ),
    );

    if (borderRadius <= 0) return child;
    return ClipRRect(
      borderRadius: BorderRadius.circular(borderRadius),
      child: child,
    );
  }
}

/// 全屏看图：左右滑动、双指缩放、点空白或关闭按钮退出。
void showNetworkImagePreview(
  BuildContext context, {
  required List<String> urls,
  int initialIndex = 0,
  String? pageUrl,
}) {
  _pushImagePreview(
    context,
    urls: urls,
    initialIndex: initialIndex,
    pageUrl: pageUrl,
    fromAsset: false,
  );
}

/// 全屏看本地资源图。
void showAssetImagePreview(
  BuildContext context, {
  required List<String> assets,
  int initialIndex = 0,
}) {
  _pushImagePreview(
    context,
    urls: assets,
    initialIndex: initialIndex,
    fromAsset: true,
  );
}

void _pushImagePreview(
  BuildContext context, {
  required List<String> urls,
  int initialIndex = 0,
  String? pageUrl,
  required bool fromAsset,
}) {
  final list = urls
      .map((e) => e.trim())
      .where((e) => e.isNotEmpty)
      .toList(growable: false);
  if (list.isEmpty) return;
  final i = initialIndex.clamp(0, list.length - 1);
  Navigator.of(context).push(
    PageRouteBuilder<void>(
      opaque: false,
      barrierColor: Colors.black,
      pageBuilder: (_, __, ___) => _ImagePreviewPage(
        urls: list,
        initialIndex: i,
        pageUrl: pageUrl,
        fromAsset: fromAsset,
      ),
      transitionsBuilder: (_, anim, __, child) {
        return FadeTransition(opacity: anim, child: child);
      },
    ),
  );
}

/// 全屏图片预览：左右滑动、双指缩放、点空白关闭
class _ImagePreviewPage extends StatefulWidget {
  const _ImagePreviewPage({
    required this.urls,
    required this.initialIndex,
    this.pageUrl,
    this.fromAsset = false,
  });

  final List<String> urls;
  final int initialIndex;
  final String? pageUrl;
  final bool fromAsset;

  @override
  State<_ImagePreviewPage> createState() => _ImagePreviewPageState();
}

class _ImagePreviewPageState extends State<_ImagePreviewPage> {
  late final PageController _controller;
  late int _index;

  @override
  void initState() {
    super.initState();
    _index = widget.initialIndex;
    _controller = PageController(initialPage: widget.initialIndex);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final list = widget.urls;
    return Scaffold(
      backgroundColor: Colors.black,
      body: Stack(
        fit: StackFit.expand,
        children: [
          PageView.builder(
            controller: _controller,
            itemCount: list.length,
            onPageChanged: (i) => setState(() => _index = i),
            itemBuilder: (context, i) {
              return GestureDetector(
                onTap: () => Navigator.of(context).maybePop(),
                child: InteractiveViewer(
                  minScale: 1,
                  maxScale: 4,
                  child: Center(
                    child: widget.fromAsset
                        ? Image.asset(
                            list[i],
                            fit: BoxFit.contain,
                            errorBuilder: (_, __, ___) => const Icon(
                              Icons.broken_image_outlined,
                              color: Colors.white54,
                              size: 50,
                            ),
                          )
                        : Image.network(
                            resolveMediaUrl(list[i]),
                            fit: BoxFit.contain,
                            headers: mediaHttpHeadersFor(
                              resolveMediaUrl(list[i]),
                              pageUrl: widget.pageUrl,
                            ),
                            errorBuilder: (_, __, ___) => const Icon(
                              Icons.broken_image_outlined,
                              color: Colors.white54,
                              size: 50,
                            ),
                          ),
                  ),
                ),
              );
            },
          ),
          SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(8, 4, 12, 0),
              child: Row(
                children: [
                  IconButton(
                    onPressed: () => Navigator.of(context).maybePop(),
                    icon: const Icon(Icons.close, color: Colors.white),
                  ),
                  const Spacer(),
                  if (list.length > 1)
                    Text(
                      '${_index + 1}/${list.length}',
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 14,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
