import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:super_collection/core/analytics/analytics.dart';
import 'package:super_collection/core/network/api_client.dart';
import 'package:super_collection/core/ui/app_toast.dart';
import 'package:super_collection/core/ui/client_fetch_backfill.dart';
import 'package:super_collection/core/ui/parse_progress_tracker.dart';
import 'package:super_collection/core/ui/pro_copy.dart';
import 'package:super_collection/core/utils/clipboard_utils.dart';
import 'package:super_collection/core/utils/link_utils.dart';
import 'package:super_collection/features/agent/agent_host.dart';
import 'package:super_collection/features/agent/agent_spark_label.dart';
import 'package:super_collection/features/auth/auth_repository.dart';
import 'package:super_collection/core/ui/app_orientation.dart';
import 'package:super_collection/features/collection/system_filters_repository.dart';
import 'package:super_collection/features/home/add_link_sheet.dart';
import 'package:super_collection/features/collection/system_filter_list_page.dart';
import 'package:super_collection/features/home/home_library_section.dart';
import 'package:super_collection/features/home/home_loading_skeleton.dart';
import 'package:super_collection/features/home/home_modules_prefs.dart';
import 'package:super_collection/features/home/home_repository.dart';
import 'package:super_collection/features/home/home_unread_section.dart';
import 'package:super_collection/features/home/roam_list_page.dart';
import 'package:super_collection/features/home/roam_models.dart';
import 'package:super_collection/features/home/roam_mute.dart';
import 'package:super_collection/features/home/roam_open.dart';
import 'package:super_collection/features/home/roam_player_page.dart';
import 'package:super_collection/features/home/roam_stats.dart';
import 'package:super_collection/features/home/widgets/roam_stack_preview.dart';
import 'package:super_collection/features/home/widgets/roam_swipe_card.dart';
import 'package:super_collection/features/items/item_models.dart';
import 'package:super_collection/features/items/item_reading_page.dart';
import 'package:super_collection/features/items/items_repository.dart';
import 'package:super_collection/features/onboarding/coach_prefs.dart';
import 'package:super_collection/features/onboarding/home_coach_overlay.dart';
import 'package:super_collection/features/onboarding/home_toggle_tip_prefs.dart';
import 'package:super_collection/features/onboarding/shortcuts_help_page.dart';
import 'package:super_collection/features/settings/settings_modal.dart';
import 'package:super_collection/features/shell/tablet_items_split.dart';
import 'package:super_collection/features/shell/user_avatar_button.dart';
import 'package:super_collection/features/settings/quota_gate.dart';
import 'package:super_collection/features/settings/trial_expiry_banner.dart';
import 'package:super_collection/features/settings/usage_repository.dart';
import 'package:super_collection/core/ui/app_colors.dart';

/// 一级页：首页 — 「所有」整库，或「未读 + 漫游」（底栏再点切换）
class HomePage extends StatefulWidget {
  const HomePage({
    super.key,
    this.isActive = true,
    this.refreshTick = 0,
    this.onOpenAccount,
  });

  /// 是否为当前 Tab；切回时静默刷新。
  final bool isActive;

  /// 外部递增时静默刷新（如后台补齐正文完成）。
  final int refreshTick;

  /// 打开账户抽屉。
  final VoidCallback? onOpenAccount;

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> with WidgetsBindingObserver {
  Color get _bg => AppColors.of(context).bg;
  Color get _text => AppColors.of(context).text;
  Color get _blue => AppColors.of(context).blue;

  final _repo = HomeRepository();
  final _items = ItemsRepository();
  final _filtersRepo = SystemFiltersRepository();
  final _auth = AuthRepository();
  int _tabletListTick = 0;
  HomeData? _data;
  Set<String> _roamMuted = {};
  /// 首页叠卡当前队列（左右滑进下一张；滑走的接到队尾，末张→首张无缝循环）
  List<RoamSnippet> _roamDeck = [];
  /// 换卡代数，保证单卡循环时 SwipeCard 也会重建
  int _roamSwipeGen = 0;
  int _roamCycleSize = 0;
  final List<String> _roamSessionIds = [];
  bool _loading = true;
  bool _pasting = false;
  bool _isPro = false;
  String? _error;
  final _addButtonKey = GlobalKey();
  final _pasteItemKey = GlobalKey();

  /// 0=点+，1=粘贴链接，2=完成；null=未在引导
  int? _coachStep;
  int? _coachUserId;
  OverlayEntry? _coachOverlay;
  OverlayEntry? _coachMenuOverlay;
  bool _coachStarting = false;

  /// 已处理过的剪贴板链接，避免反复保存
  String? _lastClipboardHandledUrl;
  bool _clipboardOfferRunning = false;
  int _trialRefreshTick = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    UsageRefresh.version.addListener(_onUsageRefresh);
    HomeModulesPrefs.instance.addListener(_onHomeModules);
    unawaited(HomeModulesPrefs.instance.ensureLoaded());
    _load();
    unawaited(_loadPro());
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(_startCoachThenClipboard());
    });
  }

  @override
  void dispose() {
    UsageRefresh.version.removeListener(_onUsageRefresh);
    HomeModulesPrefs.instance.removeListener(_onHomeModules);
    _removeCoachOverlays();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  void _onUsageRefresh() => unawaited(_loadPro());

  void _onHomeModules() {
    if (!mounted) return;
    setState(() => _tabletListTick++);
  }

  Future<void> _loadPro() async {
    try {
      final usage = await UsageRefresh.ensure();
      if (!mounted) return;
      setState(() => _isPro = usage.isPro);
    } catch (_) {}
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && widget.isActive) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_coachStep == null) {
          unawaited(_maybeOfferClipboardLink());
        }
      });
      if (mounted) setState(() => _trialRefreshTick++);
    }
  }

  @override
  void didUpdateWidget(covariant HomePage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.isActive && !oldWidget.isActive) {
      // 整库瀑布自管列表；再拉 /home 会重建父树，封面易闪
      if (!HomeModulesPrefs.instance.showLibrary) {
        _load(quiet: true);
      }
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_coachStep == null) {
          unawaited(_startCoachThenClipboard());
        }
      });
    }
    if (widget.refreshTick != oldWidget.refreshTick) {
      _load(quiet: true);
    }
  }

  void _bumpTabletList() {
    if (!mounted) return;
    setState(() => _tabletListTick++);
  }

  Future<void> _load({bool quiet = false}) async {
    final showSpinner = !quiet || _data == null;
    if (showSpinner) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }
    try {
      final data = await _repo.fetchHome();
      final muted = await RoamMute.ids();
      if (!mounted) return;
      setState(() {
        _data = data;
        _roamMuted = muted;
        _roamDeck = List<RoamSnippet>.of(
          RoamMute.filter(data.roam.items, muted),
        );
        _roamCycleSize = _roamDeck.length;
        _roamSwipeGen = 0;
        _roamSessionIds.clear();
        _loading = false;
        _error = null;
      });
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        if (!quiet) _error = e.message;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        if (!quiet) _error = '加载失败，请检查网络或后端是否启动';
      });
    }
  }

  Future<void> _startCoachThenClipboard() async {
    await _maybeStartCoach();
    if (_coachStep == null) {
      unawaited(_maybeOfferClipboardLink());
    }
  }

  Future<void> _maybeStartCoach() async {
    if (!mounted || !widget.isActive || _coachStarting || _coachStep != null) {
      return;
    }
    _coachStarting = true;
    try {
      final session = await _auth.readSession();
      _coachUserId = session?.userId;
      final seen = await CoachPrefs.isSeen(userId: _coachUserId);
      if (!mounted || seen || !widget.isActive) return;
      _coachStep = 0;
      _syncCoachOverlay();
    } finally {
      _coachStarting = false;
    }
  }

  void _removeCoachOverlays() {
    _coachMenuOverlay?.remove();
    _coachMenuOverlay = null;
    _coachOverlay?.remove();
    _coachOverlay = null;
  }

  void _syncCoachOverlay() {
    _coachOverlay?.remove();
    _coachOverlay = null;
    if (_coachStep == null || !mounted) return;

    _coachOverlay = OverlayEntry(
      builder: (context) => _buildCoachLayer(context),
    );
    Overlay.of(context).insert(_coachOverlay!);
  }

  void _rebuildCoachOverlay() {
    _coachOverlay?.markNeedsBuild();
    _coachMenuOverlay?.markNeedsBuild();
  }

  Future<void> _finishCoach() async {
    _removeCoachOverlays();
    _coachStep = null;
    await CoachPrefs.markSeen(userId: _coachUserId);
    HomeToggleTipPrefs.requestCheck();
    if (mounted) unawaited(_maybeOfferClipboardLink());
  }

  void _coachGoToPasteStep() {
    if (_coachStep != 0) return;
    _coachStep = 1;
    _coachOverlay?.remove();
    _coachOverlay = null;
    _showCoachMenu();
    _syncCoachOverlay();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _rebuildCoachOverlay();
    });
  }

  void _coachGoToDoneStep() {
    if (_coachStep != 1) return;
    _coachMenuOverlay?.remove();
    _coachMenuOverlay = null;
    _coachStep = 2;
    _syncCoachOverlay();
  }

  Future<void> _coachTapPaste() async {
    if (_coachStep != 1) return;
    _coachMenuOverlay?.remove();
    _coachMenuOverlay = null;
    await _finishCoach();
    if (!mounted) return;
    await _pasteClipboardLink();
  }

  void _showCoachMenu() {
    _coachMenuOverlay?.remove();
    final box =
        _addButtonKey.currentContext?.findRenderObject() as RenderBox?;
    final overlay =
        Overlay.of(context).context.findRenderObject() as RenderBox?;
    if (box == null || overlay == null) return;

    final topLeft = box.localToGlobal(Offset.zero, ancestor: overlay);
    final size = box.size;
    final left = topLeft.dx + size.width - 188;
    final top = topLeft.dy + size.height + 6;

    _coachMenuOverlay = OverlayEntry(
      builder: (context) {
        return Positioned(
          left: left,
          top: top,
          width: 188,
          child: Material(
            color: AppColors.of(context).card,
            elevation: 8,
            shadowColor: Colors.black.withValues(alpha: 0.14),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
              side: BorderSide(color: AppColors.of(context).line),
            ),
            clipBehavior: Clip.antiAlias,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const _CoachMenuItem(
                  title: '添加链接',
                  subtitle: '手动输入或编辑链接',
                ),
                Divider(height: 1, color: AppColors.of(context).line),
                _CoachMenuItem(
                  key: _pasteItemKey,
                  title: '粘贴链接',
                  subtitle: '从剪贴板直接保存',
                  onTap: () => unawaited(_coachTapPaste()),
                ),
                Divider(height: 1, color: AppColors.of(context).line),
                const _CoachMenuItem(
                  title: '快捷指令',
                  subtitle: '说明与一键添加',
                ),
              ],
            ),
          ),
        );
      },
    );
    Overlay.of(context).insert(_coachMenuOverlay!);
  }

  Widget _buildCoachLayer(BuildContext context) {
    final step = _coachStep;
    if (step == null) return const SizedBox.shrink();

    if (step == 0) {
      final hole = rectForKey(_addButtonKey, inflate: 2);
      if (hole == null) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && _coachStep == 0) _rebuildCoachOverlay();
        });
        return const SizedBox.shrink();
      }
      return CoachHoleOverlay(
        hole: hole,
        holeRadius: 10,
        tooltipTop: hole.bottom + 16,
        onHoleTap: _coachGoToPasteStep,
        tooltip: CoachTooltipCard(
          stepLabel: '1 / 3',
          title: '添加收藏',
          message: '点右上角「+」，打开添加菜单。',
          confirmLabel: '下一步',
          onSkip: () => unawaited(_finishCoach()),
          onConfirm: _coachGoToPasteStep,
        ),
      );
    }

    if (step == 1) {
      final hole = rectForKey(_pasteItemKey, inflate: 0);
      if (hole == null) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && _coachStep == 1) _rebuildCoachOverlay();
        });
        return const SizedBox.shrink();
      }
      return CoachHoleOverlay(
        hole: hole,
        holeRadius: 10,
        tooltipTop: hole.bottom + 20,
        onHoleTap: () => unawaited(_coachTapPaste()),
        tooltip: CoachTooltipCard(
          stepLabel: '2 / 3',
          title: '粘贴链接',
          message: '点「粘贴链接」，读取剪贴板里的网址并直接保存。',
          confirmLabel: '下一步',
          onSkip: () => unawaited(_finishCoach()),
          onConfirm: _coachGoToDoneStep,
        ),
      );
    }

    return CoachHoleOverlay(
      tooltip: CoachTooltipCard(
        stepLabel: '3 / 3',
        title: '标签',
        message: '可在标签页整理层级；阅读页也可手动增删标签。',
        confirmLabel: '开始使用',
        showSkip: false,
        onConfirm: () => unawaited(_finishCoach()),
      ),
    );
  }

  Future<void> _openAgent() async {
    await openAgent(context);
  }

  Future<void> _onAddPressed() async {
    if (_coachStep != null) return;
    final box =
        _addButtonKey.currentContext?.findRenderObject() as RenderBox?;
    if (box == null || !mounted) return;

    final overlay =
        Overlay.of(context).context.findRenderObject() as RenderBox?;
    if (overlay == null) return;

    final topLeft = box.localToGlobal(Offset.zero, ancestor: overlay);
    final size = box.size;
    // 菜单右对齐到「+」按钮右侧
    final position = RelativeRect.fromLTRB(
      topLeft.dx + size.width - 188,
      topLeft.dy + size.height + 6,
      overlay.size.width - (topLeft.dx + size.width),
      overlay.size.height - (topLeft.dy + size.height + 6),
    );

    final action = await showMenu<String>(
      context: context,
      position: position,
      elevation: 8,
      color: AppColors.of(context).card,
      shadowColor: Colors.black.withValues(alpha: 0.14),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(color: AppColors.of(context).line),
      ),
      constraints: const BoxConstraints(minWidth: 188, maxWidth: 188),
      items: [
        PopupMenuItem<String>(
          value: 'add',
          height: 64,
          padding: EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Text(
                '添加链接',
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w500,
                  color: AppColors.of(context).text,
                ),
              ),
              SizedBox(height: 4),
              Text(
                '手动输入或编辑链接',
                style: TextStyle(
                  fontSize: 12,
                  color: AppColors.of(context).muted,
                ),
              ),
            ],
          ),
        ),
        PopupMenuItem<String>(
          value: 'paste',
          height: 64,
          padding: EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Text(
                '粘贴链接',
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w500,
                  color: AppColors.of(context).text,
                ),
              ),
              SizedBox(height: 4),
              Text(
                '从剪贴板直接保存',
                style: TextStyle(
                  fontSize: 12,
                  color: AppColors.of(context).muted,
                ),
              ),
            ],
          ),
        ),
        PopupMenuItem<String>(
          value: 'shortcuts',
          height: 64,
          padding: EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Text(
                '快捷指令',
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w500,
                  color: AppColors.of(context).text,
                ),
              ),
              SizedBox(height: 4),
              Text(
                '说明与一键添加',
                style: TextStyle(
                  fontSize: 12,
                  color: AppColors.of(context).muted,
                ),
              ),
            ],
          ),
        ),
      ],
    );

    if (!mounted || action == null) return;
    switch (action) {
      case 'add':
        await showAddLinkSheet(context);
        if (mounted) await _load(quiet: true);
      case 'paste':
        await _pasteClipboardLink();
      case 'shortcuts':
        await openSettingsPage(context, const ShortcutsHelpPage());
    }
  }

  /// 主动从剪贴板读取并保存链接（菜单「粘贴链接」）
  Future<void> _pasteClipboardLink() async {
    if (_pasting) return;
    final url = await readClipboardHttpUrl();
    if (!mounted) return;
    if (url == null || !isValidHttpUrl(url)) {
      AppToast.show(context, '剪贴板里没有链接');
      return;
    }
    await _saveClipboardUrl(url);
  }

  /// 进首页 / 从后台回前台：剪贴板有可用链接则直接保存
  Future<void> _maybeOfferClipboardLink() async {
    if (!mounted ||
        !widget.isActive ||
        _pasting ||
        _clipboardOfferRunning ||
        _coachStep != null ||
        _coachStarting) {
      return;
    }
    // 首页被盖住（详情/弹层）时不抢焦点
    final route = ModalRoute.of(context);
    if (route != null && !route.isCurrent) return;

    _clipboardOfferRunning = true;
    try {
      // 先读剪贴板：尽快弹出系统「允许粘贴」，不要被补齐队列拖住
      final url = await readClipboardHttpUrl(probeFirst: true);
      if (!mounted) return;
      if (url == null || !isValidHttpUrl(url)) return;
      if (url == _lastClipboardHandledUrl) return;

      // 仅入库前短等补齐（避免 begin 抢进度条）；最多约 2s
      var wait = 0;
      while (ClientFetchBackfill.isRunning && wait < 20) {
        await Future<void>.delayed(const Duration(milliseconds: 100));
        wait++;
        if (!mounted) return;
      }

      await _saveClipboardUrl(url);
    } finally {
      _clipboardOfferRunning = false;
    }
  }

  Future<void> _saveClipboardUrl(String url) async {
    if (_pasting) return;
    _lastClipboardHandledUrl = url;
    setState(() => _pasting = true);
    ParseProgressTracker.begin();
    Analytics.instance.itemSaveStart(source: 'clipboard');
    try {
      final result = await _items.createItem(url);
      if (!mounted) return;
      Analytics.instance.itemSaveSuccess(
        source: 'clipboard',
        itemId: result.item.id,
        platform: result.item.platform,
        existed: result.existed,
      );
      await clearClipboard();
      if (result.existed && result.item.isSuccess) {
        ParseProgressTracker.cancel();
        AppToast.show(context, '该链接已收藏');
      } else {
        unawaited(
          ParseProgressTracker.watchItem(
            result.item.id,
            initialStatus: result.item.status,
            platform: result.item.platform,
            url: result.item.canonicalUrl ?? result.item.url,
            onSettled: () {
              _bumpTabletList();
              return _load(quiet: true);
            },
          ),
        );
      }
      _bumpTabletList();
      await _load(quiet: true);
    } on ApiException catch (e) {
      ParseProgressTracker.cancel();
      Analytics.instance.itemSaveFail(
        source: 'clipboard',
        errorCode: e.code ?? e.message,
      );
      if (!mounted) return;
      await handleApiException(context, e);
    } catch (_) {
      ParseProgressTracker.cancel();
      Analytics.instance.itemSaveFail(
        source: 'clipboard',
        errorCode: 'unknown',
      );
      if (!mounted) return;
      AppToast.show(context, '保存失败，请检查网络或后端是否启动');
    } finally {
      if (mounted) setState(() => _pasting = false);
    }
  }

  Future<void> _openRoamItem(RoamSnippet snippet) async {
    try {
      await openRoamItemReading(context, snippet);
    } on ApiException catch (e) {
      if (!mounted) return;
      AppToast.show(context, e.message);
    } catch (_) {
      if (!mounted) return;
      AppToast.show(context, '打开失败');
    }
  }

  Future<void> _openRoamFull(RoamSnippet snippet) async {
    final result = await showRoamQuoteDetail(context, snippet: snippet);
    if (!mounted) return;
    if (result == RoamDetailResult.muted) {
      final muted = await RoamMute.ids();
      if (!mounted) return;
      setState(() {
        _roamMuted = muted;
        _roamDeck = List<RoamSnippet>.of(_roamDeck)
          ..removeWhere((e) => e.id == snippet.id);
        _roamCycleSize = _roamDeck.length;
        _roamSwipeGen += 1;
        _roamSessionIds.remove(snippet.id);
      });
      AppToast.show(context, '已不再回顾');
      if (_roamDeck.isEmpty) await _load(quiet: true);
    }
  }

  void _onRoamSwiped(RoamSnippet snippet, RoamSwipeDir dir) {
    List<String>? completedIds;
    setState(() {
      // 滑走的接到队尾 → 末张之后前卡自然是原先第一张，无空档。
      final next = List<RoamSnippet>.of(_roamDeck)
        ..removeWhere((e) => e.id == snippet.id);
      next.add(snippet);
      _roamDeck = next;
      _roamSwipeGen += 1;
      if (!_roamSessionIds.contains(snippet.id)) {
        _roamSessionIds.add(snippet.id);
      }
      if (_roamCycleSize > 0 &&
          _roamSessionIds.length >= _roamCycleSize) {
        completedIds = List<String>.of(_roamSessionIds);
        _roamSessionIds.clear();
      }
    });
    final ids = completedIds;
    if (ids != null) {
      unawaited(RoamStats.recordSession(ids));
    }
  }

  void _openRoamList() {
    Navigator.of(context)
        .push(
      MaterialPageRoute<void>(
        builder: (_) => const RoamListPage(),
      ),
    )
        .then((_) {
      if (mounted) _load();
    });
  }

  Widget _tabletAddButton() {
    return IconButton(
      key: _addButtonKey,
      tooltip: '添加',
      onPressed: _pasting ? null : _onAddPressed,
      icon: Container(
        width: 32,
        height: 32,
        decoration: BoxDecoration(
          color: _pasting ? _blue.withValues(alpha: 0.45) : _blue,
          shape: BoxShape.circle,
        ),
        alignment: Alignment.center,
        child: SvgPicture.asset(
          'assets/icons/add.svg',
          width: 18,
          height: 18,
          colorFilter: const ColorFilter.mode(Colors.white, BlendMode.srcIn),
        ),
      ),
    );
  }

  Widget _buildTabletBody() {
    final library = HomeModulesPrefs.instance.showLibrary;
    return TabletItemsSplit(
      title: library ? '收藏' : unreadSectionTitle(isPro: _isPro),
      emptyText: library ? '暂无收藏' : unreadEmptyText(isPro: _isPro),
      openEntry: library ? 'home_library' : 'unread',
      refreshTick: widget.refreshTick + _tabletListTick,
      trailing: _tabletAddButton(),
      autoSelectFirst: false,
      showMediaKinds: false,
      showTimePeriods: true,
      agentHostActive: widget.isActive,
      loader: ({required limit, required offset, mediaKind, period}) =>
          _filtersRepo.listItems(
        filter: library ? 'all' : 'unread',
        period: period,
        limit: limit,
        offset: offset,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (AppOrientation.isTablet(context)) {
      return ColoredBox(
        color: _bg,
        child: _buildTabletBody(),
      );
    }

    final roam = _roamDeck;

    return Scaffold(
      backgroundColor: _bg,
      resizeToAvoidBottomInset: false,
      appBar: AppBar(
        backgroundColor: AppColors.of(context).card,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        toolbarHeight: 56,
        titleSpacing: 0,
        automaticallyImplyLeading: false,
        leadingWidth: 56,
        leading: Padding(
          padding: const EdgeInsets.only(left: 12),
          child: UserAvatarButton(
            onPressed: widget.onOpenAccount ?? () {},
          ),
        ),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 4),
            child: TextButton(
              onPressed: _openAgent,
              style: TextButton.styleFrom(
                foregroundColor: _blue,
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                minimumSize: Size.zero,
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              child: const AgentSparkLabel(),
            ),
          ),
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: IconButton(
              key: _addButtonKey,
              tooltip: '添加',
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints(minWidth: 36, minHeight: 36),
              onPressed: _pasting ? null : _onAddPressed,
              icon: Container(
                width: 32,
                height: 32,
                decoration: BoxDecoration(
                  color: _pasting
                      ? _blue.withValues(alpha: 0.45)
                      : _blue,
                  shape: BoxShape.circle,
                ),
                alignment: Alignment.center,
                child: SvgPicture.asset(
                  'assets/icons/add.svg',
                  width: 18,
                  height: 18,
                  colorFilter: const ColorFilter.mode(
                    Colors.white,
                    BlendMode.srcIn,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
      body: Builder(
        builder: (context) {
          final library = HomeModulesPrefs.instance.showLibrary;
          // 整库不依赖 /home 摘要，直接进列表（自带骨架）；未读+漫游等摘要时用骨架
          final Widget content;
          if (library) {
            content = _buildPhoneHomeBody(
              unread: const <CollectionItem>[],
              roam: const <RoamSnippet>[],
            );
          } else if (_loading && _data == null) {
            content = _unreadRefreshScroll(
              child: const Padding(
                padding: EdgeInsets.only(top: 12),
                child: HomeUnreadRoamLoadingSkeleton(),
              ),
            );
          } else if (_error != null && _data == null) {
            content = ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              children: [
                const SizedBox(height: 80),
                Center(
                  child: Text(
                    _error!,
                    style: TextStyle(color: AppColors.of(context).muted),
                  ),
                ),
                TextButton(onPressed: _load, child: const Text('重试')),
              ],
            );
          } else {
            content = _buildPhoneHomeBody(
              unread: _data?.unread.items ?? const <CollectionItem>[],
              roam: roam,
            );
          }
          // 整库模式由 HomeLibrarySection 自带下拉刷新，避免叠两个指示器
          if (library) return content;
          return RefreshIndicator(
            onRefresh: () => _load(quiet: true),
            child: content,
          );
        },
      ),
    );
  }

  void _openUnreadFilter() {
    Navigator.of(context)
        .push(
      MaterialPageRoute<void>(
        builder: (_) => SystemFilterListPage(
          code: 'unread',
          title: unreadSectionTitle(isPro: _isPro),
        ),
      ),
    )
        .then((_) {
      if (mounted) _load();
    });
  }

  Future<void> _openUnreadItem(CollectionItem item) async {
    final deleted = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => ItemReadingPage(
          itemId: item.id,
          initialItem: item,
          openEntry: 'unread',
        ),
      ),
    );
    if (!mounted) return;
    if (deleted == true) {
      final data = _data;
      if (data == null) return;
      setState(() {
        _data = HomeData(
          unread: HomeSectionData(
            total: (data.unread.total - 1).clamp(0, 1 << 30),
            items: data.unread.items.where((e) => e.id != item.id).toList(),
          ),
          recentRead: data.recentRead,
          roam: data.roam,
        );
      });
      return;
    }
    await _load(quiet: true);
  }

  Widget _buildPhoneHomeBody({
    required List<CollectionItem> unread,
    required List<RoamSnippet> roam,
  }) {
    final library = HomeModulesPrefs.instance.showLibrary;
    final padBottom = 12.0 + MediaQuery.paddingOf(context).bottom;

    if (library) {
      return Padding(
        padding: const EdgeInsets.only(top: 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: TrialExpiryBannerHost(
                margin: const EdgeInsets.only(bottom: 12),
                refreshTick: widget.refreshTick + _trialRefreshTick,
              ),
            ),
            Expanded(
              child: HomeLibrarySection(
                isActive: widget.isActive,
                refreshTick: widget.refreshTick,
              ),
            ),
          ],
        ),
      );
    }

    return _unreadRefreshScroll(
      child: Padding(
        padding: const EdgeInsets.only(top: 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: TrialExpiryBannerHost(
                margin: const EdgeInsets.only(bottom: 12),
                refreshTick: widget.refreshTick + _trialRefreshTick,
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: HomeUnreadSection(
                isPro: _isPro,
                items: unread,
                onMore: _openUnreadFilter,
                onOpen: (item) => unawaited(_openUnreadItem(item)),
              ),
            ),
            const SizedBox(height: 8),
            Expanded(
              child: Padding(
                padding: EdgeInsets.fromLTRB(16, 0, 16, padBottom),
                child: _HomeRoamSection(
                  title: roamSectionTitle(isPro: _isPro),
                  emptyText: roamEmptyText(isPro: _isPro),
                  items: roam,
                  swipeGen: _roamSwipeGen,
                  moreLabel: roamMoreLabel(isPro: _isPro),
                  onMore: _openRoamList,
                  onOpenFull: (s) => unawaited(_openRoamFull(s)),
                  onOpenItem: (s) => unawaited(_openRoamItem(s)),
                  onSwiped: _onRoamSwiped,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// 未读首页一屏定高，但仍可竖向过冲，供下拉刷新。
  Widget _unreadRefreshScroll({required Widget child}) {
    return LayoutBuilder(
      builder: (context, constraints) {
        return SingleChildScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          child: SizedBox(
            height: constraints.maxHeight,
            width: constraints.maxWidth,
            child: child,
          ),
        );
      },
    );
  }
}

class _HomeRoamSection extends StatelessWidget {
  const _HomeRoamSection({
    required this.title,
    required this.emptyText,
    required this.items,
    required this.swipeGen,
    required this.onMore,
    required this.onOpenFull,
    required this.onOpenItem,
    required this.onSwiped,
    this.moreLabel = '全部 ›',
  });

  final String title;
  final String emptyText;
  final List<RoamSnippet> items;
  final int swipeGen;
  final VoidCallback onMore;
  final ValueChanged<RoamSnippet> onOpenFull;
  final ValueChanged<RoamSnippet> onOpenItem;
  final void Function(RoamSnippet snippet, RoamSwipeDir dir) onSwiped;
  final String moreLabel;


  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Text(
              title,
              style: TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w500,
                color: AppColors.of(context).text,
              ),
            ),
            const Spacer(),
            GestureDetector(
              onTap: onMore,
              behavior: HitTestBehavior.opaque,
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 2),
                child: Text(
                  moreLabel,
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
        Expanded(
          child: LayoutBuilder(
            builder: (context, constraints) {
              final height = constraints.maxHeight;
              if (items.isEmpty) {
                return Container(
                  height: height,
                  width: double.infinity,
                  decoration: BoxDecoration(
                    color: AppColors.of(context).card,
                    borderRadius: BorderRadius.circular(16),
                  ),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(
                        Icons.format_quote_rounded,
                        size: 42,
                        color: AppColors.of(context).iconMuted,
                      ),
                      const SizedBox(height: 10),
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 24),
                        child: Text(
                          emptyText,
                          textAlign: TextAlign.center,
                          style: TextStyle(fontSize: 14, color: AppColors.of(context).muted),
                        ),
                      ),
                    ],
                  ),
                );
              }
              return RoamStackPreview(
                items: items,
                swipeGen: swipeGen,
                height: height,
                onOpenFull: onOpenFull,
                onOpenItem: onOpenItem,
                onSwiped: onSwiped,
              );
            },
          ),
        ),
      ],
    );
  }
}

class _CoachMenuItem extends StatelessWidget {
  const _CoachMenuItem({
    super.key,
    required this.title,
    required this.subtitle,
    this.onTap,
  });

  final String title;
  final String subtitle;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              title,
              style: TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w500,
                color: AppColors.of(context).text,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              subtitle,
              style: TextStyle(
                fontSize: 12,
                color: AppColors.of(context).muted,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
