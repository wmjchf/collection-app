import 'package:flutter/material.dart';
import 'package:super_collection/core/network/api_client.dart';
import 'package:super_collection/core/ui/paged_list.dart';
import 'package:super_collection/features/agent/agent_split_inset.dart';
import 'package:super_collection/features/home/home_format.dart';
import 'package:super_collection/features/items/item_list_tile.dart';
import 'package:super_collection/features/items/item_models.dart';
import 'package:super_collection/features/items/item_reading_page.dart';
import 'package:super_collection/core/ui/app_colors.dart';

typedef TabletItemsLoader = Future<({List<CollectionItem> items, int total})>
    Function({
      required int limit,
      required int offset,
      String? mediaKind,
      String? period,
    });

/// iPad 分栏：左条目列表（分页）| 右嵌入阅读（无返回）。
class TabletItemsSplit extends StatefulWidget {
  const TabletItemsSplit({
    super.key,
    required this.title,
    required this.loader,
    this.titleWidget,
    this.openEntry = 'library',
    this.listWidth = 340,
    this.onBack,
    this.trailing,
    this.emptyText = '暂无条目',
    this.refreshTick = 0,
    this.autoSelectFirst = true,
    this.showMediaKinds = false,
    this.showTimePeriods = false,
    this.agentHostActive = true,
  });

  final String title;

  /// 非空时替代左侧标题文案（如首页布局 Tab）
  final Widget? titleWidget;
  final TabletItemsLoader loader;
  final String openEntry;
  final double listWidth;
  final VoidCallback? onBack;
  final Widget? trailing;
  final String emptyText;
  final int refreshTick;

  /// 列表有数据且当前无选中时，是否自动选中第一条（未读传 false）
  final bool autoSelectFirst;

  /// 是否显示「全部 / 文章 / 图集 / 视频」（对齐手机系统筛选列表）
  final bool showMediaKinds;

  /// 是否显示「全部 / 今天 / 本周 / 本月」（未读等时间筛）
  final bool showTimePeriods;

  /// 当前页是否可见（IndexedStack 下仅可见 Tab 承接助手）
  final bool agentHostActive;

  @override
  State<TabletItemsSplit> createState() => _TabletItemsSplitState();
}

class _TabletItemsSplitState extends State<TabletItemsSplit> {
  Color get _bg => AppColors.of(context).bg;
  Color get _muted => AppColors.of(context).muted;
  Color get _hairline => AppColors.of(context).hairline;

  static const _mediaKinds = <({String? code, String label})>[
    (code: null, label: '全部'),
    (code: 'article', label: '文章'),
    (code: 'gallery', label: '图集'),
    (code: 'video', label: '视频'),
  ];

  static const _timePeriods = <({String? code, String label})>[
    (code: null, label: '全部'),
    (code: 'today', label: '今天'),
    (code: 'week', label: '本周'),
    (code: 'month', label: '本月'),
  ];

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

  final _scroll = ScrollController();
  List<CollectionItem> _items = const [];
  int _total = 0;
  bool _loading = true;
  bool _loadingMore = false;
  String? _error;
  int? _selectedId;
  CollectionItem? _selectedItem;
  String? _mediaKind;
  String? _period;

  bool get _hasMore => _items.length < _total;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_onScroll);
    _load(reset: true);
  }

  @override
  void didUpdateWidget(covariant TabletItemsSplit oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.refreshTick != oldWidget.refreshTick ||
        widget.title != oldWidget.title) {
      _mediaKind = null;
      _period = null;
      _load(reset: true);
    }
  }

  @override
  void dispose() {
    _scroll.removeListener(_onScroll);
    _scroll.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (shouldLoadMore(_scroll)) _loadMore();
  }

  void _selectMediaKind(String? code) {
    if (!widget.showMediaKinds || _mediaKind == code) return;
    setState(() {
      _mediaKind = code;
      _selectedId = null;
      _selectedItem = null;
    });
    _load(reset: true);
  }

  void _selectPeriod(String? code) {
    if (!widget.showTimePeriods || _period == code) return;
    setState(() {
      _period = code;
      _selectedId = null;
      _selectedItem = null;
    });
    _load(reset: true);
  }

  Future<void> _load({required bool reset}) async {
    if (reset) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }
    try {
      final page = await widget.loader(
        limit: 40,
        offset: 0,
        mediaKind: widget.showMediaKinds ? _mediaKind : null,
        period: widget.showTimePeriods ? _period : null,
      );
      if (!mounted) return;
      setState(() {
        _items = page.items;
        _total = page.total;
        _loading = false;
        _error = null;
        if (_selectedId != null) {
          final still = _items.where((e) => e.id == _selectedId);
          if (still.isEmpty) {
            _selectedId = null;
            _selectedItem = null;
          } else {
            _selectedItem = still.first;
          }
        }
        if (widget.autoSelectFirst &&
            _selectedId == null &&
            _items.isNotEmpty) {
          _selectedId = _items.first.id;
          _selectedItem = _items.first;
        }
      });
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = e.message;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = '加载失败';
      });
    }
  }

  Future<void> _loadMore() async {
    if (_loadingMore || !_hasMore || _loading) return;
    setState(() => _loadingMore = true);
    try {
      final page = await widget.loader(
        limit: 40,
        offset: _items.length,
        mediaKind: widget.showMediaKinds ? _mediaKind : null,
        period: widget.showTimePeriods ? _period : null,
      );
      if (!mounted) return;
      setState(() {
        _items = [..._items, ...page.items];
        _total = page.total;
        _loadingMore = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _loadingMore = false);
    }
  }

  void _select(CollectionItem item) {
    setState(() {
      _selectedId = item.id;
      _selectedItem = item;
    });
  }

  void _onDeleted() {
    final id = _selectedId;
    if (id == null) return;
    setState(() {
      _items = _items.where((e) => e.id != id).toList();
      _total = (_total - 1).clamp(0, 1 << 30);
      if (_items.isEmpty || !widget.autoSelectFirst) {
        _selectedId = null;
        _selectedItem = null;
      } else {
        _selectedId = _items.first.id;
        _selectedItem = _items.first;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final listColumn = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _ListHeader(
          title: widget.title,
          titleWidget: widget.titleWidget,
          onBack: widget.onBack,
          trailing: widget.trailing,
        ),
        if (widget.showTimePeriods)
          Material(
            color: AppColors.of(context).card,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
              child: _MediaKindBar(
                kinds: _timePeriods,
                selected: _period,
                onSelect: _selectPeriod,
              ),
            ),
          )
        else if (widget.showMediaKinds)
          Material(
            color: AppColors.of(context).card,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
              child: _MediaKindBar(
                kinds: _mediaKinds,
                selected: _mediaKind,
                onSelect: _selectMediaKind,
              ),
            ),
          ),
        Expanded(child: _buildList()),
      ],
    );

    return ColoredBox(
      color: _bg,
      child: AgentSplitInset(
        listWidth: widget.listWidth,
        active: widget.agentHostActive,
        listDecoration: BoxDecoration(
          color: _bg,
          border: Border(right: BorderSide(color: _hairline)),
        ),
        list: listColumn,
        detail: _buildReading(),
      ),
    );
  }

  Widget _buildList() {
    if (_loading && _items.isEmpty) {
      return const Center(
        child: SizedBox(
          width: 22,
          height: 22,
          child: CircularProgressIndicator(strokeWidth: 2.4),
        ),
      );
    }
    if (_error != null && _items.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(_error!, style: TextStyle(color: _muted)),
              TextButton(
                onPressed: () => _load(reset: true),
                child: const Text('重试'),
              ),
            ],
          ),
        ),
      );
    }
    if (_items.isEmpty) {
      return RefreshIndicator(
        onRefresh: () => _load(reset: true),
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          children: [
            SizedBox(
              height: MediaQuery.sizeOf(context).height * 0.55,
              child: Center(
                child: Text(
                  widget.emptyText,
                  style: TextStyle(color: _muted, fontSize: 14),
                ),
              ),
            ),
          ],
        ),
      );
    }
    return RefreshIndicator(
      onRefresh: () => _load(reset: true),
      child: ListView.builder(
        controller: _scroll,
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(12, 4, 12, 24),
        itemCount: _items.length + (_hasMore ? 1 : 0),
        itemBuilder: (context, index) {
          if (index >= _items.length) {
            return const Padding(
              padding: EdgeInsets.symmetric(vertical: 16),
              child: Center(
                child: SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
              ),
            );
          }
          final item = _items[index];
          final selected = item.id == _selectedId;
          return Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: DecoratedBox(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(12),
                border: selected
                    ? Border.all(
                        color: AppColors.of(context).blue.withValues(alpha: 0.35),
                      )
                    : null,
              ),
              child: ItemListTile.fromItem(
                item,
                subtitle: _subtitle(item),
                selected: selected,
                onTap: () => _select(item),
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildReading() {
    final id = _selectedId;
    if (id == null) {
      return ColoredBox(
        color: AppColors.of(context).card,
        child: Center(
          child: Text(
            '选择左侧条目开始阅读',
            style: TextStyle(color: _muted, fontSize: 15),
          ),
        ),
      );
    }
    return ItemReadingPage(
      key: ValueKey('tablet-read-$id'),
      itemId: id,
      initialItem: _selectedItem,
      openEntry: widget.openEntry,
      embedded: true,
      onDeleted: _onDeleted,
    );
  }
}

class _ListHeader extends StatelessWidget {
  const _ListHeader({
    required this.title,
    this.titleWidget,
    this.onBack,
    this.trailing,
  });

  final String title;
  final Widget? titleWidget;
  final VoidCallback? onBack;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final top = MediaQuery.paddingOf(context).top;
    return Material(
      color: AppColors.of(context).card,
      child: Padding(
        padding: EdgeInsets.fromLTRB(8, 8 + top, 8, 10),
        child: Row(
          children: [
            if (onBack != null)
              IconButton(
                tooltip: '返回',
                onPressed: onBack,
                icon: const Icon(Icons.arrow_back_ios_new_rounded, size: 18),
              )
            else
              const SizedBox(width: 8),
            Expanded(
              child: titleWidget != null
                  ? Center(child: titleWidget)
                  : Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w700,
                        color: AppColors.of(context).text,
                      ),
                    ),
            ),
            if (trailing != null) trailing!,
          ],
        ),
      ),
    );
  }
}

class _MediaKindBar extends StatelessWidget {
  const _MediaKindBar({
    required this.kinds,
    required this.selected,
    required this.onSelect,
  });

  final List<({String? code, String label})> kinds;
  final String? selected;
  final ValueChanged<String?> onSelect;


  @override
  Widget build(BuildContext context) {
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        for (final k in kinds)
          GestureDetector(
            onTap: () => onSelect(k.code),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 160),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
              decoration: BoxDecoration(
                color: selected == k.code ? AppColors.of(context).blueSoft : AppColors.of(context).inputBg,
                borderRadius: BorderRadius.circular(20),
              ),
              child: Text(
                k.label,
                style: TextStyle(
                  fontSize: 13,
                  height: 1.2,
                  fontWeight:
                      selected == k.code ? FontWeight.w600 : FontWeight.w500,
                  color: selected == k.code
                      ? AppColors.of(context).blue
                      : AppColors.of(context).text.withValues(alpha: 0.78),
                ),
              ),
            ),
          ),
      ],
    );
  }
}
