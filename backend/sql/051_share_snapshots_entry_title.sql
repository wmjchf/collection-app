-- 分享快照：想法/文章自身标题（与条目 title 区分）
ALTER TABLE `share_snapshots`
  ADD COLUMN `entry_title` VARCHAR(512) DEFAULT NULL AFTER `title`;
