import 'dart:async';

import 'package:flutter/material.dart';
import 'package:super_collection/core/analytics/screen_dwell_tracker.dart';
import 'package:super_collection/core/ui/app_colors.dart';
import 'package:super_collection/features/settings/appearance_prefs.dart';
import 'package:super_collection/features/settings/settings_modal.dart';

/// 设置：外观（跟随系统 / 浅色 / 深色）
class AppearanceSettingsPage extends StatefulWidget {
  const AppearanceSettingsPage({super.key});

  @override
  State<AppearanceSettingsPage> createState() => _AppearanceSettingsPageState();
}

class _AppearanceSettingsPageState extends State<AppearanceSettingsPage> {
  final _prefs = AppearancePrefs.instance;

  @override
  void initState() {
    super.initState();
    unawaited(_prefs.ensureLoaded());
    _prefs.addListener(_onPrefs);
  }

  @override
  void dispose() {
    _prefs.removeListener(_onPrefs);
    super.dispose();
  }

  void _onPrefs() {
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    final mode = _prefs.mode;
    return ScreenDwellScope(
      screen: AnalyticsScreens.settings,
      props: const {'page': 'appearance'},
      child: Scaffold(
        backgroundColor: c.bg,
        appBar: AppBar(
          backgroundColor: c.card,
          surfaceTintColor: Colors.transparent,
          elevation: 0,
          centerTitle: true,
          leadingWidth: SettingsBackButton.leadingWidth,
          leading: const SettingsBackButton(),
          title: Text(
            '外观',
            style: TextStyle(
              fontSize: 17,
              fontWeight: FontWeight.w700,
              color: c.text,
            ),
          ),
        ),
        body: ListView(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
          children: [
            Material(
              color: c.card,
              borderRadius: BorderRadius.circular(12),
              clipBehavior: Clip.antiAlias,
              child: Column(
                children: [
                  for (final option in AppearanceMode.values)
                    _AppearanceRow(
                      mode: option,
                      selected: mode == option,
                      onTap: () => unawaited(_prefs.setMode(option)),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            Text(
              '跟随系统时，会随手机的浅色或深色模式一起切换。',
              style: TextStyle(fontSize: 13, height: 1.4, color: c.muted),
            ),
          ],
        ),
      ),
    );
  }
}

class _AppearanceRow extends StatelessWidget {
  const _AppearanceRow({
    required this.mode,
    required this.selected,
    required this.onTap,
  });

  final AppearanceMode mode;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    return Material(
      color: selected ? c.blueSoft : Colors.transparent,
      child: InkWell(
        onTap: onTap,
        splashColor: c.blue.withValues(alpha: 0.12),
        highlightColor: c.blue.withValues(alpha: 0.08),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  mode.label,
                  style: TextStyle(fontSize: 15, color: c.text),
                ),
              ),
              SizedBox(
                width: 22,
                height: 22,
                child: selected
                    ? Icon(Icons.check, size: 22, color: c.blue)
                    : null,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
