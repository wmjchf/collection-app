const { pool } = require('../db');
const shareSnapshotService = require('./shareSnapshotService');

const ALLOWED = new Set(['share_open', 'share_download', 'share_read_original']);
const VISITOR_RE = /^[A-Za-z0-9_-]{8,64}$/;

function normalizeCode(code) {
  const raw = String(code || '').trim();
  if (!/^[0-9A-Za-z]{6,16}$/.test(raw)) return null;
  return raw;
}

function normalizeVisitorId(raw) {
  const id = String(raw || '').trim();
  if (!VISITOR_RE.test(id)) return null;
  return id;
}

/**
 * 公开上报：短码须存在；失败不抛给落地页。
 * @returns {Promise<{ ok: boolean }>}
 */
async function recordEvent({ code, name, visitorId }) {
  const c = normalizeCode(code);
  const vid = normalizeVisitorId(visitorId);
  const n = String(name || '').trim();
  if (!c || !vid || !ALLOWED.has(n)) {
    const err = new Error('参数无效');
    err.status = 400;
    throw err;
  }
  const snap = await shareSnapshotService.getByCode(c);
  if (!snap) {
    const err = new Error('分享不存在');
    err.status = 404;
    throw err;
  }
  await pool.execute(
    `INSERT INTO share_landing_events (code, name, visitor_id)
     VALUES (:code, :name, :visitorId)`,
    { code: c, name: n, visitorId: vid },
  );
  return { ok: true };
}

/** 近 N 天：人数（visitor 去重）+ 次数 */
async function getSummary(start) {
  const empty = {
    openUsers: 0,
    openCount: 0,
    downloadUsers: 0,
    downloadCount: 0,
    readOriginalUsers: 0,
    readOriginalCount: 0,
  };
  try {
    const [rows] = await pool.execute(
      `SELECT name,
              COUNT(*) AS events,
              COUNT(DISTINCT visitor_id) AS visitors
       FROM share_landing_events
       WHERE created_at >= :start
       GROUP BY name`,
      { start },
    );
    const out = { ...empty };
    for (const r of rows) {
      if (r.name === 'share_open') {
        out.openUsers = Number(r.visitors) || 0;
        out.openCount = Number(r.events) || 0;
      } else if (r.name === 'share_download') {
        out.downloadUsers = Number(r.visitors) || 0;
        out.downloadCount = Number(r.events) || 0;
      } else if (r.name === 'share_read_original') {
        out.readOriginalUsers = Number(r.visitors) || 0;
        out.readOriginalCount = Number(r.events) || 0;
      }
    }
    return out;
  } catch (err) {
    if (err && (err.code === 'ER_NO_SUCH_TABLE' || err.errno === 1146)) {
      return empty;
    }
    throw err;
  }
}

module.exports = {
  recordEvent,
  getSummary,
};
