import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:super_collection/features/settings/settings_modal.dart';
import 'package:in_app_purchase/in_app_purchase.dart';
import 'package:super_collection/core/analytics/analytics.dart';
import 'package:super_collection/core/analytics/screen_dwell_tracker.dart';
import 'package:super_collection/core/network/api_client.dart';
import 'package:super_collection/core/ui/app_orientation.dart';
import 'package:super_collection/core/ui/app_toast.dart';
import 'package:super_collection/features/settings/ai_agent_help_page.dart';
import 'package:super_collection/features/settings/apple_iap_service.dart';
import 'package:super_collection/features/settings/legal_docs.dart';
import 'package:super_collection/features/settings/simple_doc_page.dart';
import 'package:super_collection/features/settings/usage_repository.dart';
import 'package:super_collection/features/settings/wechat_pay_service.dart';
import 'package:super_collection/core/ui/app_colors.dart';

/// 订阅升级页（普通 / 太子 / 帝王；iOS StoreKit / Android 微信）
class UpgradeProPage extends StatefulWidget {
  const UpgradeProPage({
    super.key,
    this.from = 'settings',
    this.initialTier,
  });

  /// settings | quota | feature_gate
  final String from;

  /// 引导订阅时预选档位：`basic` | `prince` | `emperor`
  final String? initialTier;

  @override
  State<UpgradeProPage> createState() => _UpgradeProPageState();
}

class _UpgradeProPageState extends State<UpgradeProPage> with ScreenDwellMixin {
  Color get _bg => AppColors.of(context).bg;
  Color get _text => AppColors.of(context).text;
  Color get _muted => AppColors.of(context).muted;
  Color get _accent => AppColors.of(context).blue;
  Color get _accentSoft => AppColors.of(context).blueSoft;
  Color get _border => AppColors.of(context).skeleton;

  final _iap = AppleIapService();
  final _wechat = WechatPayService();
  final _usageRepo = UsageRepository();

  Map<String, ProductDetails> _products = {};
  /// 月付 SKU → 是否仍有资格领取免费试用（StoreKit2）
  Map<String, bool> _introEligible = {};
  PlanQuotasTable _quotas = PlanQuotasTable.defaults;
  BillingProductsConfig? _billing;
  String _selectedTier = UsagePlan.basic;
  /// 当前账号展示档位（`free` / `basic` / `prince` / `emperor`）
  String _currentPlan = UsagePlan.free;
  /// 各档实购；普通买断与太子/帝王可并存，互不覆盖
  OwnedPlans _ownedPlans = OwnedPlans.none;
  bool _productsLoading = true;
  AppleIapPhase? _phase;
  bool _restoreFlow = false;
  String? _error;
  bool _yearlyBilling = false;

  bool get _isIos => !kIsWeb && Platform.isIOS;
  bool get _isAndroid => !kIsWeb && Platform.isAndroid;
  bool get _busy => _phase != null;
  bool get _wechatReady =>
      _isAndroid && (_billing?.wechat.configured ?? false);
  WechatBillingConfig get _wechatCfg =>
      _billing?.wechat ?? WechatBillingConfig.none;
  AndroidTrialOffer get _androidTrial =>
      _billing?.androidTrial ?? AndroidTrialOffer.none;
  bool get _androidTrialEligible =>
      _isAndroid && _androidTrial.eligible;

  /// Android：月付太子且有资格时走领取 CTA（不经支付）
  bool _canClaimAndroidTrial(String tier) {
    if (!_androidTrialEligible || _yearlyBilling) return false;
    if (_isTierOwned(tier)) return false;
    return UsagePlan.normalize(tier) == UsagePlan.prince;
  }

  /// 该档是否已实购（普通≠被太子覆盖）
  bool _isTierOwned(String tier) => _ownedPlans.owns(tier);

  bool get _selectedOwned => _isTierOwned(_selectedTier);

  /// 仍可升级的最低一档；全开通则 `null`
  String? get _nextUpgradeableTier {
    for (final t in [
      UsagePlan.basic,
      UsagePlan.prince,
      UsagePlan.emperor,
    ]) {
      if (!_isTierOwned(t)) return t;
    }
    return null;
  }

  String get _phaseLabel {
    switch (_phase) {
      case AppleIapPhase.paying:
        return '支付中…';
      case AppleIapPhase.activating:
        return '开通中…';
      case AppleIapPhase.restoring:
        return '恢复中…';
      case null:
        return '';
    }
  }

  String _tierDisplayName(String tier) {
    switch (UsagePlan.normalize(tier)) {
      case UsagePlan.basic:
        return '普通会员';
      case UsagePlan.emperor:
        return '帝王Pro';
      default:
        return '太子Pro';
    }
  }

  @override
  String get dwellScreen => AnalyticsScreens.pro;

  @override
  Map<String, Object?> get dwellProps => {'from': widget.from};

  @override
  void initState() {
    super.initState();
    final t = UsagePlan.normalize(widget.initialTier);
    if (t == UsagePlan.emperor) {
      _selectedTier = UsagePlan.emperor;
    } else if (t == UsagePlan.basic) {
      _selectedTier = UsagePlan.basic;
    } else if (t == UsagePlan.prince) {
      _selectedTier = UsagePlan.prince;
    }
    Analytics.instance.proPageView(from: widget.from);
    _load();
  }

  @override
  void dispose() {
    _iap.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _productsLoading = _isIos;
      _error = null;
    });

    // 1) 先拉额度与当前方案（快），立刻上屏；商品 id 一并拿到
    final billingFuture = _usageRepo.fetchBillingProducts();
    UsageSummary? usage;
    try {
      usage = await _usageRepo.fetchUsage();
    } catch (_) {
      usage = null;
    }
    final billing = await billingFuture;
    if (!mounted) return;
    setState(() {
      _quotas = billing.quotas;
      _billing = billing;
      if (usage != null) {
        _currentPlan = UsagePlan.normalize(usage.plan);
        _ownedPlans = usage.ownedPlans;
        _ensureSelectedTierUpgradeable();
      }
    });

    if (!_isIos) {
      setState(() => _productsLoading = false);
      return;
    }

    try {
      final result = await _iap.loadProducts(productIds: billing.allIds);
      if (!mounted) return;
      final eligible = await _resolveIntroEligibility(result.products);
      if (!mounted) return;
      setState(() {
        _products = result.products;
        _introEligible = eligible;
        _productsLoading = false;
        _error = null;
      });
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _productsLoading = false;
        _introEligible = {};
        _error = e.message;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _productsLoading = false;
        _introEligible = {};
        _error = '无法加载订阅商品';
      });
    }
  }

  /// 若当前选中档已开通，自动切到下一可升级档（仍可手动点回已开通档查看权益）
  void _ensureSelectedTierUpgradeable() {
    if (!_isTierOwned(_selectedTier)) return;
    final next = _nextUpgradeableTier;
    if (next != null) _selectedTier = next;
  }

  bool get _isBasicSelected =>
      UsagePlan.normalize(_selectedTier) == UsagePlan.basic;

  String get _basicLifetimeId =>
      _billing?.basicLifetime ?? IapProductIds.basicLifetime;

  TierProductIds get _tierIds => _idsForTier(_selectedTier);

  ProductDetails? get _selected => _productForTier(_selectedTier);

  TierProductIds _idsForTier(String tier) {
    final billing = _billing;
    final t = UsagePlan.normalize(tier);
    if (billing == null) {
      switch (t) {
        case UsagePlan.emperor:
          return const TierProductIds(
            monthly: IapProductIds.emperorMonthly,
            yearly: IapProductIds.emperorYearly,
          );
        default:
          return const TierProductIds(
            monthly: IapProductIds.princeMonthly,
            yearly: IapProductIds.princeYearly,
          );
      }
    }
    switch (t) {
      case UsagePlan.emperor:
        return billing.emperor;
      default:
        return billing.prince;
    }
  }

  ProductDetails? _productForTier(String tier) {
    final t = UsagePlan.normalize(tier);
    if (t == UsagePlan.basic) {
      final direct = _products[_basicLifetimeId];
      if (direct != null) return direct;
      for (final p in _products.values) {
        final id = p.id.toLowerCase();
        if (id.contains('basic') &&
            !id.contains('month') &&
            !id.contains('year')) {
          return p;
        }
      }
      return null;
    }

    final ids = _idsForTier(tier);
    final preferred = _yearlyBilling ? ids.yearly : ids.monthly;
    final direct = _products[preferred];
    if (direct != null) return direct;

    for (final p in _products.values) {
      final id = p.id.toLowerCase();
      final isEmperor = id.contains('emperor');
      final isBasic = id.contains('basic');
      if (t == UsagePlan.prince && (isEmperor || isBasic)) continue;
      if (t == UsagePlan.emperor && !isEmperor) continue;
      final isYear = _isYearlyProduct(p);
      if (_yearlyBilling == isYear) return p;
    }
    return null;
  }

  Future<Map<String, bool>> _resolveIntroEligibility(
    Map<String, ProductDetails> products,
  ) async {
    final out = <String, bool>{};
    for (final entry in products.entries) {
      final offer = freeTrialOfferOf(entry.value);
      if (offer == null) continue;
      out[entry.key] = await isIntroOfferEligible(entry.key);
    }
    return out;
  }

  /// 当前周期下该档位可展示的免费试用（仅月付 + ASC 已配 + 有资格）
  AppleFreeTrialOffer? _trialForTier(String tier) {
    if (_yearlyBilling) return null;
    final p = _productForTier(tier);
    if (p == null) return null;
    final offer = freeTrialOfferOf(p);
    if (offer == null) return null;
    if (_introEligible[p.id] == false) return null;
    return offer;
  }

  AppleFreeTrialOffer? get _selectedTrial => _trialForTier(_selectedTier);

  WechatPaySku? _wechatSkuForTier(String tier) {
    return _wechatCfg.skuFor(
      plan: UsagePlan.normalize(tier),
      yearly: _yearlyBilling,
    );
  }

  /// 已开通档始终显示文案；其余等 Store / 微信价目就绪后再出价。
  Widget? _cardPriceWidget(String tier, {required bool selected}) {
    if (_isTierOwned(tier)) {
      return Text(
        '已开通',
        style: TextStyle(
          fontSize: 18,
          fontWeight: FontWeight.w700,
          color: selected ? _accent : _muted,
          height: 1.2,
        ),
      );
    }
    if (_canClaimAndroidTrial(tier)) {
      return Text(
        '免费试用 ${_androidTrial.days} 天',
        style: TextStyle(
          fontSize: 22,
          fontWeight: FontWeight.w700,
          color: selected ? _accent : _text,
          height: 1.2,
        ),
      );
    }
    if (_wechatReady) {
      return _wechatPriceWidgetForTier(tier, selected: selected);
    }
    if (!_isIos || _productsLoading || _error != null) return null;
    return _priceWidgetForTier(tier, selected: selected);
  }

  Widget? _wechatPriceWidgetForTier(String tier, {required bool selected}) {
    final t = UsagePlan.normalize(tier);
    if (t == UsagePlan.basic) {
      final sku = _wechatSkuForTier(tier);
      if (sku == null || sku.priceFen <= 0) return null;
      return Text(
        '${sku.displayPrice} 一次买断',
        style: TextStyle(
          fontSize: 22,
          fontWeight: FontWeight.w700,
          color: selected ? _accent : _text,
          height: 1.2,
        ),
      );
    }
    if (_yearlyBilling) {
      return _wechatYearlySavingsLabel(tier, selected: selected);
    }
    final sku = _wechatSkuForTier(tier);
    if (sku == null || sku.priceFen <= 0) return null;
    return Text(
      '${sku.displayPrice}/月',
      style: TextStyle(
        fontSize: 22,
        fontWeight: FontWeight.w700,
        color: selected ? _accent : _text,
        height: 1.2,
      ),
    );
  }

  /// 微信年付：与 iOS 相同——删除线（月×12）+「立省」；实付在 CTA。
  Widget? _wechatYearlySavingsLabel(String tier, {required bool selected}) {
    final plan = UsagePlan.normalize(tier);
    final monthly = _wechatCfg.skuFor(plan: plan, yearly: false);
    final yearly = _wechatCfg.skuFor(plan: plan, yearly: true);
    if (yearly == null || yearly.priceFen <= 0) return null;

    final accent = selected ? _accent : _text;
    if (monthly == null || monthly.priceFen <= 0) {
      return Text(
        '${yearly.displayPrice}/年',
        style: TextStyle(
          fontSize: 22,
          fontWeight: FontWeight.w700,
          color: accent,
          height: 1.2,
        ),
      );
    }

    final fullYearFen = monthly.priceFen * 12;
    final saveFen = fullYearFen - yearly.priceFen;
    if (saveFen <= 0) {
      return Text(
        '${yearly.displayPrice}/年',
        style: TextStyle(
          fontSize: 22,
          fontWeight: FontWeight.w700,
          color: accent,
          height: 1.2,
        ),
      );
    }

    return _YearlySaveBadge(
      struckPrice: _formatFenYuan(fullYearFen),
      saveAmount: _formatFenYuan(saveFen),
      emphasized: selected,
    );
  }

  static String _formatFenYuan(int fen) {
    final yuan = fen / 100.0;
    final body = yuan == yuan.roundToDouble()
        ? yuan.toStringAsFixed(0)
        : yuan.toStringAsFixed(2);
    return '¥$body';
  }

  /// 普通：买断价；太子/帝王月付价签；年付：删除线（月×12）+ 立省。
  Widget? _priceWidgetForTier(String tier, {required bool selected}) {
    final t = UsagePlan.normalize(tier);
    if (t == UsagePlan.basic) {
      final p = _productForTier(tier);
      if (p == null) return null;
      return Text(
        '${p.price} 一次买断',
        style: TextStyle(
          fontSize: 22,
          fontWeight: FontWeight.w700,
          color: selected ? _accent : _text,
          height: 1.2,
        ),
      );
    }
    if (_yearlyBilling) {
      return _yearlySavingsLabel(tier, selected: selected);
    }
    final label = _monthlyPriceLabelForTier(tier);
    if (label == null) return null;
    return Text(
      label,
      style: TextStyle(
        fontSize: 22,
        fontWeight: FontWeight.w700,
        color: selected ? _accent : _text,
        height: 1.2,
      ),
    );
  }

  String? _monthlyPriceLabelForTier(String tier) {
    final p = _productForTier(tier);
    if (p == null) return null;
    final trial = _trialForTier(tier);
    if (trial != null) {
      return '免费试用 ${trial.days} 天，之后 ${p.price}/月，试用期间可取消';
    }
    return '${p.price}/月';
  }

  Widget? _yearlySavingsLabel(String tier, {required bool selected}) {
    final ids = _idsForTier(tier);
    final monthly = _products[ids.monthly];
    final yearly = _products[ids.yearly];
    if (yearly == null) return null;

    final accent = selected ? _accent : _text;
    if (monthly == null || monthly.rawPrice <= 0 || yearly.rawPrice <= 0) {
      return Text(
        '${yearly.price}/年',
        style: TextStyle(
          fontSize: 22,
          fontWeight: FontWeight.w700,
          color: accent,
          height: 1.2,
        ),
      );
    }

    final fullYear = monthly.rawPrice * 12;
    final save = fullYear - yearly.rawPrice;
    if (save <= 0.01) {
      return Text(
        '${yearly.price}/年',
        style: TextStyle(
          fontSize: 22,
          fontWeight: FontWeight.w700,
          color: accent,
          height: 1.2,
        ),
      );
    }

    final fullLabel = _formatMoney(monthly, fullYear);
    final saveLabel = _formatMoney(monthly, save);
    return _YearlySaveBadge(
      struckPrice: fullLabel,
      saveAmount: saveLabel,
      emphasized: selected,
    );
  }

  static String _formatMoney(ProductDetails ref, double amount) {
    final sym = ref.currencySymbol.trim().isNotEmpty
        ? ref.currencySymbol
        : '¥';
    final rounded = (amount * 100).round() / 100;
    final body = rounded == rounded.roundToDouble()
        ? rounded.toStringAsFixed(0)
        : rounded.toStringAsFixed(2);
    return '$sym$body';
  }

  void _setBillingPeriod(bool yearly) {
    setState(() => _yearlyBilling = yearly);
  }

  List<String> _missingIdsForSelectedTier() {
    if (_isBasicSelected) {
      return _products.containsKey(_basicLifetimeId)
          ? const []
          : [_basicLifetimeId];
    }
    final ids = _tierIds;
    return [ids.monthly, ids.yearly]
        .where((id) => !_products.containsKey(id))
        .toList();
  }

  bool get _selectedTierProductsReady =>
      _productForTier(_selectedTier) != null;

  bool _isYearlyProduct(ProductDetails? p) {
    if (p == null) return false;
    final id = p.id.toLowerCase();
    return id.contains('year') || id.contains('annual');
  }

  String _subscribeLabel() => _subscribeLabelForTier(_selectedTier);

  String _subscribeLabelForTier(String tier) {
    final t = UsagePlan.normalize(tier);
    final buyingThis =
        _busy && !_restoreFlow && t == UsagePlan.normalize(_selectedTier);
    if (buyingThis) return _phaseLabel;
    if (_isTierOwned(tier)) return '已开通 ${_tierDisplayName(tier)}';
    if (_canClaimAndroidTrial(tier)) {
      return '免费试用 ${_androidTrial.days} 天';
    }
    if (_wechatReady) {
      final sku = _wechatSkuForTier(tier);
      if (sku == null) return t == UsagePlan.basic ? '一次买断' : '微信支付';
      if (t == UsagePlan.basic) return '微信支付 ${sku.displayPrice}';
      return _yearlyBilling
          ? '微信支付 ${sku.displayPrice}/年'
          : '微信支付 ${sku.displayPrice}/月';
    }
    final p = _productForTier(tier);
    if (t == UsagePlan.basic) {
      if (p == null) return '一次买断';
      return '一次买断 ${p.price}';
    }
    if (p == null) return '立即订阅';
    if (_isYearlyProduct(p)) return '订阅 ${p.price} / 年';
    final trial = _trialForTier(tier);
    if (trial != null) return '免费试用 ${trial.days} 天';
    return '立即订阅';
  }

  bool _ctaEnabledForTier(String tier) {
    if (_busy || _isTierOwned(tier)) return false;
    if (_canClaimAndroidTrial(tier)) return true;
    if (_wechatReady) return _wechatSkuForTier(tier) != null;
    if (!_isIos) return false;
    if (_productsLoading || _error != null) return false;
    return _productForTier(tier) != null;
  }

  void _setPhase(AppleIapPhase? phase) {
    if (!mounted) return;
    setState(() => _phase = phase);
  }

  Future<void> _buy([String? tier]) async {
    final t = UsagePlan.normalize(tier ?? _selectedTier);
    if (_busy || _isTierOwned(t)) return;
    if (_canClaimAndroidTrial(t)) {
      await _claimAndroidTrial();
      return;
    }
    if (_wechatReady) {
      await _buyWechat(t);
      return;
    }
    final product = _productForTier(t);
    if (product == null) return;
    setState(() {
      _selectedTier = t;
      _restoreFlow = false;
      _phase = AppleIapPhase.paying;
    });
    Analytics.instance.iapPurchaseStart(
      productId: product.id,
      from: widget.from,
    );
    try {
      await _iap.buy(
        product,
        onPhase: _setPhase,
      );
      if (!mounted) return;
      UsageRefresh.bump();
      AppToast.show(context, '${_tierDisplayName(t)} 已开通');
      Navigator.of(context).maybePop(true);
    } on ApiException catch (e) {
      if (!mounted) return;
      Analytics.instance.iapPurchaseFail(
        productId: product.id,
        errorCode: e.code ?? e.message,
      );
      if (e.message.contains('取消')) {
        AppToast.show(context, '已取消');
      } else {
        AppToast.show(context, e.message);
      }
    } catch (e) {
      if (!mounted) return;
      Analytics.instance.iapPurchaseFail(
        productId: product.id,
        errorCode: e.toString(),
      );
      AppToast.show(context, '购买失败，请稍后重试');
    } finally {
      if (mounted) {
        setState(() {
          _phase = null;
          _restoreFlow = false;
        });
      }
    }
  }

  Future<void> _claimAndroidTrial() async {
    if (_busy) return;
    setState(() {
      _selectedTier = UsagePlan.prince;
      _restoreFlow = false;
      _phase = AppleIapPhase.paying;
    });
    try {
      final days = _androidTrial.days;
      final usage = await _usageRepo.claimAndroidTrial();
      if (!mounted) return;
      final prev = _billing;
      setState(() {
        _currentPlan = UsagePlan.normalize(usage.plan);
        _ownedPlans = usage.ownedPlans;
        if (prev != null) {
          _billing = BillingProductsConfig(
            basicLifetime: prev.basicLifetime,
            basic: prev.basic,
            prince: prev.prince,
            emperor: prev.emperor,
            quotas: prev.quotas,
            wechat: prev.wechat,
            androidTrial: AndroidTrialOffer.none,
          );
        }
      });
      UsageRefresh.bump();
      AppToast.show(context, '已开通太子Pro 试用 $days 天');
      Navigator.of(context).maybePop(true);
    } on ApiException catch (e) {
      if (!mounted) return;
      AppToast.show(context, e.message);
    } catch (_) {
      if (!mounted) return;
      AppToast.show(context, '领取失败，请稍后重试');
    } finally {
      if (mounted) {
        setState(() {
          _phase = null;
          _restoreFlow = false;
        });
      }
    }
  }

  Future<void> _buyWechat(String tier) async {
    final sku = _wechatSkuForTier(tier);
    if (sku == null || _busy) return;
    setState(() {
      _selectedTier = tier;
      _restoreFlow = false;
      _phase = AppleIapPhase.paying;
    });
    Analytics.instance.iapPurchaseStart(
      productId: sku.sku,
      from: widget.from,
    );
    try {
      await _wechat.pay(
        sku: sku.sku,
        appId: _wechatCfg.appId,
        onPhase: _setPhase,
      );
      if (!mounted) return;
      UsageRefresh.bump();
      AppToast.show(context, '${_tierDisplayName(tier)} 已开通');
      Navigator.of(context).maybePop(true);
    } on ApiException catch (e) {
      if (!mounted) return;
      Analytics.instance.iapPurchaseFail(
        productId: sku.sku,
        errorCode: e.code ?? e.message,
      );
      if (e.message.contains('取消')) {
        AppToast.show(context, '已取消');
      } else {
        AppToast.show(context, e.message);
      }
    } catch (e) {
      if (!mounted) return;
      Analytics.instance.iapPurchaseFail(
        productId: sku.sku,
        errorCode: e.toString(),
      );
      AppToast.show(context, '支付失败，请稍后重试');
    } finally {
      if (mounted) {
        setState(() {
          _phase = null;
          _restoreFlow = false;
        });
      }
    }
  }

  Future<void> _restore() async {
    if (_busy) return;
    setState(() {
      _restoreFlow = true;
      _phase = AppleIapPhase.restoring;
    });
    try {
      final usage = await _iap.restore(onPhase: _setPhase);
      if (!mounted) return;
      if (usage == null || !usage.isPro) {
        AppToast.show(context, '未找到可恢复的订阅');
      } else {
        UsageRefresh.bump();
        AppToast.show(context, '已恢复 ${usage.displayPlan}');
        Navigator.of(context).maybePop(true);
      }
    } on ApiException catch (e) {
      if (!mounted) return;
      AppToast.show(context, e.message);
    } catch (_) {
      if (!mounted) return;
      AppToast.show(context, '恢复失败');
    } finally {
      if (mounted) {
        setState(() {
          _phase = null;
          _restoreFlow = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final tablet = AppOrientation.isTablet(context);
    return Scaffold(
      backgroundColor: _bg,
      appBar: AppBar(
        backgroundColor: AppColors.of(context).card,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        centerTitle: !tablet,
        leadingWidth: SettingsBackButton.leadingWidth,
        leading: const SettingsBackButton(),
        title: tablet
            ? null
            : Text(
                '订阅会员',
                style: TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w700,
                  color: _text,
                ),
              ),
      ),
      body: tablet ? _buildTabletBody() : _buildPhoneBody(),
    );
  }

  Widget _buildPhoneBody() {
    return Column(
      children: [
        Expanded(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 20),
            children: [
              const _MembershipIntro(),
              if (_isAndroid && !_wechatReady && !_androidTrialEligible) ...[
                const SizedBox(height: 12),
                const _AndroidComingSoonHint(),
              ] else if (_nextUpgradeableTier == null) ...[
                const SizedBox(height: 12),
                const _AlreadyTopPlanHint(),
              ],
              const SizedBox(height: 16),
              if ((_isIos || _wechatReady) &&
                  !_selectedOwned &&
                  !_isBasicSelected)
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: Row(
                    children: [
                      const Spacer(),
                      _BillingPeriodToggle(
                        yearly: _yearlyBilling,
                        enabled: !_busy &&
                            (!_isIos ||
                                (!_productsLoading && _error == null)),
                        onChanged: _setBillingPeriod,
                      ),
                    ],
                  ),
                ),
              _TierPlanCard(
                title: '普通会员',
                tagline: '一次买断，永久无限收藏：突破免费条数上限',
                owned: _isTierOwned(UsagePlan.basic),
                priceWidget: _cardPriceWidget(
                  UsagePlan.basic,
                  selected: _selectedTier == UsagePlan.basic,
                ),
                features: _basicFeatures(onAgentHelp: _openAgentHelp),
                selected: _selectedTier == UsagePlan.basic,
                onTap: () => _selectTier(UsagePlan.basic),
              ),
              const SizedBox(height: 10),
              _TierPlanCard(
                title: '太子Pro',
                tagline: '订阅期内无限收藏：核心为 AI Agent',
                owned: _isTierOwned(UsagePlan.prince),
                priceWidget: _cardPriceWidget(
                  UsagePlan.prince,
                  selected: _selectedTier == UsagePlan.prince,
                ),
                features: _princeFeatures(
                  _quotas,
                  onAgentHelp: _openAgentHelp,
                ),
                selected: _selectedTier == UsagePlan.prince,
                onTap: () => _selectTier(UsagePlan.prince),
              ),
              const SizedBox(height: 10),
              _TierPlanCard(
                title: '帝王Pro',
                tagline: '含太子Pro 全部能力，AI Agent 额度更大',
                owned: _isTierOwned(UsagePlan.emperor),
                priceWidget: _cardPriceWidget(
                  UsagePlan.emperor,
                  selected: _selectedTier == UsagePlan.emperor,
                ),
                features: _emperorFeatures(_quotas),
                selected: _selectedTier == UsagePlan.emperor,
                onTap: () => _selectTier(UsagePlan.emperor),
              ),
              const SizedBox(height: 8),
              Text(
                '免费上限 ${_quotas.free.itemLimit ?? 100} 条；普通买断永久不限；太子/帝王订阅期内不限；AI Agent / 转写按自然月重置',
                style: TextStyle(
                  fontSize: 12,
                  color: _muted,
                  height: 1.45,
                ),
              ),
              if (_isIos) ...[
                if (_productsLoading)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 28),
                    child: Center(
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                  )
                else if (_error != null) ...[
                  Text(
                    _error!,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 14,
                      color: _muted,
                      height: 1.4,
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextButton(
                    onPressed: _busy ? null : _load,
                    child: const Text('重试'),
                  ),
                ] else if (!_selectedOwned && !_selectedTierProductsReady) ...[
                  const SizedBox(height: 16),
                  _TierProductsSyncHint(
                    tierLabel: _tierDisplayName(_selectedTier),
                    missingIds: _missingIdsForSelectedTier(),
                    onRetry: _busy ? null : _load,
                  ),
                ],
              ] else if (!_isAndroid)
                Padding(
                  padding: EdgeInsets.symmetric(vertical: 12),
                  child: Text(
                    '请在 iPhone 上通过 App Store 订阅。',
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 14, color: _muted, height: 1.4),
                  ),
                ),
            ],
          ),
        ),
        if (_isIos)
          _BottomActionBar(
            showPurchaseActions: !_productsLoading && _error == null,
            showLegalFooter: true,
            subscribeLabel: _subscribeLabel(),
            restoreLabel: _busy && _restoreFlow ? _phaseLabel : '恢复购买',
            busy: _busy,
            restoreFlow: _restoreFlow,
            subscribeEnabled: !_selectedOwned &&
                _selected != null &&
                _selectedTierProductsReady,
            trialOffer: _selectedOwned ? null : _selectedTrial,
            selectedPrice: _selectedOwned ? null : _selected?.price,
            lifetimePurchase: _isBasicSelected,
            onSubscribe: () => _buy(),
            onRestore: _restore,
            onUserAgreement: () => _openLegal(
              title: '用户协议',
              body: LegalDocs.userAgreement,
            ),
            onPrivacy: () => _openLegal(
              title: '隐私政策',
              body: LegalDocs.privacyPolicy,
            ),
          )
        else if (_wechatReady || _androidTrialEligible)
          _BottomActionBar(
            showPurchaseActions: true,
            showRestore: false,
            showLegalFooter: true,
            subscribeLabel: _subscribeLabel(),
            restoreLabel: '',
            busy: _busy,
            restoreFlow: false,
            subscribeEnabled: !_selectedOwned &&
                (_canClaimAndroidTrial(_selectedTier) ||
                    _wechatSkuForTier(_selectedTier) != null),
            selectedPrice: _canClaimAndroidTrial(_selectedTier)
                ? null
                : _wechatSkuForTier(_selectedTier)?.displayPrice,
            lifetimePurchase: _isBasicSelected,
            manualRenewal: true,
            androidTrialClaim: _canClaimAndroidTrial(_selectedTier),
            androidTrialDays: _androidTrial.days,
            onSubscribe: () => _buy(),
            onRestore: () {},
            onUserAgreement: () => _openLegal(
              title: '用户协议',
              body: LegalDocs.userAgreement,
            ),
            onPrivacy: () => _openLegal(
              title: '隐私政策',
              body: LegalDocs.privacyPolicy,
            ),
          ),
      ],
    );
  }

  /// iPad：英雄条 + 三档横排铺满剩余高度，每卡自带 CTA；底栏仅恢复/协议。
  Widget _buildTabletBody() {
    final freeLimit = _quotas.free.itemLimit ?? 100;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(40, 16, 40, 0),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _TabletMembershipHero(
                  freeItemLimit: freeLimit,
                  showBillingToggle: (_isIos || _wechatReady) &&
                      _nextUpgradeableTier != null,
                  yearly: _yearlyBilling,
                  billingEnabled: !_busy &&
                      (!_isIos || (!_productsLoading && _error == null)),
                  onBillingChanged: _setBillingPeriod,
                ),
                if (_isAndroid && !_wechatReady && !_androidTrialEligible) ...[
                  const SizedBox(height: 12),
                  const _AndroidComingSoonHint(),
                ] else if (_nextUpgradeableTier == null) ...[
                  const SizedBox(height: 12),
                  const _AlreadyTopPlanHint(),
                ],
                if (_isIos && _error != null) ...[
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          _error!,
                          style: TextStyle(
                            fontSize: 13,
                            color: _muted,
                            height: 1.4,
                          ),
                        ),
                      ),
                      TextButton(
                        onPressed: _busy ? null : _load,
                        child: const Text('重试'),
                      ),
                    ],
                  ),
                ],
                const SizedBox(height: 16),
                Expanded(
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Expanded(
                        child: _TabletPlanCard(
                          title: '普通会员',
                          tagline: '一次买断，永久无限收藏：突破免费条数上限',
                          owned: _isTierOwned(UsagePlan.basic),
                          featured: false,
                          selected: _selectedTier == UsagePlan.basic,
                          priceWidget: _cardPriceWidget(
                            UsagePlan.basic,
                            selected: _selectedTier == UsagePlan.basic,
                          ),
                          features: _basicFeatures(onAgentHelp: _openAgentHelp),
                          ctaLabel: _subscribeLabelForTier(UsagePlan.basic),
                          ctaEnabled: _ctaEnabledForTier(UsagePlan.basic),
                          ctaBusy: _busy &&
                              !_restoreFlow &&
                              _selectedTier == UsagePlan.basic,
                          onSelect: () => _selectTier(UsagePlan.basic),
                          onSubscribe: () => _buy(UsagePlan.basic),
                        ),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: _TabletPlanCard(
                          title: '太子Pro',
                          tagline: '订阅期内无限收藏：核心为 AI Agent',
                          badge: '推荐',
                          owned: _isTierOwned(UsagePlan.prince),
                          featured: true,
                          selected: _selectedTier == UsagePlan.prince,
                          priceWidget: _cardPriceWidget(
                            UsagePlan.prince,
                            selected: _selectedTier == UsagePlan.prince,
                          ),
                          features: _princeFeatures(
                            _quotas,
                            onAgentHelp: _openAgentHelp,
                          ),
                          ctaLabel: _subscribeLabelForTier(UsagePlan.prince),
                          ctaEnabled: _ctaEnabledForTier(UsagePlan.prince),
                          ctaBusy: _busy &&
                              !_restoreFlow &&
                              _selectedTier == UsagePlan.prince,
                          onSelect: () => _selectTier(UsagePlan.prince),
                          onSubscribe: () => _buy(UsagePlan.prince),
                        ),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: _TabletPlanCard(
                          title: '帝王Pro',
                          tagline: '含太子Pro 全部能力，AI Agent 额度更大',
                          owned: _isTierOwned(UsagePlan.emperor),
                          featured: false,
                          selected: _selectedTier == UsagePlan.emperor,
                          priceWidget: _cardPriceWidget(
                            UsagePlan.emperor,
                            selected: _selectedTier == UsagePlan.emperor,
                          ),
                          features: _emperorFeatures(_quotas),
                          ctaLabel: _subscribeLabelForTier(UsagePlan.emperor),
                          ctaEnabled: _ctaEnabledForTier(UsagePlan.emperor),
                          ctaBusy: _busy &&
                              !_restoreFlow &&
                              _selectedTier == UsagePlan.emperor,
                          onSelect: () => _selectTier(UsagePlan.emperor),
                          onSubscribe: () => _buy(UsagePlan.emperor),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
        _TabletProFooter(
          restoreLabel: _busy && _restoreFlow ? _phaseLabel : '恢复购买',
          restoreEnabled: _isIos && !_busy,
          onRestore: _isIos ? _restore : null,
          onUserAgreement: () => _openLegal(
            title: '用户协议',
            body: LegalDocs.userAgreement,
          ),
          onPrivacy: () => _openLegal(
            title: '隐私政策',
            body: LegalDocs.privacyPolicy,
          ),
        ),
      ],
    );
  }

  void _selectTier(String tier) {
    setState(() => _selectedTier = tier);
  }

  static const _agentCapabilities = [
    '意图检索',
    '深度研读',
    '推荐标签',
    '视频转写',
    '图文重构',
  ];

  void _openAgentHelp() {
    openSettingsPage<void>(context, const AiAgentHelpPage());
  }

  List<_PlanFeature> _basicFeatures({VoidCallback? onAgentHelp}) {
    return [
      const _PlanFeature('一次买断，永久收藏不限条数', included: true),
      const _PlanFeature('永久解析', included: true),
      _PlanFeature(
        'AI Agent',
        included: false,
        children: _agentCapabilities,
        childrenNote: '之后还会陆续增加更多能力',
        onTap: onAgentHelp,
      ),
    ];
  }

  List<_PlanFeature> _princeFeatures(
    PlanQuotasTable quotas, {
    VoidCallback? onAgentHelp,
  }) {
    return [
      const _PlanFeature('订阅期内收藏不限条数', included: true),
      _PlanFeature(
        'AI Agent',
        included: true,
        children: _agentCapabilities,
        childrenNote: '之后还会陆续增加更多能力',
        onTap: onAgentHelp,
      ),
      _PlanFeature(
        'AI Agent 额度 ${formatAiCredits(quotas.prince.aiTokens)} 积分 / 月',
        included: true,
        isQuota: true,
      ),
      _PlanFeature(
        '转写 ${quotas.prince.transcriptMinutes} 分钟 / 月',
        included: true,
        isQuota: true,
      ),
    ];
  }

  List<_PlanFeature> _emperorFeatures(PlanQuotasTable quotas) {
    return [
      const _PlanFeature('含太子Pro全部能力', included: true),
      _PlanFeature(
        'AI Agent 额度 ${formatAiCredits(quotas.emperor.aiTokens)} 积分 / 月',
        included: true,
        isQuota: true,
      ),
      _PlanFeature(
        '转写 ${quotas.emperor.transcriptMinutes} 分钟 / 月',
        included: true,
        isQuota: true,
      ),
    ];
  }

  void _openLegal({required String title, required String body}) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => SimpleDocPage(title: title, body: body),
      ),
    );
  }
}

class _BillingPeriodToggle extends StatelessWidget {
  const _BillingPeriodToggle({
    required this.yearly,
    required this.enabled,
    required this.onChanged,
    this.onDark = false,
  });

  final bool yearly;
  final bool enabled;
  final ValueChanged<bool> onChanged;
  final bool onDark;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        color: onDark
            ? Colors.white.withValues(alpha: 0.10)
            : AppColors.of(context).card,
        borderRadius: BorderRadius.circular(onDark ? 12 : 10),
        border: Border.all(
          color: onDark
              ? Colors.white.withValues(alpha: 0.16)
              : AppColors.of(context).skeleton,
        ),
      ),
      child: Padding(
        padding: EdgeInsets.all(onDark ? 4 : 3),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            _BillingPeriodChip(
              label: '月付',
              selected: !yearly,
              enabled: enabled,
              onDark: onDark,
              onTap: () => onChanged(false),
            ),
            _BillingPeriodChip(
              label: '年付',
              selected: yearly,
              enabled: enabled,
              onDark: onDark,
              onTap: () => onChanged(true),
            ),
          ],
        ),
      ),
    );
  }
}

class _BillingPeriodChip extends StatelessWidget {
  const _BillingPeriodChip({
    required this.label,
    required this.selected,
    required this.enabled,
    required this.onTap,
    this.onDark = false,
  });

  final String label;
  final bool selected;
  final bool enabled;
  final VoidCallback onTap;
  final bool onDark;

  @override
  Widget build(BuildContext context) {
    final Color bg;
    final Color fg;
    if (onDark) {
      bg = selected ? Colors.white : Colors.transparent;
      fg = selected
          ? AppColors.of(context).blue
          : Colors.white.withValues(alpha: 0.75);
    } else {
      bg = selected ? AppColors.of(context).blueSoft : Colors.transparent;
      fg = selected
          ? AppColors.of(context).blue
          : AppColors.of(context).muted;
    }
    return Material(
      color: bg,
      borderRadius: BorderRadius.circular(onDark ? 9 : 8),
      child: InkWell(
        onTap: enabled ? onTap : null,
        borderRadius: BorderRadius.circular(onDark ? 9 : 8),
        child: Padding(
          padding: EdgeInsets.symmetric(
            horizontal: onDark ? 16 : 14,
            vertical: onDark ? 9 : 7,
          ),
          child: Text(
            label,
            style: TextStyle(
              fontSize: onDark ? 14 : 13,
              fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
              color: fg,
            ),
          ),
        ),
      ),
    );
  }
}

class _TierProductsSyncHint extends StatelessWidget {
  const _TierProductsSyncHint({
    required this.tierLabel,
    required this.missingIds,
    this.onRetry,
  });

  final String tierLabel;
  final List<String> missingIds;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    final ids = missingIds.isEmpty ? '（商品 id 未配置）' : missingIds.join('\n');
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
      decoration: BoxDecoration(
        color: AppColors.of(context).inputBg,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.of(context).line),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '$tierLabel 商品尚未从 App Store 同步',
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w600,
              color: AppColors.of(context).text,
              height: 1.4,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            'ASC 新建商品后，沙盒通常需数小时才能查到。'
            '请确认商品已「准备提交」、id 与后端一致，稍后点重试；'
            '太子Pro档不受影响，可先订阅太子Pro。',
            style: TextStyle(fontSize: 13, color: AppColors.of(context).muted, height: 1.45),
          ),
          if (missingIds.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(
              ids,
              style: TextStyle(
                fontSize: 11,
                color: AppColors.of(context).muted,
                height: 1.35,
                fontFamily: 'Menlo',
              ),
            ),
          ],
          if (onRetry != null) ...[
            const SizedBox(height: 10),
            TextButton(
              onPressed: onRetry,
              style: TextButton.styleFrom(
                foregroundColor: AppColors.of(context).blue,
                padding: EdgeInsets.zero,
                minimumSize: Size.zero,
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              child: const Text('重新拉取商品'),
            ),
          ],
        ],
      ),
    );
  }
}

class _AlreadyTopPlanHint extends StatelessWidget {
  const _AlreadyTopPlanHint();

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: AppColors.of(context).blueSoft,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.of(context).blueSoft),
      ),
      child: Text(
        '你已开通最高档帝王Pro，下方可查看各档权益；管理续订请前往系统设置。',
        style: TextStyle(
          fontSize: 13,
          color: AppColors.of(context).blue,
          height: 1.45,
          fontWeight: FontWeight.w500,
        ),
      ),
    );
  }
}

/// Android 暂未开通应用内订阅
class _AndroidComingSoonHint extends StatelessWidget {
  const _AndroidComingSoonHint();

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(14, 14, 14, 14),
      decoration: BoxDecoration(
        color: AppColors.of(context).inputBg,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.of(context).hairline),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Android 订阅即将开放',
            style: TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w700,
              color: AppColors.of(context).text,
              height: 1.35,
            ),
          ),
          SizedBox(height: 6),
          Text(
            '会员方案可先在此了解；购买与续费将在后续版本开通，敬请期待。',
            style: TextStyle(
              fontSize: 13,
              color: AppColors.of(context).muted,
              height: 1.45,
            ),
          ),
        ],
      ),
    );
  }
}

class _MembershipIntro extends StatelessWidget {
  const _MembershipIntro();

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(16),
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.fromLTRB(20, 20, 20, 20),
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment(-0.85, -0.4),
            end: Alignment(0.9, 1.0),
            colors: [
              Color(0xFF12151A),
              Color(0xFF1C2A48),
              Color(0xFF243B6E),
            ],
            stops: [0.0, 0.55, 1.0],
          ),
        ),
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            Positioned(
              right: -20,
              top: -28,
              child: Container(
                width: 120,
                height: 90,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: AppColors.of(context).blue.withValues(alpha: 0.22),
                ),
              ),
            ),
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '订阅会员',
                  style: TextStyle(
                    fontSize: 26,
                    fontWeight: FontWeight.w700,
                    color: AppColors.of(context).inputBg,
                    height: 1.2,
                  ),
                ),
                SizedBox(height: 8),
                Text(
                  '选一个适合你的档位，\n已生成的内容始终可查看。',
                  style: TextStyle(
                    fontSize: 14,
                    color: Color(0xC7FFFFFF),
                    height: 1.5,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// iPad 横屏英雄条：左文案、右月/年切换
class _TabletMembershipHero extends StatelessWidget {
  const _TabletMembershipHero({
    required this.freeItemLimit,
    required this.showBillingToggle,
    required this.yearly,
    required this.billingEnabled,
    required this.onBillingChanged,
  });

  final int freeItemLimit;
  final bool showBillingToggle;
  final bool yearly;
  final bool billingEnabled;
  final ValueChanged<bool> onBillingChanged;

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(16),
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.fromLTRB(28, 22, 24, 22),
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment(-0.85, -0.4),
            end: Alignment(0.9, 1.0),
            colors: [
              Color(0xFF12151A),
              Color(0xFF1C2A48),
              Color(0xFF243B6E),
            ],
            stops: [0.0, 0.55, 1.0],
          ),
        ),
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            Positioned(
              right: -20,
              top: -36,
              child: Container(
                width: 160,
                height: 120,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: AppColors.of(context).blue.withValues(alpha: 0.22),
                ),
              ),
            ),
            Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '订阅会员',
                        style: TextStyle(
                          fontSize: 28,
                          fontWeight: FontWeight.w700,
                          color: AppColors.of(context).inputBg,
                          height: 1.2,
                        ),
                      ),
                      const SizedBox(height: 8),
                      const Text(
                        '选一个适合你的档位，\n已生成的内容始终可查看。',
                        style: TextStyle(
                          fontSize: 15,
                          color: Color(0xC7FFFFFF),
                          height: 1.45,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        '免费上限 $freeItemLimit 条 · 普通买断永久不限 · 订阅档期内不限',
                        style: TextStyle(
                          fontSize: 12,
                          color: Colors.white.withValues(alpha: 0.45),
                          height: 1.35,
                        ),
                      ),
                    ],
                  ),
                ),
                if (showBillingToggle) ...[
                  const SizedBox(width: 24),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      _BillingPeriodToggle(
                        yearly: yearly,
                        enabled: billingEnabled,
                        onChanged: onBillingChanged,
                        onDark: true,
                      ),
                      const SizedBox(height: 8),
                      Text(
                        '年付可省约 2 个月',
                        style: TextStyle(
                          fontSize: 12,
                          color: Colors.white.withValues(alpha: 0.55),
                        ),
                      ),
                    ],
                  ),
                ],
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// iPad 方案卡：等高铺满，底部 CTA
class _TabletPlanCard extends StatelessWidget {
  const _TabletPlanCard({
    required this.title,
    required this.tagline,
    required this.features,
    required this.selected,
    required this.featured,
    required this.owned,
    required this.ctaLabel,
    required this.ctaEnabled,
    required this.ctaBusy,
    required this.onSelect,
    required this.onSubscribe,
    this.badge,
    this.priceWidget,
  });

  final String title;
  final String tagline;
  final String? badge;
  final List<_PlanFeature> features;
  final bool selected;
  final bool featured;
  final bool owned;
  final Widget? priceWidget;
  final String ctaLabel;
  final bool ctaEnabled;
  final bool ctaBusy;
  final VoidCallback onSelect;
  final VoidCallback onSubscribe;

  @override
  Widget build(BuildContext context) {
    final borderColor = selected || featured
        ? AppColors.of(context).blue
        : AppColors.of(context).skeleton;
    return Opacity(
      opacity: owned && !selected ? 0.78 : 1,
      child: Material(
        color: AppColors.of(context).card,
        borderRadius: BorderRadius.circular(16),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onSelect,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 180),
            padding: const EdgeInsets.fromLTRB(20, 22, 20, 20),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(16),
              border: Border.all(
                color: borderColor,
                width: selected || featured ? 2 : 1,
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        title,
                        style: TextStyle(
                          fontSize: 20,
                          fontWeight: FontWeight.w700,
                          color: AppColors.of(context).text,
                          height: 1.2,
                        ),
                      ),
                    ),
                    if (badge != null) ...[
                      const SizedBox(width: 8),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 3,
                        ),
                        decoration: BoxDecoration(
                          color: AppColors.of(context).blue,
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Text(
                          badge!,
                          style: const TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                            color: Colors.white,
                          ),
                        ),
                      ),
                    ],
                    if (owned) ...[
                      const SizedBox(width: 8),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 3,
                        ),
                        decoration: BoxDecoration(
                          color: AppColors.of(context).inputBg,
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Text(
                          '已开通',
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                            color: AppColors.of(context).muted,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: 8),
                Text(
                  tagline,
                  style: TextStyle(
                    fontSize: 13,
                    color: AppColors.of(context).muted,
                    height: 1.4,
                  ),
                ),
                if (priceWidget != null) ...[
                  const SizedBox(height: 8),
                  priceWidget!,
                ],
                const SizedBox(height: 18),
                ...features.map(
                  (f) => Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: _FeatureLine(feature: f),
                  ),
                ),
                const Spacer(),
                _TabletCardCta(
                  label: ctaLabel,
                  primary: featured,
                  enabled: ctaEnabled,
                  busy: ctaBusy,
                  onPressed: onSubscribe,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _TabletCardCta extends StatelessWidget {
  const _TabletCardCta({
    required this.label,
    required this.primary,
    required this.enabled,
    required this.busy,
    required this.onPressed,
  });

  final String label;
  final bool primary;
  final bool enabled;
  final bool busy;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final canTap = enabled && !busy;
    if (primary) {
      return SizedBox(
        width: double.infinity,
        height: 48,
        child: FilledButton(
          onPressed: canTap ? onPressed : null,
          style: FilledButton.styleFrom(
            backgroundColor: AppColors.of(context).blue,
            foregroundColor: Colors.white,
            disabledBackgroundColor: busy
                ? AppColors.of(context).blue
                : AppColors.of(context).blue.withValues(alpha: 0.45),
            disabledForegroundColor: Colors.white,
            elevation: 0,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
            ),
          ),
          child: busy
              ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: Colors.white,
                  ),
                )
              : Text(
                  label,
                  style: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                  ),
                ),
        ),
      );
    }
    return SizedBox(
      width: double.infinity,
      height: 48,
      child: OutlinedButton(
        onPressed: canTap ? onPressed : null,
        style: OutlinedButton.styleFrom(
          foregroundColor: AppColors.of(context).blue,
          backgroundColor: AppColors.of(context).blueSoft,
          disabledForegroundColor:
              AppColors.of(context).blue.withValues(alpha: 0.45),
          side: BorderSide(
            color: AppColors.of(context).blue.withValues(alpha: 0.25),
          ),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
        ),
        child: busy
            ? SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: AppColors.of(context).blue,
                ),
              )
            : Text(
                label,
                style: const TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                ),
              ),
      ),
    );
  }
}

class _TabletProFooter extends StatelessWidget {
  const _TabletProFooter({
    required this.restoreLabel,
    required this.restoreEnabled,
    required this.onUserAgreement,
    required this.onPrivacy,
    this.onRestore,
  });

  final String restoreLabel;
  final bool restoreEnabled;
  final VoidCallback? onRestore;
  final VoidCallback onUserAgreement;
  final VoidCallback onPrivacy;

  @override
  Widget build(BuildContext context) {
    final bottom = MediaQuery.paddingOf(context).bottom;
    return Padding(
      padding: EdgeInsets.fromLTRB(40, 12, 40, 16 + bottom),
      child: Row(
        children: [
          if (onRestore != null)
            TextButton(
              onPressed: restoreEnabled ? onRestore : null,
              style: TextButton.styleFrom(
                foregroundColor: AppColors.of(context).blue,
                padding: EdgeInsets.zero,
                minimumSize: Size.zero,
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              child: Text(
                restoreLabel,
                style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                ),
              ),
            )
          else
            const SizedBox.shrink(),
          const Spacer(),
          Text.rich(
            TextSpan(
              style: TextStyle(
                fontSize: 12,
                color: AppColors.of(context).muted,
              ),
              children: [
                WidgetSpan(
                  alignment: PlaceholderAlignment.baseline,
                  baseline: TextBaseline.alphabetic,
                  child: GestureDetector(
                    onTap: onUserAgreement,
                    child: Text(
                      '用户协议',
                      style: TextStyle(
                        fontSize: 12,
                        color: AppColors.of(context).muted,
                      ),
                    ),
                  ),
                ),
                const TextSpan(text: ' · '),
                WidgetSpan(
                  alignment: PlaceholderAlignment.baseline,
                  baseline: TextBaseline.alphabetic,
                  child: GestureDetector(
                    onTap: onPrivacy,
                    child: Text(
                      '隐私政策',
                      style: TextStyle(
                        fontSize: 12,
                        color: AppColors.of(context).muted,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _PlanFeature {
  const _PlanFeature(
    this.label, {
    required this.included,
    this.isQuota = false,
    this.children = const [],
    this.childrenNote,
    this.onTap,
  });

  final String label;
  final bool included;
  final bool isQuota;
  final List<String> children;
  /// 二级能力列表下方说明（非能力项）
  final String? childrenNote;
  final VoidCallback? onTap;
}

/// 年付价签：删除线原价 + 醒目「立省」胶囊
class _YearlySaveBadge extends StatelessWidget {
  const _YearlySaveBadge({
    required this.struckPrice,
    required this.saveAmount,
    required this.emphasized,
  });

  final String struckPrice;
  final String saveAmount;
  final bool emphasized;


  @override
  Widget build(BuildContext context) {
    return Wrap(
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 10,
      runSpacing: 8,
      children: [
        Text(
          struckPrice,
          style: TextStyle(
            fontSize: 15,
            fontWeight: FontWeight.w600,
            color: AppColors.of(context).muted.withValues(alpha: 0.85),
            decoration: TextDecoration.lineThrough,
            decorationColor: AppColors.of(context).muted,
            decorationThickness: 1.6,
            height: 1.2,
          ),
        ),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
          decoration: BoxDecoration(
            color: emphasized ? AppColors.of(context).danger : AppColors.of(context).dangerSoft,
            borderRadius: BorderRadius.circular(999),
            boxShadow: emphasized
                ? [
                    BoxShadow(
                      color: AppColors.of(context).danger.withValues(alpha: 0.28),
                      blurRadius: 10,
                      offset: const Offset(0, 3),
                    ),
                  ]
                : null,
          ),
          child: Text(
            '立省 $saveAmount',
            style: TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w800,
              letterSpacing: 0.2,
              color: emphasized ? Colors.white : AppColors.of(context).danger,
              height: 1.15,
            ),
          ),
        ),
      ],
    );
  }
}

class _TierPlanCard extends StatelessWidget {
  const _TierPlanCard({
    required this.title,
    required this.tagline,
    required this.features,
    required this.selected,
    required this.onTap,
    this.owned = false,
    this.priceWidget,
  });

  final String title;
  final String tagline;
  final List<_PlanFeature> features;
  final bool selected;
  final bool owned;
  final VoidCallback onTap;
  final Widget? priceWidget;

  @override
  Widget build(BuildContext context) {
    final titleColor = selected
        ? AppColors.of(context).blue
        : owned
            ? AppColors.of(context).muted
            : AppColors.of(context).text;
    return Opacity(
      opacity: owned && !selected ? 0.72 : 1,
      child: Material(
        color: selected
            ? AppColors.of(context).blueSoft
            : AppColors.of(context).card,
        borderRadius: BorderRadius.circular(16),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 180),
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 14),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(16),
              border: Border.all(
                color: selected
                    ? AppColors.of(context).blue
                    : AppColors.of(context).skeleton,
                width: selected ? 2 : 1,
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Flexible(
                                child: Text(
                                  title,
                                  style: TextStyle(
                                    fontSize: 20,
                                    fontWeight: FontWeight.w700,
                                    color: titleColor,
                                    height: 1.2,
                                  ),
                                ),
                              ),
                              if (owned) ...[
                                const SizedBox(width: 8),
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 8,
                                    vertical: 3,
                                  ),
                                  decoration: BoxDecoration(
                                    color: selected
                                        ? AppColors.of(context).blue
                                            .withValues(alpha: 0.12)
                                        : AppColors.of(context).inputBg,
                                    borderRadius: BorderRadius.circular(6),
                                  ),
                                  child: Text(
                                    '已开通',
                                    style: TextStyle(
                                      fontSize: 11,
                                      fontWeight: FontWeight.w600,
                                      color: selected
                                          ? AppColors.of(context).blue
                                          : AppColors.of(context).muted,
                                    ),
                                  ),
                                ),
                              ],
                            ],
                          ),
                          const SizedBox(height: 4),
                          Text(
                            tagline,
                            style: TextStyle(
                              fontSize: 13,
                              color: AppColors.of(context).muted,
                              height: 1.4,
                            ),
                          ),
                          if (priceWidget != null) ...[
                            const SizedBox(height: 10),
                            priceWidget!,
                          ],
                        ],
                      ),
                    ),
                    _TierRadioMark(selected: selected),
                  ],
                ),
                const SizedBox(height: 14),
                ...features.map(
                  (f) => Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: _FeatureLine(feature: f),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _FeatureLine extends StatelessWidget {
  const _FeatureLine({required this.feature});

  final _PlanFeature feature;

  @override
  Widget build(BuildContext context) {
    final included = feature.included;
    final icon = included
        ? Icons.check_rounded
        : Icons.remove_rounded;
    final color = included
        ? (feature.isQuota
            ? AppColors.of(context).blue
            : AppColors.of(context).text)
        : AppColors.of(context).muted.withValues(alpha: 0.55);
    final childColor = included
        ? AppColors.of(context).muted
        : AppColors.of(context).muted.withValues(alpha: 0.5);
    final labelStyle = TextStyle(
      fontSize: feature.isQuota ? 13 : 14,
      fontWeight: feature.isQuota ? FontWeight.w500 : FontWeight.w400,
      color: color,
      height: 1.35,
      decoration: feature.onTap != null ? TextDecoration.underline : null,
      decorationColor: color.withValues(alpha: 0.45),
    );
    final label = feature.onTap == null
        ? Text(feature.label, style: labelStyle)
        : GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: feature.onTap,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Flexible(child: Text(feature.label, style: labelStyle)),
                const SizedBox(width: 2),
                Icon(
                  Icons.chevron_right_rounded,
                  size: 18,
                  color: color.withValues(alpha: 0.7),
                ),
              ],
            ),
          );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(icon, size: 18, color: color),
            const SizedBox(width: 8),
            Expanded(child: label),
          ],
        ),
        if (feature.children.isNotEmpty) ...[
          const SizedBox(height: 6),
          ...feature.children.map(
            (child) => Padding(
              padding: const EdgeInsets.only(left: 26, bottom: 4),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(top: 7),
                    child: Container(
                      width: 4,
                      height: 4,
                      decoration: BoxDecoration(
                        color: childColor,
                        shape: BoxShape.circle,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      child,
                      style: TextStyle(
                        fontSize: 13,
                        color: childColor,
                        height: 1.35,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          if (feature.childrenNote != null &&
              feature.childrenNote!.trim().isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(left: 26, top: 2),
              child: Text(
                feature.childrenNote!,
                style: TextStyle(
                  fontSize: 12,
                  color: childColor.withValues(alpha: included ? 0.85 : 0.75),
                  height: 1.35,
                ),
              ),
            ),
        ],
      ],
    );
  }
}

class _TierRadioMark extends StatelessWidget {
  const _TierRadioMark({required this.selected});

  final bool selected;

  @override
  Widget build(BuildContext context) {
    const size = 22.0;
    if (!selected) {
      return Container(
        width: size,
        height: size,
        margin: const EdgeInsets.only(top: 2),
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          border: Border.all(color: AppColors.of(context).iconMuted, width: 1.5),
        ),
      );
    }
    return Container(
      width: size,
      height: size,
      margin: const EdgeInsets.only(top: 2),
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: AppColors.of(context).blue,
      ),
      child: const Icon(Icons.check_rounded, size: 14, color: Colors.white),
    );
  }
}

class _SubscribeButton extends StatelessWidget {
  const _SubscribeButton({
    required this.label,
    required this.enabled,
    required this.busy,
    required this.onPressed,
  });

  final String label;
  final bool enabled;
  final bool busy;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final canTap = enabled && !busy;
    return SizedBox(
      width: double.infinity,
      height: 50,
      child: DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(12),
          boxShadow: (canTap || busy)
              ? [
                  BoxShadow(
                    color: AppColors.of(context).blue.withValues(alpha: 0.22),
                    blurRadius: 16,
                    offset: const Offset(0, 6),
                  ),
                ]
              : null,
        ),
        child: FilledButton(
          onPressed: canTap ? onPressed : null,
          style: FilledButton.styleFrom(
            backgroundColor: AppColors.of(context).blue,
            foregroundColor: Colors.white,
            disabledBackgroundColor: busy
                ? AppColors.of(context).blue
                : AppColors.of(context).blue.withValues(alpha: 0.5),
            disabledForegroundColor: Colors.white,
            elevation: 0,
            shadowColor: Colors.transparent,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
            ),
          ),
          child: busy
              ? Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: Colors.white,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Text(
                      label,
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                )
              : Text(
                  label,
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                  ),
                ),
        ),
      ),
    );
  }
}

class _BottomActionBar extends StatelessWidget {
  const _BottomActionBar({
    required this.showPurchaseActions,
    required this.subscribeLabel,
    required this.restoreLabel,
    required this.busy,
    required this.restoreFlow,
    required this.subscribeEnabled,
    required this.onSubscribe,
    required this.onRestore,
    required this.onUserAgreement,
    required this.onPrivacy,
    this.showLegalFooter = true,
    this.showRestore = true,
    this.trialOffer,
    this.selectedPrice,
    this.lifetimePurchase = false,
    this.manualRenewal = false,
    this.androidTrialClaim = false,
    this.androidTrialDays = 7,
  });

  final bool showPurchaseActions;
  final bool showLegalFooter;
  final bool showRestore;
  final String subscribeLabel;
  final String restoreLabel;
  final bool busy;
  final bool restoreFlow;
  final bool subscribeEnabled;
  final VoidCallback onSubscribe;
  final VoidCallback onRestore;
  final VoidCallback onUserAgreement;
  final VoidCallback onPrivacy;
  final AppleFreeTrialOffer? trialOffer;
  final String? selectedPrice;
  final bool lifetimePurchase;
  final bool manualRenewal;
  final bool androidTrialClaim;
  final int androidTrialDays;

  @override
  Widget build(BuildContext context) {
    if (!showPurchaseActions && !showLegalFooter) {
      return const SizedBox.shrink();
    }
    return Material(
      color: AppColors.of(context).card,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: AppColors.of(context).card,
          border: Border(top: BorderSide(color: AppColors.of(context).skeleton)),
        ),
        child: SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 10),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (showPurchaseActions) ...[
                  _SubscribeButton(
                    label: subscribeLabel,
                    busy: busy && !restoreFlow,
                    enabled: subscribeEnabled,
                    onPressed: onSubscribe,
                  ),
                  if (showRestore) ...[
                    const SizedBox(height: 4),
                    TextButton(
                      onPressed: busy ? null : onRestore,
                      style: TextButton.styleFrom(
                        foregroundColor: AppColors.of(context).muted,
                        minimumSize: const Size(0, 36),
                      ),
                      child: Text(
                        restoreLabel,
                        style: const TextStyle(fontSize: 14),
                      ),
                    ),
                  ],
                  const SizedBox(height: 4),
                ],
                if (showLegalFooter)
                  _SubscriptionLegalFooter(
                    onUserAgreement: onUserAgreement,
                    onPrivacy: onPrivacy,
                    trialOffer: trialOffer,
                    selectedPrice: selectedPrice,
                    lifetimePurchase: lifetimePurchase,
                    manualRenewal: manualRenewal,
                    androidTrialClaim: androidTrialClaim,
                    androidTrialDays: androidTrialDays,
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _SubscriptionLegalFooter extends StatelessWidget {
  const _SubscriptionLegalFooter({
    required this.onUserAgreement,
    required this.onPrivacy,
    this.trialOffer,
    this.selectedPrice,
    this.lifetimePurchase = false,
    this.manualRenewal = false,
    this.androidTrialClaim = false,
    this.androidTrialDays = 7,
  });

  final VoidCallback onUserAgreement;
  final VoidCallback onPrivacy;
  final AppleFreeTrialOffer? trialOffer;
  final String? selectedPrice;
  final bool lifetimePurchase;
  final bool manualRenewal;
  final bool androidTrialClaim;
  final int androidTrialDays;

  @override
  Widget build(BuildContext context) {
    final style = TextStyle(fontSize: 12, color: AppColors.of(context).muted, height: 1.55);
    final linkStyle = TextStyle(
      fontSize: 12,
      color: AppColors.of(context).blue,
      height: 1.55,
    );
    final trial = trialOffer;
    final price = selectedPrice;
    final trialLead = !lifetimePurchase &&
            !manualRenewal &&
            trial != null &&
            price != null
        ? '符合条件的用户可免费试用 ${trial.days} 天，试用结束后将按 $price/月自动扣费并续订。'
        : '';
    final String lead;
    final String trail;
    if (lifetimePurchase) {
      lead = '普通会员为一次买断、永久开通，不自动续费。购买即表示你接受我们的';
      trail = manualRenewal
          ? '。'
          : '。如果已购买但未生效，请恢复购买。';
    } else if (androidTrialClaim) {
      lead =
          '符合条件可免费试用 $androidTrialDays 天太子Pro（试用额度约为正式月的四分之一），到期后不会自动扣款；之后可通过微信付费开通。领取即表示你接受我们的';
      trail = '。';
    } else if (manualRenewal) {
      lead =
          '本页支付通过微信完成；太子Pro / 帝王Pro 为按期开通，到期后需手动续费，不会自动扣款。支付即表示你接受我们的';
      trail = '。';
    } else {
      lead =
          '订阅会自动续费，除非您在当前订阅结束前 24 小时以上取消自动续订。订阅高级会员即表示你接受我们的';
      trail = '。如果您已经订阅过但未生效，请恢复购买。';
    }
    return Text.rich(
      TextSpan(
        style: style,
        children: [
          if (trialLead.isNotEmpty) TextSpan(text: trialLead),
          TextSpan(text: lead),
          WidgetSpan(
            alignment: PlaceholderAlignment.baseline,
            baseline: TextBaseline.alphabetic,
            child: GestureDetector(
              onTap: onPrivacy,
              child: Text('隐私政策', style: linkStyle),
            ),
          ),
          const TextSpan(text: '和'),
          WidgetSpan(
            alignment: PlaceholderAlignment.baseline,
            baseline: TextBaseline.alphabetic,
            child: GestureDetector(
              onTap: onUserAgreement,
              child: Text('用户条款', style: linkStyle),
            ),
          ),
          TextSpan(text: trail),
        ],
      ),
      textAlign: TextAlign.center,
    );
  }
}
