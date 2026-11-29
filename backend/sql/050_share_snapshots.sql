-- 分享海报短码快照：落地页按 code 展示摘句/总结全文
CREATE TABLE IF NOT EXISTS `share_snapshots` (
  `id` BIGINT UNSIGNED NOT NULL AUTO_INCREMENT,
  `code` CHAR(10) NOT NULL,
  `user_id` BIGINT UNSIGNED NOT NULL,
  `item_id` BIGINT UNSIGNED NOT NULL,
  `title` VARCHAR(512) DEFAULT NULL,
  `url` VARCHAR(2048) DEFAULT NULL,
  `cover_url` VARCHAR(2048) DEFAULT NULL,
  `host` VARCHAR(255) DEFAULT NULL,
  `quote` MEDIUMTEXT NOT NULL,
  `note` TEXT DEFAULT NULL,
  `kind` VARCHAR(20) NOT NULL DEFAULT 'quote',
  `created_at` DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3),
  PRIMARY KEY (`id`),
  UNIQUE KEY `uk_share_snapshots_code` (`code`),
  KEY `idx_share_snapshots_item` (`item_id`),
  KEY `idx_share_snapshots_user_created` (`user_id`, `created_at`),
  CONSTRAINT `fk_share_snapshots_user`
    FOREIGN KEY (`user_id`) REFERENCES `users` (`id`) ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;
