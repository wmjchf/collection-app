import 'package:flutter/material.dart';

/// 奏折浅色 / 深色语义色。页面从 [AppColors.of] 读取，随 [Theme] 切换。
@immutable
class AppColors extends ThemeExtension<AppColors> {
  const AppColors({
    required this.bg,
    required this.card,
    required this.text,
    required this.muted,
    required this.faint,
    required this.note,
    required this.line,
    required this.hairline,
    required this.inputBg,
    required this.blue,
    required this.blueSoft,
    required this.highlight,
    required this.danger,
    required this.ok,
    required this.okSoft,
    required this.dangerSoft,
    required this.warn,
    required this.warnSoft,
    required this.skeleton,
    required this.iconMuted,
    required this.shadow,
    required this.handle,
    required this.kind,
  });

  final Color bg;
  final Color card;
  final Color text;
  final Color muted;
  final Color faint;
  final Color note;
  final Color line;
  final Color hairline;
  final Color inputBg;
  final Color blue;
  final Color blueSoft;
  final Color highlight;
  final Color danger;
  final Color ok;
  final Color okSoft;
  final Color dangerSoft;
  final Color warn;
  final Color warnSoft;
  final Color skeleton;
  final Color iconMuted;
  final Color shadow;
  final Color handle;
  final Color kind;

  static const light = AppColors(
    bg: Color(0xFFF7F7FA),
    card: Color(0xFFFFFFFF),
    text: Color(0xFF1F242E),
    muted: Color(0xFF737A85),
    faint: Color(0xFF9AA0A8),
    note: Color(0xFF5C6370),
    line: Color(0xFFE6E8EB),
    hairline: Color(0xFFE9EBEF),
    inputBg: Color(0xFFF5F7FA),
    blue: Color(0xFF2F6FED),
    blueSoft: Color(0xFFE8F0FF),
    highlight: Color(0xFFD6E4FF),
    danger: Color(0xFFD14343),
    ok: Color(0xFF2E8C56),
    okSoft: Color(0xFFE5F7EB),
    dangerSoft: Color(0xFFFDECEC),
    warn: Color(0xFFD97706),
    warnSoft: Color(0xFFFFF3E6),
    skeleton: Color(0xFFE8EBF0),
    iconMuted: Color(0xFFC5CAD3),
    shadow: Color(0x1A000000),
    handle: Color(0xFFE5E8ED),
    kind: Color(0xFF8FA394),
  );

  static const dark = AppColors(
    bg: Color(0xFF0C1210),
    card: Color(0xFF161E1B),
    text: Color(0xFFE8EEE9),
    muted: Color(0xFF9AA39C),
    faint: Color(0xFF7E8882),
    note: Color(0xFFB4BDB6),
    line: Color(0xFF2A3330),
    hairline: Color(0xFF24302C),
    inputBg: Color(0xFF1A2420),
    blue: Color(0xFF5B8FF5),
    blueSoft: Color(0xFF1A2C4A),
    highlight: Color(0xFF2A4570),
    danger: Color(0xFFE06A6A),
    ok: Color(0xFF4CAF7A),
    okSoft: Color(0xFF1A3328),
    dangerSoft: Color(0xFF3A2222),
    warn: Color(0xFFE0A15A),
    warnSoft: Color(0xFF3A2E1C),
    skeleton: Color(0xFF24302C),
    iconMuted: Color(0xFF5C6762),
    shadow: Color(0x66000000),
    handle: Color(0xFF3A4540),
    kind: Color(0xFFA8BBAE),
  );

  static AppColors of(BuildContext context) {
    return Theme.of(context).extension<AppColors>() ??
        (Theme.of(context).brightness == Brightness.dark ? dark : light);
  }

  @override
  AppColors copyWith({
    Color? bg,
    Color? card,
    Color? text,
    Color? muted,
    Color? faint,
    Color? note,
    Color? line,
    Color? hairline,
    Color? inputBg,
    Color? blue,
    Color? blueSoft,
    Color? highlight,
    Color? danger,
    Color? ok,
    Color? okSoft,
    Color? dangerSoft,
    Color? warn,
    Color? warnSoft,
    Color? skeleton,
    Color? iconMuted,
    Color? shadow,
    Color? handle,
    Color? kind,
  }) {
    return AppColors(
      bg: bg ?? this.bg,
      card: card ?? this.card,
      text: text ?? this.text,
      muted: muted ?? this.muted,
      faint: faint ?? this.faint,
      note: note ?? this.note,
      line: line ?? this.line,
      hairline: hairline ?? this.hairline,
      inputBg: inputBg ?? this.inputBg,
      blue: blue ?? this.blue,
      blueSoft: blueSoft ?? this.blueSoft,
      highlight: highlight ?? this.highlight,
      danger: danger ?? this.danger,
      ok: ok ?? this.ok,
      okSoft: okSoft ?? this.okSoft,
      dangerSoft: dangerSoft ?? this.dangerSoft,
      warn: warn ?? this.warn,
      warnSoft: warnSoft ?? this.warnSoft,
      skeleton: skeleton ?? this.skeleton,
      iconMuted: iconMuted ?? this.iconMuted,
      shadow: shadow ?? this.shadow,
      handle: handle ?? this.handle,
      kind: kind ?? this.kind,
    );
  }

  @override
  AppColors lerp(ThemeExtension<AppColors>? other, double t) {
    if (other is! AppColors) return this;
    return AppColors(
      bg: Color.lerp(bg, other.bg, t)!,
      card: Color.lerp(card, other.card, t)!,
      text: Color.lerp(text, other.text, t)!,
      muted: Color.lerp(muted, other.muted, t)!,
      faint: Color.lerp(faint, other.faint, t)!,
      note: Color.lerp(note, other.note, t)!,
      line: Color.lerp(line, other.line, t)!,
      hairline: Color.lerp(hairline, other.hairline, t)!,
      inputBg: Color.lerp(inputBg, other.inputBg, t)!,
      blue: Color.lerp(blue, other.blue, t)!,
      blueSoft: Color.lerp(blueSoft, other.blueSoft, t)!,
      highlight: Color.lerp(highlight, other.highlight, t)!,
      danger: Color.lerp(danger, other.danger, t)!,
      ok: Color.lerp(ok, other.ok, t)!,
      okSoft: Color.lerp(okSoft, other.okSoft, t)!,
      dangerSoft: Color.lerp(dangerSoft, other.dangerSoft, t)!,
      warn: Color.lerp(warn, other.warn, t)!,
      warnSoft: Color.lerp(warnSoft, other.warnSoft, t)!,
      skeleton: Color.lerp(skeleton, other.skeleton, t)!,
      iconMuted: Color.lerp(iconMuted, other.iconMuted, t)!,
      shadow: Color.lerp(shadow, other.shadow, t)!,
      handle: Color.lerp(handle, other.handle, t)!,
      kind: Color.lerp(kind, other.kind, t)!,
    );
  }
}
