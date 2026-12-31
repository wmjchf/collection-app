import 'dart:async';

import 'package:flutter/material.dart';
import 'package:super_collection/core/analytics/analytics.dart';
import 'package:super_collection/core/analytics/screen_dwell_tracker.dart';
import 'package:super_collection/core/network/api_client.dart';
import 'package:super_collection/core/ui/app_bottom_sheet.dart';
import 'package:super_collection/core/ui/paged_list.dart';
import 'package:super_collection/features/agent/agent_split_inset.dart';
import 'package:super_collection/features/collection/tag_models.dart';
import 'package:super_collection/features/collection/tags_repository.dart';
import 'package:super_collection/features/home/home_format.dart';
import 'package:super_collection/features/home/roam_models.dart';
import 'package:super_collection/features/home/roam_open.dart';
import 'package:super_collection/features/home/widgets/roam_quote_card.dart';
import 'package:super_collection/features/items/item_models.dart';
import 'package:super_collection/features/items/item_reading_page.dart';
import 'package:super_collection/features/items/items_feed_body.dart';
import 'package:super_collection/features/items/items_layout_prefs.dart';
import 'package:super_collection/features/items/items_layout_toggle_button.dart';
import 'package:super_collection/features/items/items_repository.dart';
import 'package:super_collection/core/ui/app_colors.dart';

/// 统一搜索：结果区可按标签筛选（弹框多选），下方为匹配内容。
///
/// [embedded]：iPad 壳内三列（结果|阅读），无取消、不 push 阅读页。
class SearchPage extends StatefulWidget {
  const SearchPage({
    super.key,
    this.embedded = false,
    this.isActive = true,
  });

  final bool embedded;

  /// 壳内 Tab 是否当前可见（用于切回时抢焦点）。
  final bool isActive;

  @override
  State<SearchPage> createState() => _SearchPageState();
}

class _SearchPageState extends State<SearchPage> with ScreenDwellMixin {
  Color get _bg => AppColors.of(context).bg;
  Color get _text => AppColors.of(context).text;
  Color get _muted => AppColors.of(context).muted;
  Color get _inputBg => AppColors.of(context).inputBg;
  Color get _brand => AppColors.of(context).blue;
  Color get _brandSoft => AppColors.of(context).blueSoft;
  Color get _hairline => AppColors.of(context).hairline;
  static const _searchRadius = 20.0;
  static const _tabletListWidth = 360.0;

  final _itemsRepo = ItemsRepository();
  final _tagsRepo = TagsRepository();
  final _controller = TextEditingController();
  final _focus = FocusNode();
  final _scroll = ScrollController();

  Timer? _debounce;
  String _query = '';
  /// 结果内容上的全部标签（全文命中全集 + 标签命中条目）。
  List<Tag> _contentTags = const [];
  List<Tag> _textFacetTags = const [];
  List<Tag> _tagSearchTags = const [];
  Set<int> _selectedTagIds = {};
  List<SearchHit> _textHits = const [];
  List<SearchNoteHit> _noteHits = const [];
  int _textTotal = 0;
  int _contentHitTotal = 0;
  /// 名称/释义命中的标签下的条目，与全文结果合并去重。
  List<CollectionItem> _matchedTagItems = const [];
  bool _loading = false;
  bool _loadingMore = false;
  String? _error;
  bool _searched = false;
  int? _selectedId;
  CollectionItem? _selectedItem;

  bool get _filteringByTags => _selectedTagIds.isNotEmpty;

  int get _contentCount => _visibleContent.length;

  int get _noteCount => _visibleNotes.length;

  int get _resultCount => _contentCount + _noteCount;

  bool _noteOnlyHitCovered(SearchHit hit) {
    return _noteHits.any((n) => n.snippet.itemId == hit.item.id);
  }

  bool _isContentHit(SearchHit hit) {
    if (hit.isContentHit) return true;
    return !_noteOnlyHitCovered(hit);
  }

  List<CollectionItem> get _baseContent {
    final seen = <int>{};
    return [
      for (final item in _matchedTagItems)
        if (seen.add(item.id)) item,
      for (final hit in _textHits)
        if (_isContentHit(hit) && seen.add(hit.item.id)) hit.item,
    ];
  }

  List<CollectionItem> get _visibleContent {
    final base = _baseContent;
    if (!_filteringByTags) return base;
    return [
      for (final item in base)
        if (_selectedTagIds.every((id) => item.tags.any((t) => t.id == id)))
          item,
    ];
  }

  List<SearchNoteHit> get _visibleNotes {
    if (!_filteringByTags) return _noteHits;
    return [
      for (final hit in _noteHits)
        if (_selectedTagIds.every((id) => hit.tags.any((t) => t.id == id)))
          hit,
    ];
  }

  int get _contentTotal {
    if (_filteringByTags) return _visibleContent.length;
    final contentIds = _textHits
        .where(_isContentHit)
        .map((h) => h.item.id)
        .toSet();
    final extra =
        _matchedTagItems.where((item) => !contentIds.contains(item.id)).length;
    return _contentHitTotal + extra;
  }

  bool get _hasMore => _textHits.length < _textTotal;

  @override
  String get dwellScreen => AnalyticsScreens.search;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_onScroll);
    unawaited(ItemsLayoutPrefs.instance.ensureLoaded());
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && widget.isActive) _focus.requestFocus();
    });
  }

  @override
  void didUpdateWidget(covariant SearchPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.isActive && !oldWidget.isActive) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && widget.isActive) _focus.requestFocus();
      });
    }
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _scroll.removeListener(_onScroll);
    _scroll.dispose();
    _controller.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _unfocusSearch() => _focus.unfocus();

  void _onScroll() {
    if (shouldLoadMore(_scroll)) unawaited(_loadMore());
  }

  void _clearResults() {
    _query = '';
    _contentTags = const [];
    _textFacetTags = const [];
    _tagSearchTags = const [];
    _selectedTagIds = {};
    _textHits = const [];
    _noteHits = const [];
    _textTotal = 0;
    _contentHitTotal = 0;
    _matchedTagItems = const [];
    _loading = false;
    _loadingMore = false;
    _error = null;
    _searched = false;
    _selectedId = null;
    _selectedItem = null;
  }

  void _syncSelectionAfterSearch() {
    if (!widget.embedded) return;
    final items = _visibleContent;
    if (items.isEmpty) {
      _selectedId = null;
      _selectedItem = null;
      return;
    }
    if (_selectedId != null) {
      final still = items.where((e) => e.id == _selectedId);
      if (still.isNotEmpty) {
        _selectedItem = still.first;
        return;
      }
    }
    _selectedId = items.first.id;
    _selectedItem = items.first;
  }

  void _selectEmbedded(CollectionItem item) {
    setState(() {
      _selectedId = item.id;
      _selectedItem = item;
    });
  }

  void _onEmbeddedDeleted() {
    final id = _selectedId;
    if (id == null) return;
    setState(() {
      _textHits = _textHits.where((e) => e.item.id != id).toList();
      _noteHits = _noteHits.where((e) => e.snippet.itemId != id).toList();
      _textTotal = (_textTotal - 1).clamp(0, 1 << 30);
      _contentHitTotal = (_contentHitTotal - 1).clamp(0, 1 << 30);
      _matchedTagItems = _matchedTagItems.where((e) => e.id != id).toList();
      _contentTags = _mergeContentTags(
        textFacet: _textFacetTags,
        tagSearchTags: _tagSearchTags,
        items: _baseContent,
      );
      _syncSelectionAfterSearch();
    });
  }

  void _onQueryChanged(String value) {
    setState(() {});
    _debounce?.cancel();
    final q = value.trim();
    if (q.isEmpty) {
      setState(_clearResults);
      return;
    }
    _debounce = Timer(const Duration(milliseconds: 320), () {
      unawaited(_search(q));
    });
  }

  Future<void> _search(String q) async {
    setState(() {
      _query = q;
      _loading = true;
      _error = null;
      _searched = true;
      _contentTags = const [];
      _textFacetTags = const [];
      _tagSearchTags = const [];
      _selectedTagIds = {};
      _matchedTagItems = const [];
      _textHits = const [];
      _noteHits = const [];
      _textTotal = 0;
      _contentHitTotal = 0;
    });

    try {
      final tagFuture = _tagsRepo.searchTags(
        q,
        limit: kItemsPageSize,
        offset: 0,
      );
      final textFuture = _itemsRepo.search(
        q,
        limit: kItemsPageSize,
        offset: 0,
      );
      final tags = await tagFuture;
      final text = await textFuture;
      if (!mounted || _controller.text.trim() != q) return;
      setState(() {
        _textFacetTags = text.tags;
        _tagSearchTags = tags.tags;
        _matchedTagItems = tags.items;
        _textHits = text.items;
        _noteHits = text.notes;
        _textTotal = text.total;
        _contentHitTotal = text.contentTotal;
        _contentTags = _mergeContentTags(
          textFacet: text.tags,
          tagSearchTags: tags.tags,
          items: [
            ...tags.items,
            for (final hit in text.items) hit.item,
          ],
        );
        _loading = false;
        _syncSelectionAfterSearch();
      });
      Analytics.instance.searchSubmit(
        hasResult: text.total > 0 ||
            text.notes.isNotEmpty ||
            tags.tags.isNotEmpty ||
            text.tags.isNotEmpty,
        resultCount: text.contentTotal + text.notes.length,
      );
      _scheduleFill();
    } on ApiException catch (e) {
      if (!mounted || _controller.text.trim() != q) return;
      setState(() {
        _loading = false;
        _error = e.message;
        _contentTags = const [];
        _textFacetTags = const [];
        _tagSearchTags = const [];
        _matchedTagItems = const [];
        _textHits = const [];
        _noteHits = const [];
        _textTotal = 0;
        _contentHitTotal = 0;
      });
      Analytics.instance.searchSubmit(hasResult: false, resultCount: 0);
    } catch (_) {
      if (!mounted || _controller.text.trim() != q) return;
      setState(() {
        _loading = false;
        _error = '搜索失败';
        _contentTags = const [];
        _textFacetTags = const [];
        _tagSearchTags = const [];
        _matchedTagItems = const [];
        _textHits = const [];
        _noteHits = const [];
        _textTotal = 0;
        _contentHitTotal = 0;
      });
    }
  }

  Future<void> _loadMore() async {
    if (_loading || _loadingMore || !_hasMore || _query.isEmpty) return;
    final q = _query;
    setState(() => _loadingMore = true);
    try {
      final result = await _itemsRepo.search(
        q,
        limit: kItemsPageSize,
        offset: _textHits.length,
      );
      if (!mounted || _controller.text.trim() != q) return;
      setState(() {
        final seen = _textHits.map((e) => e.item.id).toSet();
        _textHits = [
          ..._textHits,
          ...result.items.where((e) => !seen.contains(e.item.id)),
        ];
        _textTotal = result.total;
        _contentHitTotal = result.contentTotal;
        if (_textFacetTags.isEmpty && result.tags.isNotEmpty) {
          _textFacetTags = result.tags;
        }
        _contentTags = _mergeContentTags(
          textFacet: _textFacetTags,
          tagSearchTags: _tagSearchTags,
          items: _baseContent,
        );
        _loadingMore = false;
      });
      _scheduleFill();
    } catch (_) {
      if (!mounted) return;
      setState(() => _loadingMore = false);
    }
  }

  void _scheduleFill() {
    scheduleFillViewport(
      controller: _scroll,
      hasMore: () => _hasMore,
      isBusy: () => _loading || _loadingMore,
      loadMore: _loadMore,
    );
  }

  void _toggleTag(Tag tag) {
    setState(() {
      if (_selectedTagIds.contains(tag.id)) {
        _selectedTagIds.remove(tag.id);
      } else {
        _selectedTagIds.add(tag.id);
      }
      _syncSelectionAfterSearch();
    });
  }

  Future<void> _openTagFilterSheet() async {
    if (_contentTags.isEmpty) return;
    await showAppBottomSheet<void>(
      context: context,
      builder: (context) {
        return _SearchTagFilterSheet(
          tags: _contentTags,
          selectedTagIds: Set<int>.from(_selectedTagIds),
          hashName: _hashName,
          onChanged: (ids) {
            setState(() {
              _selectedTagIds = ids;
              _syncSelectionAfterSearch();
            });
          },
        );
      },
    );
  }

  /// 顶部标签 = 全部命中内容上的标签。优先用全文检索的全集统计，再并上标签检索里多出来的。
  List<Tag> _mergeContentTags({
    required List<Tag> textFacet,
    required List<Tag> tagSearchTags,
    required List<CollectionItem> items,
  }) {
    final names = <int, String>{};
    final counts = <int, int>{};

    void put(int id, String name, int count) {
      final n = name.trim();
      if (id <= 0 || n.isEmpty) return;
      names.putIfAbsent(id, () => n);
      final prev = counts[id] ?? 0;
      if (count > prev) counts[id] = count;
    }

    for (final tag in textFacet) {
      put(tag.id, tag.name, tag.itemCount);
    }
    for (final tag in tagSearchTags) {
      put(tag.id, tag.name, tag.itemCount);
    }

    final seenOnItems = <int, int>{};
    for (final item in items) {
      for (final tag in item.tags) {
        names.putIfAbsent(tag.id, () => tag.name);
        if (textFacet.isEmpty || !counts.containsKey(tag.id)) {
          seenOnItems[tag.id] = (seenOnItems[tag.id] ?? 0) + 1;
        }
      }
    }
    for (final entry in seenOnItems.entries) {
      put(entry.key, names[entry.key] ?? '', entry.value);
    }

    final list = [
      for (final id in names.keys)
        Tag(
          id: id,
          name: names[id]!,
          isSystem: false,
          itemCount: counts[id] ?? 0,
          sortOrder: 0,
        ),
    ];
    list.sort((a, b) {
      final byCount = b.itemCount.compareTo(a.itemCount);
      if (byCount != 0) return byCount;
      return a.name.compareTo(b.name);
    });
    return list;
  }

  Future<void> _openItem(CollectionItem item, {required String entry}) async {
    if (widget.embedded) {
      _selectEmbedded(item);
      return;
    }
    final deleted = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => ItemReadingPage(
          itemId: item.id,
          initialItem: item,
          openEntry: entry,
        ),
      ),
    );
    if (!mounted) return;
    if (deleted == true) {
      setState(() {
        _textHits = _textHits.where((e) => e.item.id != item.id).toList();
        _noteHits =
            _noteHits.where((e) => e.snippet.itemId != item.id).toList();
        _textTotal = (_textTotal - 1).clamp(0, 1 << 30);
        _contentHitTotal = (_contentHitTotal - 1).clamp(0, 1 << 30);
        _matchedTagItems =
            _matchedTagItems.where((e) => e.id != item.id).toList();
        _contentTags = _mergeContentTags(
          textFacet: _textFacetTags,
          tagSearchTags: _tagSearchTags,
          items: _baseContent,
        );
      });
      return;
    }
    await _refreshOpenedItem(item.id);
  }

  Future<void> _refreshOpenedItem(int itemId) async {
    try {
      final updated = await _itemsRepo.getItem(itemId);
      if (!mounted) return;
      setState(() {
        _matchedTagItems = [
          for (final e in _matchedTagItems)
            if (e.id == itemId) updated else e,
        ];
        _textHits = [
          for (final hit in _textHits)
            if (hit.item.id == itemId)
              SearchHit(
                item: updated,
                matchedLabels: hit.matchedLabels,
                matchedFields: hit.matchedFields,
              )
            else
              hit,
        ];
        _contentTags = _mergeContentTags(
          textFacet: _textFacetTags,
          tagSearchTags: _tagSearchTags,
          items: _baseContent,
        );
      });
    } catch (_) {}
  }

  String _subtitle(CollectionItem item) {
    final pageUrl = (item.canonicalUrl?.trim().isNotEmpty == true)
        ? item.canonicalUrl
        : item.url;
    final platform = platformLabel(item.platform, url: pageUrl);
    final day = formatRelativeDay(item.createdAt);
    if (day.isEmpty) return platform;
    return '$platform · $day';
  }

  Future<void> _openNote(RoamSnippet snippet) async {
    await openRoamSnippet(
      context,
      snippet,
      itemsRepository: _itemsRepo,
    );
    if (!mounted) return;
    await _refreshOpenedItem(snippet.itemId);
  }

  Future<void> _openNoteTitle(RoamSnippet snippet) async {
    if (widget.embedded) {
      CollectionItem? item;
      for (final hit in _textHits) {
        if (hit.item.id == snippet.itemId) {
          item = hit.item;
          break;
        }
      }
      try {
        item ??= await _itemsRepo.getItem(snippet.itemId);
      } catch (_) {
        return;
      }
      if (!mounted) return;
      _selectEmbedded(item);
      return;
    }
    await openRoamItemReading(
      context,
      snippet,
      itemsRepository: _itemsRepo,
    );
    if (!mounted) return;
    await _refreshOpenedItem(snippet.itemId);
  }

  String _hashName(String name) {
    final n = name.trim();
    if (n.isEmpty) return '';
    return n.startsWith('#') ? n : '#$n';
  }

  String get _hintText => '搜索标签或内容';

  String get _idleHint => '输入关键词，查看相关标签和内容';

  Widget _buildSearchField() {
    return Container(
      height: 40,
      decoration: BoxDecoration(
        color: _inputBg,
        borderRadius: BorderRadius.circular(_searchRadius),
        border: Border.all(
          color: AppColors.of(context).blueSoft,
          width: 1,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: Row(
        children: [
          Padding(
            padding: EdgeInsets.only(left: 12),
            child: Icon(
              Icons.search_rounded,
              color: _muted,
              size: 20,
            ),
          ),
          Expanded(
            child: TextField(
              controller: _controller,
              focusNode: _focus,
              textInputAction: TextInputAction.search,
              onChanged: _onQueryChanged,
              onTapOutside: (_) => _unfocusSearch(),
              onSubmitted: (v) {
                _debounce?.cancel();
                final q = v.trim();
                if (q.isNotEmpty) unawaited(_search(q));
                _unfocusSearch();
              },
              style: TextStyle(
                fontSize: 15,
                color: _text,
                height: 1.2,
              ),
              decoration: InputDecoration(
                hintText: _hintText,
                hintStyle: TextStyle(
                  fontSize: 15,
                  color: _muted,
                ),
                border: InputBorder.none,
                enabledBorder: InputBorder.none,
                focusedBorder: InputBorder.none,
                isDense: true,
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 10,
                ),
              ),
            ),
          ),
          if (_controller.text.isNotEmpty)
            IconButton(
              icon: Icon(
                Icons.close_rounded,
                color: _muted,
                size: 22,
              ),
              padding: const EdgeInsets.only(right: 4),
              constraints: const BoxConstraints(
                minWidth: 36,
                minHeight: 36,
              ),
              onPressed: () {
                _controller.clear();
                _onQueryChanged('');
                _focus.requestFocus();
              },
            ),
        ],
      ),
    );
  }

  Widget _buildResultsColumn({required bool showCancel}) {
    return Column(
      children: [
        Padding(
          padding: EdgeInsets.fromLTRB(12, widget.embedded ? 16 : 10, 8, 10),
          child: Row(
            children: [
              Expanded(child: _buildSearchField()),
              if (showCancel)
                TextButton(
                  onPressed: () => Navigator.of(context).maybePop(),
                  style: TextButton.styleFrom(
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    minimumSize: const Size(0, 36),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  child: Text(
                    '取消',
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w500,
                      color: _text,
                    ),
                  ),
                ),
            ],
          ),
        ),
        Expanded(
          child: GestureDetector(
            onTap: _unfocusSearch,
            behavior: HitTestBehavior.translucent,
            child: _buildBody(),
          ),
        ),
      ],
    );
  }

  Widget _buildEmbeddedReading() {
    final id = _selectedId;
    if (id == null) {
      return ColoredBox(
        color: AppColors.of(context).card,
        child: Center(
          child: Text(
            '选择左侧结果开始阅读',
            style: TextStyle(color: _muted, fontSize: 15),
          ),
        ),
      );
    }
    return ItemReadingPage(
      key: ValueKey('search-read-$id'),
      itemId: id,
      initialItem: _selectedItem,
      openEntry: 'search',
      embedded: true,
      onDeleted: _onEmbeddedDeleted,
    );
  }

  @override
  Widget build(BuildContext context) {
    if (widget.embedded) {
      return ColoredBox(
        color: _bg,
        child: AgentSplitInset(
          listWidth: _tabletListWidth,
          active: widget.isActive,
          listDecoration: BoxDecoration(
            color: _bg,
            border: Border(
              right: BorderSide(color: AppColors.of(context).hairline),
            ),
          ),
          list: SafeArea(
            right: false,
            child: _buildResultsColumn(showCancel: false),
          ),
          detail: _buildEmbeddedReading(),
        ),
      );
    }

    return Scaffold(
      backgroundColor: _bg,
      body: SafeArea(
        bottom: false,
        child: _buildResultsColumn(showCancel: true),
      ),
    );
  }

  Widget _buildBody() {
    if (!_searched) {
      return Center(
        child: Text(
          _idleHint,
          style: TextStyle(fontSize: 14, color: _muted),
        ),
      );
    }
    if (_loading && _contentTags.isEmpty && _resultCount == 0) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_error != null && _contentTags.isEmpty && _resultCount == 0) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(_error!, style: TextStyle(color: _muted)),
            TextButton(
              onPressed: () => unawaited(_search(_query)),
              child: const Text('重试'),
            ),
          ],
        ),
      );
    }
    if (_contentTags.isEmpty && _resultCount == 0 && !_loading) {
      return Center(
        child: Text(
          '没有「$_query」相关的标签或内容',
          style: TextStyle(fontSize: 14, color: _muted),
        ),
      );
    }

    final contentItems = _visibleContent;
    final noteHits = _visibleNotes;
    final hasNotes = noteHits.isNotEmpty;
    final hasContent = _contentCount > 0;

    return CustomScrollView(
      controller: _scroll,
      slivers: [
        if (_contentTags.isNotEmpty)
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
            sliver: SliverToBoxAdapter(
              child: _SearchTagFilterBar(
                tags: _contentTags,
                selectedTagIds: _selectedTagIds,
                hashName: _hashName,
                onOpenFilter: () => unawaited(_openTagFilterSheet()),
                onToggle: _toggleTag,
              ),
            ),
          ),
        if (_loading && _resultCount == 0)
          const SliverFillRemaining(
            hasScrollBody: false,
            child: Center(child: CircularProgressIndicator()),
          )
        else if (_resultCount == 0)
          SliverFillRemaining(
            hasScrollBody: false,
            child: Center(
              child: Text(
                _filteringByTags ? '没有相关标签的内容' : '没有相关内容',
                style: TextStyle(fontSize: 14, color: _muted),
              ),
            ),
          )
        else ...[
          if (hasNotes) ...[
            SliverPadding(
              padding: EdgeInsets.fromLTRB(
                16,
                hasContent || _contentTags.isNotEmpty ? 22 : 8,
                16,
                0,
              ),
              sliver: SliverToBoxAdapter(
                child: Text(
                  _filteringByTags
                      ? '笔记 · $_noteCount（按所选标签）'
                      : '笔记 · $_noteCount',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: _muted,
                  ),
                ),
              ),
            ),
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
              sliver: SliverList(
                delegate: SliverChildBuilderDelegate(
                  (context, index) {
                    final snippet = noteHits[index].snippet;
                    return Padding(
                      padding: EdgeInsets.only(
                        bottom: index == noteHits.length - 1 ? 0 : 10,
                      ),
                      child: RoamQuoteCard(
                        snippet: snippet,
                        maxLines: 6,
                        onTap: () => unawaited(_openNote(snippet)),
                        onTitleTap: () => unawaited(_openNoteTitle(snippet)),
                      ),
                    );
                  },
                  childCount: noteHits.length,
                ),
              ),
            ),
          ],
          if (hasContent) ...[
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(16, 22, 16, 0),
              sliver: SliverToBoxAdapter(
                child: ItemsFeedCountRow(
                  label: _filteringByTags
                      ? '内容 · $_contentTotal（按所选标签）'
                      : '内容 · $_contentTotal',
                  labelStyle: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: _muted,
                  ),
                ),
              ),
            ),
            ItemsFeedContentSliver(
              items: contentItems,
              subtitleOf: _subtitle,
              selectedId: _selectedId,
              highlightSelected: widget.embedded,
              highlightColor: _brand,
              onItemTap: (item) => unawaited(
                _openItem(item, entry: 'search'),
              ),
            ),
          ],
          if (hasContent || _hasMore)
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
              sliver: SliverToBoxAdapter(
                child: pagedListFooter(
                  loadingMore: _loadingMore,
                  hasMore: _hasMore,
                  isEmpty: false,
                ),
              ),
            )
          else
            const SliverPadding(
              padding: EdgeInsets.only(bottom: 24),
            ),
        ],
      ],
    );
  }
}

/// 搜索结果标签区：先露出若干标签，全部/多选走筛选弹框。
class _SearchTagFilterBar extends StatelessWidget {
  const _SearchTagFilterBar({
    required this.tags,
    required this.selectedTagIds,
    required this.hashName,
    required this.onOpenFilter,
    required this.onToggle,
  });

  /// 结果区默认露出的标签数量。
  static const _previewMax = 6;

  final List<Tag> tags;
  final Set<int> selectedTagIds;
  final String Function(String name) hashName;
  final VoidCallback onOpenFilter;
  final void Function(Tag tag) onToggle;

  List<Tag> get _previewTags {
    if (tags.isEmpty) return const [];
    if (tags.length <= _previewMax) return tags;
    return tags.take(_previewMax).toList();
  }

  @override
  Widget build(BuildContext context) {
    final preview = _previewTags;
    final selectedCount = selectedTagIds.length;
    final showFilter = tags.length > _previewMax;
    final filterLabel =
        selectedCount > 0 ? '筛选 · $selectedCount' : '全部 ${tags.length}';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Text(
              '标签',
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: AppColors.of(context).muted,
              ),
            ),
            if (showFilter) ...[
              const Spacer(),
              Material(
                color: Colors.transparent,
                child: InkWell(
                  onTap: onOpenFilter,
                  borderRadius: BorderRadius.circular(8),
                  child: Padding(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          filterLabel,
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w500,
                            color: AppColors.of(context).blue,
                          ),
                        ),
                        const SizedBox(width: 2),
                        Icon(
                          Icons.keyboard_arrow_down,
                          size: 16,
                          color: AppColors.of(context).blue,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ],
        ),
        if (preview.isNotEmpty) ...[
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              for (final tag in preview)
                _FilterTagChip(
                  label: hashName(tag.name),
                  count: tag.itemCount,
                  selected: selectedTagIds.contains(tag.id),
                  onTap: () => onToggle(tag),
                ),
            ],
          ),
        ],
      ],
    );
  }
}

/// 按标签筛选弹框：多选即时生效。
class _SearchTagFilterSheet extends StatefulWidget {
  const _SearchTagFilterSheet({
    required this.tags,
    required this.selectedTagIds,
    required this.hashName,
    required this.onChanged,
  });

  final List<Tag> tags;
  final Set<int> selectedTagIds;
  final String Function(String name) hashName;
  final ValueChanged<Set<int>> onChanged;

  @override
  State<_SearchTagFilterSheet> createState() => _SearchTagFilterSheetState();
}

class _SearchTagFilterSheetState extends State<_SearchTagFilterSheet> {
  Color get _text => AppColors.of(context).text;
  Color get _muted => AppColors.of(context).muted;
  Color get _blue => AppColors.of(context).blue;
  Color get _handle => AppColors.of(context).handle;

  late Set<int> _selected;

  @override
  void initState() {
    super.initState();
    _selected = Set<int>.from(widget.selectedTagIds);
  }

  void _toggle(Tag tag) {
    setState(() {
      if (_selected.contains(tag.id)) {
        _selected.remove(tag.id);
      } else {
        _selected.add(tag.id);
      }
    });
    widget.onChanged(Set<int>.from(_selected));
  }

  void _clear() {
    if (_selected.isEmpty) return;
    setState(() => _selected = {});
    widget.onChanged({});
  }

  @override
  Widget build(BuildContext context) {
    // 内容区上限，避免少量标签时 Flexible 把整页撑高留下大块空白
    final scrollMaxH = MediaQuery.sizeOf(context).height * 0.42;
    return Material(
      color: AppColors.of(context).card,
      borderRadius: BorderRadius.circular(24),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 40,
              height: 4,
              decoration: BoxDecoration(
                color: _handle,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Text(
                  '按标签筛选',
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                    color: _text,
                  ),
                ),
                if (_selected.isNotEmpty) ...[
                  const Spacer(),
                  GestureDetector(
                    onTap: _clear,
                    child: Text(
                      '清除',
                      style: TextStyle(fontSize: 14, color: _muted),
                    ),
                  ),
                ],
              ],
            ),
            const SizedBox(height: 12),
            ConstrainedBox(
              constraints: BoxConstraints(maxHeight: scrollMaxH),
              child: SingleChildScrollView(
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final tag in widget.tags)
                        _FilterTagChip(
                          label: widget.hashName(tag.name),
                          count: tag.itemCount,
                          selected: _selected.contains(tag.id),
                          onTap: () => _toggle(tag),
                        ),
                    ],
                  ),
                ),
              ),
            ),
            const SizedBox(height: 12),
            SizedBox(
              width: double.infinity,
              height: 48,
              child: FilledButton(
                onPressed: () => Navigator.of(context).pop(),
                style: FilledButton.styleFrom(
                  backgroundColor: _blue,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
                child: Text(
                  _selected.isEmpty
                      ? '完成'
                      : '完成（已选 ${_selected.length}）',
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w500,
                    color: Colors.white,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _FilterTagChip extends StatelessWidget {
  const _FilterTagChip({
    required this.label,
    required this.count,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final int count;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final radius = BorderRadius.circular(12);
    return Material(
      color: selected
          ? AppColors.of(context).blueSoft
          : AppColors.of(context).card,
      borderRadius: radius,
      child: InkWell(
        onTap: onTap,
        borderRadius: radius,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          decoration: BoxDecoration(
            borderRadius: radius,
            border: Border.all(
              color: selected
                  ? AppColors.of(context).blue
                  : AppColors.of(context).hairline,
              width: 1,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                label,
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w500,
                  color: selected
                      ? AppColors.of(context).blue
                      : AppColors.of(context).text,
                ),
              ),
              if (count > 0) ...[
                const SizedBox(width: 6),
                Text(
                  '$count',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: selected
                        ? AppColors.of(context).blue
                        : AppColors.of(context).muted,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
