import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:super_collection/core/ui/app_colors.dart';
import 'package:super_collection/features/auth/auth_repository.dart';
import 'package:super_collection/features/auth/login_page.dart';
import 'package:super_collection/features/onboarding/shortcuts_help_page.dart';
import 'package:super_collection/features/settings/account_page.dart';
import 'package:super_collection/features/settings/appearance_prefs.dart';
import 'package:super_collection/features/settings/appearance_settings_page.dart';
import 'package:super_collection/features/settings/ai_agent_help_page.dart';
import 'package:super_collection/features/settings/feedback_page.dart';
import 'package:super_collection/features/settings/how_to_add_link_page.dart';
import 'package:super_collection/features/settings/legal_docs.dart';
import 'package:super_collection/features/settings/logout_confirm_dialog.dart';
import 'package:super_collection/features/settings/settings_modal.dart';
import 'package:super_collection/features/settings/share_landing_debug_page.dart';
import 'package:super_collection/features/settings/simple_doc_page.dart';

/// 设置内容（设置页 / 账户抽屉共用）
class SettingsPanel extends StatefulWidget {
  const SettingsPanel({super.key, this.showAccountEntry = true});

  /// 账户抽屉内方案卡已含入口时设为 false
  final bool showAccountEntry;

  @override
  State<SettingsPanel> createState() => _SettingsPanelState();
}

class _SettingsPanelState extends State<SettingsPanel> {
  final _auth = AuthRepository();
  final _appearance = AppearancePrefs.instance;

  static const _version = 'v1.9.4';

  @override
  void initState() {
    super.initState();
    unawaited(_appearance.ensureLoaded());
    _appearance.addListener(_onAppearance);
  }

  @override
  void dispose() {
    _appearance.removeListener(_onAppearance);
    super.dispose();
  }

  void _onAppearance() {
    if (mounted) setState(() {});
  }

  Future<void> _logout() async {
    final ok = await showLogoutConfirmDialog(context);
    if (ok != true || !mounted) return;
    await _auth.clearSession();
    if (!mounted) return;
    Navigator.of(context).pushAndRemoveUntil(
      MaterialPageRoute<void>(builder: (_) => const LoginPage()),
      (_) => false,
    );
  }

  void _open(Widget page) {
    openSettingsPage<void>(context, page);
  }

  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    return Column(
      children: [
        Expanded(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 16),
            children: [
              if (widget.showAccountEntry) ...[
                _CardGroup(
                  children: [
                    _SettingsRow(
                      title: '账户和用量',
                      showChevron: true,
                      onTap: () => _open(const AccountPage()),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
              ],
              const _SectionLabel('通用'),
              const SizedBox(height: 8),
              _CardGroup(
                children: [
                  _SettingsRow(
                    title: '外观',
                    showChevron: true,
                    trailing: Text(
                      _appearance.mode.label,
                      style: TextStyle(
                        fontSize: 14,
                        color: AppColors.of(context).muted,
                      ),
                    ),
                    onTap: () => _open(const AppearanceSettingsPage()),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              const _SectionLabel('支持'),
              const SizedBox(height: 8),
              _CardGroup(
                children: [
                  _SettingsRow(
                    title: '如何添加链接',
                    showChevron: true,
                    onTap: () => _open(const HowToAddLinkPage()),
                  ),
                  _SettingsRow(
                    title: 'AI Agent',
                    showChevron: true,
                    onTap: () => _open(const AiAgentHelpPage()),
                  ),
                  _SettingsRow(
                    title: 'iOS 快捷指令说明',
                    showChevron: true,
                    onTap: () => _open(const ShortcutsHelpPage()),
                  ),
                  _SettingsRow(
                    title: '意见反馈',
                    showChevron: true,
                    onTap: () => _open(const FeedbackPage()),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              const _SectionLabel('关于'),
              const SizedBox(height: 8),
              _CardGroup(
                children: [
                  _SettingsRow(
                    title: '用户协议',
                    showChevron: true,
                    onTap: () => _open(
                      const SimpleDocPage(
                        title: '用户协议',
                        body: LegalDocs.userAgreement,
                      ),
                    ),
                  ),
                  _SettingsRow(
                    title: '隐私政策',
                    showChevron: true,
                    onTap: () => _open(
                      const SimpleDocPage(
                        title: '隐私政策',
                        body: LegalDocs.privacyPolicy,
                      ),
                    ),
                  ),
                  _SettingsRow(
                    title: '版本',
                    trailing: Text(
                      _version,
                      style: TextStyle(fontSize: 14, color: c.muted),
                    ),
                  ),
                  if (kDebugMode)
                    _SettingsRow(
                      title: '分享落地页调试',
                      showChevron: true,
                      onTap: () => _open(const ShareLandingDebugPage()),
                    ),
                ],
              ),
            ],
          ),
        ),
        SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
            child: SizedBox(
              width: double.infinity,
              height: 48,
              child: TextButton(
                onPressed: _logout,
                style: TextButton.styleFrom(
                  backgroundColor: c.card,
                  foregroundColor: c.danger,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
                child: Text(
                  '退出账户',
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                    color: c.danger,
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _SectionLabel extends StatelessWidget {
  const _SectionLabel(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Text(
      text,
      style: TextStyle(
        fontSize: 13,
        fontWeight: FontWeight.w500,
        color: AppColors.of(context).muted,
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

class _SettingsRow extends StatelessWidget {
  const _SettingsRow({
    required this.title,
    this.showChevron = false,
    this.trailing,
    this.onTap,
  });

  final String title;
  final bool showChevron;
  final Widget? trailing;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    final row = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
      child: Row(
        children: [
          Expanded(
            child: Text(
              title,
              style: TextStyle(
                fontSize: 15,
                color: c.text,
              ),
            ),
          ),
          if (trailing != null) trailing!,
          if (showChevron)
            Padding(
              padding: const EdgeInsets.only(left: 4),
              child: Icon(
                Icons.chevron_right,
                size: 22,
                color: c.muted,
              ),
            ),
        ],
      ),
    );
    if (onTap == null) return row;
    return InkWell(onTap: onTap, child: row);
  }
}
