import 'package:flutter/material.dart';
import 'package:super_collection/core/ui/app_colors.dart';

/// 无封面 / 加载中 / 加载失败时的占位（浅底 + loading，不再用植物默认图）。
class DefaultItemCover extends StatelessWidget {
  const DefaultItemCover({super.key, this.showSpinner = true});


  final bool showSpinner;

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      color: AppColors.of(context).inputBg,
      child: showSpinner
          ? Center(
              child: SizedBox(
                width: 22,
                height: 22,
                child: CircularProgressIndicator(
                  strokeWidth: 2.2,
                  color: AppColors.of(context).iconMuted,
                ),
              ),
            )
          : null,
    );
  }
}
