import 'package:flutter/material.dart';
import 'package:super_collection/core/analytics/screen_dwell_tracker.dart';
import 'package:super_collection/features/auth/auth_repository.dart';
import 'package:super_collection/features/settings/account_security_page.dart';
import 'package:super_collection/features/settings/settings_modal.dart';
import 'package:super_collection/features/settings/trial_expiry_banner.dart';
import 'package:super_collection/features/settings/upgrade_pro_page.dart';
import 'package:super_collection/features/settings/usage_events_page.dart';
import 'package:super_collection/features/settings/usage_repository.dart';
import 'package:super_collection/core/ui/app_colors.dart';

/// 账户详情：手机号、收藏容量、本月 AI / 转写用量。
class AccountPage extends StatefulWidget {
  const AccountPage({super.key});

  @override
  State<AccountPage> createState() => _AccountPageState();
}

class _AccountPageState extends State<AccountPage> with ScreenDwellMixin {
  Color get _bg => AppColors.of(context).bg;
  Color get _text => AppColors.of(context).text;
  Color get _muted => AppColors.of(context).muted;
  Color get _blue => AppColors.of(context).blue;

  final _auth = AuthRepository();

  AuthSession? _session;
  UsageSummary? _usage;
  TrialReminder? _trialReminder;
  bool _loading = true;

  @override
  String get dwellScreen => AnalyticsScreens.account;

  @override
  void initState() {
    super.initState();
    UsageRefresh.version.addListener(_onUsageRefresh);
    final cached = UsageRefresh.snapshot;
    if (cached != null) {
      _usage = cached;
      _loading = false;
    }
    _load();
  }

  @override
  void dispose() {
    UsageRefresh.version.removeListener(_onUsageRefresh);
    super.dispose();
  }

  void _onUsageRefresh() => _load();

  Future<void> _load() async {
    final session = await _auth.readSession();
    UsageSummary? usage;
    TrialReminder? trial;
    try {
      usage = await UsageRefresh.ensure();
      final rem = usage.trialReminder;
      if (rem != null &&
          !(await TrialExpiryBanner.isDismissed(rem.endsAt))) {
        trial = rem;
      }
    } catch (_) {
      usage = null;
      trial = null;
    }
    if (!mounted) return;
    setState(() {
      _session = session;
      _usage = usage;
      _trialReminder = trial;
      _loading = false;
    });
  }

  String _maskedPhone(String? phone) {
    if (phone == null || phone.isEmpty) return '—';
    final digits = phone.split('').where((c) {
      final code = c.codeUnitAt(0);
      return code >= 48 && code <= 57;
    }).join();
    if (digits.length >= 7) {
      return '${digits.substring(0, 3)}****${digits.substring(digits.length - 4)}';
    }
    return phone;
  }

  String _fmtMinutes(double m) {
    if (m == m.roundToDouble()) return m.toInt().toString();
    return m.toStringAsFixed(1);
  }

  String _planLabel(UsageSummary? usage) {
    if (usage == null) return '—';
    return usage.displayPlan;
  }

  String? _planExpiresLabel(UsageSummary? usage) {
    final raw = usage?.planExpiresAt;
    if (raw == null || raw.isEmpty) return null;
    final dt = DateTime.tryParse(raw);
    if (dt == null) return null;
    final local = dt.toLocal();
    final y = local.year;
    final m = local.month.toString().padLeft(2, '0');
    final d = local.day.toString().padLeft(2, '0');
    return '有效期至 $y-$m-$d';
  }

  void _openUpgrade({String? initialTier}) {
    Navigator.of(context).push(
      MaterialPageRoute<bool?>(
        builder: (_) => UpgradeProPage(
          from: 'account',
          initialTier: initialTier,
        ),
      ),
    );
  }

  void _openUsageEvents(UsageEventsKind kind) {
    openSettingsPage<void>(
      context,
      UsageEventsPage(
        kind: kind,
        yearMonth: _usage?.yearMonth,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: _bg,
      appBar: AppBar(
        backgroundColor: AppColors.of(context).card,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        centerTitle: true,
        leadingWidth: SettingsBackButton.leadingWidth,
        leading: const SettingsBackButton(),
        title: Text(
          '账户和用量',
          style: TextStyle(
            fontSize: 17,
            fontWeight: FontWeight.w700,
            color: _text,
          ),
        ),
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.fromLTRB(16, 20, 16, 40),
              children: [
                if (_trialReminder != null)
                  TrialExpiryBanner(
                    reminder: _trialReminder!,
                    margin: const EdgeInsets.only(bottom: 16),
                  ),
                const _SectionLabel('账号信息'),
                const SizedBox(height: 8),
                _CardGroup(
                  children: [
                    _InfoRow(
                      title: '手机号',
                      trailing: Text(
                        _maskedPhone(_session?.phone),
                        style: TextStyle(fontSize: 14, color: _muted),
                      ),
                    ),
                    if (_session?.nickname.isNotEmpty == true)
                      _InfoRow(
                        title: '昵称',
                        trailing: Text(
                          _session!.nickname,
                          style: TextStyle(fontSize: 14, color: _muted),
                        ),
                      ),
                    _InfoRow(
                      title: '当前方案',
                      trailing: Text(
                        _planLabel(_usage),
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                          color: _usage!.isPaid ? _blue : _muted,
                        ),
                      ),
                    ),
                    if (_planExpiresLabel(_usage) != null)
                      _InfoRow(
                        title: '订阅',
                        trailing: Text(
                          _planExpiresLabel(_usage)!,
                          style: TextStyle(fontSize: 14, color: _muted),
                        ),
                      ),
                    _InfoRow(
                      title: '账号安全',
                      showChevron: true,
                      onTap: () => openSettingsPage<void>(
                        context,
                        const AccountSecurityPage(),
                      ),
                    ),
                  ],
                ),
                if (_usage != null && !_usage!.isPaid) ...[
                  const SizedBox(height: 12),
                  SizedBox(
                    width: double.infinity,
                    height: 44,
                    child: TextButton(
                      onPressed: _openUpgrade,
                      style: TextButton.styleFrom(
                        backgroundColor: AppColors.of(context).blueSoft,
                        foregroundColor: _blue,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                      child: const Text(
                        '订阅会员',
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ),
                ],
                if (_usage != null &&
                    _usage!.isPaid &&
                    !_usage!.isPrince) ...[
                  const SizedBox(height: 12),
                  SizedBox(
                    width: double.infinity,
                    height: 44,
                    child: TextButton(
                      onPressed: () =>
                          _openUpgrade(initialTier: UsagePlan.prince),
                      style: TextButton.styleFrom(
                        backgroundColor: AppColors.of(context).blueSoft,
                        foregroundColor: _blue,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                      child: const Text(
                        '升级太子',
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ),
                ],
                if (_usage != null &&
                    _usage!.isPrince &&
                    !_usage!.isEmperor) ...[
                  const SizedBox(height: 12),
                  SizedBox(
                    width: double.infinity,
                    height: 44,
                    child: TextButton(
                      onPressed: () =>
                          _openUpgrade(initialTier: UsagePlan.emperor),
                      style: TextButton.styleFrom(
                        backgroundColor: AppColors.of(context).blueSoft,
                        foregroundColor: _blue,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                      child: const Text(
                        '升级帝王',
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ),
                ],
                const SizedBox(height: 16),
                const _SectionLabel('使用容量'),
                const SizedBox(height: 8),
                _CardGroup(
                  children: [
                    if (_usage != null)
                      _UsageRow(
                        title: '收藏条目',
                        valueLabel: _usage!.itemLimit != null
                            ? '${_usage!.itemCount} 条 / ${_usage!.itemLimit} 条'
                            : '${_usage!.itemCount} 条 / 不限',
                        progress: _usage!.itemLimit != null &&
                                _usage!.itemLimit! > 0
                            ? (_usage!.itemCount / _usage!.itemLimit!)
                                .clamp(0.0, 1.0)
                            : 0,
                        showProgress: _usage!.itemLimit != null,
                      )
                    else
                      _InfoRow(
                        title: '收藏条目',
                        trailing: Text(
                          '—',
                          style: TextStyle(fontSize: 14, color: _muted),
                        ),
                      ),
                  ],
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(4, 8, 4, 0),
                  child: Text(
                    _usage?.itemLimit != null
                        ? '统计当前在库收藏（不含已删除）；免费账户上限 ${_usage!.itemLimit} 条。'
                        : '统计当前在库收藏（不含已删除）；会员不限条数。',
                    style: TextStyle(
                      fontSize: 12,
                      color: _muted,
                      height: 1.45,
                    ),
                  ),
                ),
                if (_usage != null) ...[
                  const SizedBox(height: 16),
                  _SectionLabel(
                    _usage!.isTrial
                        ? (_usage!.yearMonth.isEmpty
                            ? '试用额度'
                            : '试用额度（${_usage!.yearMonth}）')
                        : (_usage!.yearMonth.isEmpty
                            ? '本月用量'
                            : '本月用量（${_usage!.yearMonth}）'),
                  ),
                  if (_usage!.isTrial) ...[
                    const SizedBox(height: 6),
                    Padding(
                      padding: EdgeInsets.symmetric(horizontal: 4),
                      child: Text(
                        '试用期间为正式月额度的约 1/4；订阅后按完整月额度计算。',
                        style: TextStyle(
                          fontSize: 12,
                          color: _muted,
                          height: 1.45,
                        ),
                      ),
                    ),
                  ],
                  const SizedBox(height: 8),
                  _CardGroup(
                    children: [
                      _UsageRow(
                        title: 'AI Agent',
                        valueLabel: _aiUsageLabel(_usage!),
                        progress: _usage!.aiLimitTokens > 0
                            ? (_usage!.aiUsedTokens / _usage!.aiLimitTokens)
                                .clamp(0.0, 1.0)
                            : 0,
                        showProgress: _usage!.aiLimitTokens > 0,
                        onTap: () => _openUsageEvents(UsageEventsKind.ai),
                      ),
                      _UsageRow(
                        title: '转写',
                        valueLabel: _transcriptUsageLabel(_usage!),
                        progress: _usage!.transcriptLimitMinutes > 0
                            ? (_usage!.transcriptUsedMinutes /
                                    _usage!.transcriptLimitMinutes)
                                .clamp(0.0, 1.0)
                            : 0,
                        showProgress: _usage!.transcriptLimitMinutes > 0,
                        onTap: () =>
                            _openUsageEvents(UsageEventsKind.transcript),
                      ),
                    ],
                  ),
                ],
              ],
            ),
    );
  }

  String _aiUsageLabel(UsageSummary u) {
    final used = '${formatAiCredits(u.aiUsedTokens)} 积分';
    if (u.aiLimitTokens <= 0) {
      return u.aiUsedTokens > 0 ? '本月已用 $used' : '需订阅后可用';
    }
    return '$used / ${formatAiCredits(u.aiLimitTokens)} 积分';
  }

  String _transcriptUsageLabel(UsageSummary u) {
    final used = '${_fmtMinutes(u.transcriptUsedMinutes)} 分钟';
    if (u.transcriptLimitMinutes <= 0) {
      return u.transcriptUsedMinutes > 0 ? '本月已用 $used' : '需订阅后可用';
    }
    return '$used / ${_fmtMinutes(u.transcriptLimitMinutes)} 分钟';
  }
}

class _SectionLabel extends StatelessWidget {
  const _SectionLabel(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(left: 4),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 13,
          fontWeight: FontWeight.w500,
          color: AppColors.of(context).muted,
        ),
      ),
    );
  }
}

class _CardGroup extends StatelessWidget {
  const _CardGroup({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
        color: AppColors.of(context).card,
        borderRadius: BorderRadius.circular(12),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(children: children),
    );
  }
}

class _InfoRow extends StatelessWidget {
  const _InfoRow({
    required this.title,
    this.trailing,
    this.showChevron = false,
    this.onTap,
  });

  final String title;
  final Widget? trailing;
  final bool showChevron;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final row = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
      child: Row(
        children: [
          Expanded(
            child: Text(
              title,
              style: TextStyle(
                fontSize: 15,
                color: AppColors.of(context).text,
              ),
            ),
          ),
          if (trailing != null) trailing!,
          if (showChevron)
            Padding(
              padding: EdgeInsets.only(left: 4),
              child: Icon(
                Icons.chevron_right,
                size: 22,
                color: AppColors.of(context).muted,
              ),
            ),
        ],
      ),
    );
    if (onTap == null) return row;
    return InkWell(onTap: onTap, child: row);
  }
}

class _UsageRow extends StatelessWidget {
  const _UsageRow({
    required this.title,
    required this.valueLabel,
    required this.progress,
    this.showProgress = true,
    this.onTap,
  });

  final String title;
  final String valueLabel;
  final double progress;
  final bool showProgress;
  final VoidCallback? onTap;


  @override
  Widget build(BuildContext context) {
    final content = Padding(
      padding: EdgeInsets.fromLTRB(16, 16, onTap != null ? 12 : 16, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  title,
                  style: TextStyle(
                    fontSize: 15,
                    color: AppColors.of(context).text,
                  ),
                ),
              ),
              Text(
                valueLabel,
                style: TextStyle(fontSize: 14, color: AppColors.of(context).muted),
              ),
              if (onTap != null) ...[
                const SizedBox(width: 2),
                Icon(
                  Icons.chevron_right,
                  size: 22,
                  color: AppColors.of(context).muted,
                ),
              ],
            ],
          ),
          if (showProgress) ...[
            const SizedBox(height: 10),
            ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: LinearProgressIndicator(
                value: progress,
                minHeight: 6,
                backgroundColor: AppColors.of(context).hairline,
                color: AppColors.of(context).blue,
              ),
            ),
          ],
        ],
      ),
    );

    if (onTap == null) return content;

    return Material(
      color: AppColors.of(context).card,
      child: InkWell(onTap: onTap, child: content),
    );
  }
}
