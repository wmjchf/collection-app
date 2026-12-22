-- 分享落地页公开埋点：进来 / 点下载 / 点阅读原文（访客未登录，按 visitor_id 去重）
CREATE TABLE IF NOT EXISTS `share_landing_events` (
  `id` BIGINT UNSIGNED NOT NULL AUTO_INCREMENT,
  `code` VARCHAR(16) NOT NULL,
  `name` VARCHAR(32) NOT NULL COMMENT 'share_open | share_download | share_read_original',
  `visitor_id` VARCHAR(64) NOT NULL,
  `created_at` DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3),
  PRIMARY KEY (`id`),
  KEY `idx_share_landing_name_created` (`name`, `created_at`),
  KEY `idx_share_landing_code_name` (`code`, `name`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;
