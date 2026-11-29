const express = require('express');
const shareSnapshotService = require('../services/shareSnapshotService');

const router = express.Router();

/**
 * GET /api/public/shares/:code
 * 分享落地页：按短码取快照全文。
 */
router.get('/:code', async (req, res, next) => {
  try {
    const snap = await shareSnapshotService.getByCode(req.params.code);
    if (!snap) {
      return res.status(404).json({ message: '分享不存在', code: 'NOT_FOUND' });
    }
    return res.json(snap);
  } catch (err) {
    return next(err);
  }
});

module.exports = router;
