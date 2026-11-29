const express = require('express');
const { requireAuth } = require('../middleware/auth');
const shareSnapshotService = require('../services/shareSnapshotService');

const router = express.Router();

router.use(requireAuth);

/**
 * POST /api/share-snapshots
 * body: { itemId, quote, note?, kind? }
 */
router.post('/', async (req, res, next) => {
  try {
    const result = await shareSnapshotService.createSnapshot({
      userId: req.auth.userId,
      itemId: req.body?.itemId,
      quote: req.body?.quote,
      note: req.body?.note,
      kind: req.body?.kind,
      entryTitle: req.body?.entryTitle,
    });
    return res.status(201).json(result);
  } catch (err) {
    return next(err);
  }
});

module.exports = router;
