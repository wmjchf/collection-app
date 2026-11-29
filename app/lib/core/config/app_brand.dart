/// 产品对外展示名（桌面图标、登录页、协议、分享图二维码等）。
abstract final class AppBrand {
  static const name = '奏折';
  static const proName = '奏折 Pro';
  static const shortcutInstallName = '保存链接到奏折';

  static const siteOrigin = 'https://conflux.wobufang.com';

  /// 无短码时的安装兜底页。
  static const siteUrl = '$siteOrigin/get';

  /// 分享海报二维码：短码落地页（正文在服务端快照，不塞进 URL）。
  static String shareLandingUrl(String code) {
    final c = code.trim();
    if (c.isEmpty) return siteUrl;
    return '$siteOrigin/s/$c';
  }
}
