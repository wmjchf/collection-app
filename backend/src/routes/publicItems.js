const express = require('express');
const itemService = require('../services/itemService');

const router = express.Router();

/**
 * GET /api/public/items/:id
 * 分享落地页用：仅标题/封面/原文 URL/host，无正文与笔记。
 */
router.get('/:id', async (req, res, next) => {
  try {
    const id = Number(req.params.id);
    if (!Number.isFinite(id) || id <= 0) {
      return res.status(400).json({ message: '无效的条目 id', code: 'BAD_ID' });
    }
    const item = await itemService.getPublicSharePreview(id);
    if (!item) {
      return res.status(404).json({ message: '条目不存在', code: 'NOT_FOUND' });
    }
    return res.json(item);
  } catch (err) {
    return next(err);
  }
});

module.exports = router;
