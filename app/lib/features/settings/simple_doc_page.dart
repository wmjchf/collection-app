import 'package:flutter/material.dart';
import 'package:super_collection/features/settings/settings_modal.dart';
import 'package:super_collection/core/analytics/screen_dwell_tracker.dart';
import 'package:super_collection/core/ui/app_colors.dart';

/// 简易说明文稿页（协议 / 隐私等）
class SimpleDocPage extends StatelessWidget {
  const SimpleDocPage({
    super.key,
    required this.title,
    required this.body,
  });

  final String title;
  final String body;


  @override
  Widget build(BuildContext context) {
    return ScreenDwellScope(
      screen: AnalyticsScreens.doc,
      props: {'doc': title},
      child: Scaffold(
      backgroundColor: AppColors.of(context).bg,
      appBar: AppBar(
        backgroundColor: AppColors.of(context).card,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        centerTitle: true,
        leadingWidth: SettingsBackButton.leadingWidth,
        leading: const SettingsBackButton(),
        title: Text(
          title,
          style: TextStyle(
            fontSize: 17,
            fontWeight: FontWeight.w700,
            color: AppColors.of(context).text,
          ),
        ),
      ),
      body: SelectionArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 20, 20, 40),
          children: [
            Text(
              body.trim(),
              style: TextStyle(
                fontSize: 14,
                color: AppColors.of(context).muted,
                height: 1.65,
              ),
            ),
          ],
        ),
      ),
    ),
    );
  }
}
