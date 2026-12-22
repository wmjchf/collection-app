const express = require('express');
const shareSnapshotService = require('../services/shareSnapshotService');
const shareLandingStats = require('../services/shareLandingStats');

const router = express.Router();

/**
 * POST /api/public/shares/:code/events
 * 落地页公开埋点：{ name: share_open|share_download|share_read_original, visitorId }
 */
router.post('/:code/events', async (req, res, next) => {
  try {
    const result = await shareLandingStats.recordEvent({
      code: req.params.code,
      name: req.body?.name,
      visitorId: req.body?.visitorId,
    });
    return res.json(result);
  } catch (err) {
    return next(err);
  }
});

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
