const crypto = require('crypto');
const { pool } = require('../db');
const {
  normalizeBilibiliCanonical,
  normalizeXiaohongshuCanonical,
  normalizeDoubanCanonical,
  xiaohongshuOpenUrl,
} = require('../utils/url');
const mediaProxy = require('./mediaProxy');
const itemMediaOss = require('./itemMediaOss');

const CODE_LEN = 10;
const CODE_ALPHABET = '23456789ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz';
const MAX_QUOTE = 8000;
const MAX_NOTE = 4000;
const MAX_KIND = 20;
const ALLOWED_KINDS = new Set([
  'quote',
  'summary',
  'note',
  'article',
  'annotation',
]);

function normalizeCanonicalForPlatform(platform, ...candidates) {
  if (platform === 'bilibili') {
    for (const c of candidates) {
      const n = normalizeBilibiliCanonical(c);
      if (n) return n;
    }
    return null;
  }
  if (platform === 'xiaohongshu') {
    for (const c of candidates) {
      const n = normalizeXiaohongshuCanonical(c);
      if (n) return n;
    }
    return null;
  }
  if (platform === 'douban') {
    for (const c of candidates) {
      const n = normalizeDoubanCanonical(c);
      if (n) return n;
    }
    return null;
  }
  return null;
}

function randomCode() {
  const bytes = crypto.randomBytes(CODE_LEN);
  let out = '';
  for (let i = 0; i < CODE_LEN; i += 1) {
    out += CODE_ALPHABET[bytes[i] % CODE_ALPHABET.length];
  }
  return out;
}

function hostFromUrl(openUrl) {
  try {
    return openUrl ? new URL(openUrl).hostname : '';
  } catch {
    return '';
  }
}

/** 入库存原始封面 URL；公开读时再 rewrite。 */
function firstCoverRaw(row) {
  let coverRaw = row.cover_image_url || null;
  if (!coverRaw && row.image_urls != null) {
    try {
      const parsed =
        typeof row.image_urls === 'string'
          ? JSON.parse(row.image_urls)
          : row.image_urls;
      if (Array.isArray(parsed)) {
        coverRaw = parsed.map((u) => String(u)).find(Boolean) || null;
      }
    } catch {
      coverRaw = null;
    }
  }
  return coverRaw || null;
}

function resolveShareOpenUrl(row) {
  const snapUrl = String(row?.url || '').trim() || null;
  const platform = String(row?.platform || '').trim();
  const looksXhs =
    platform === 'xiaohongshu' ||
    /xiaohongshu\.com/i.test(snapUrl || '') ||
    /xiaohongshu\.com/i.test(String(row?.item_url || '')) ||
    /xiaohongshu\.com/i.test(String(row?.canonical_url || ''));
  if (!looksXhs) return snapUrl;
  return (
    xiaohongshuOpenUrl(snapUrl, row.canonical_url, row.item_url) || snapUrl
  );
}

function mapPublicRow(row) {
  if (!row) return null;
  const openUrl = resolveShareOpenUrl(row);
  return {
    code: row.code,
    title: row.title || null,
    entryTitle: row.entry_title || null,
    url: openUrl,
    coverUrl: row.cover_url
      ? itemMediaOss.rewriteOutgoingUrl(
          mediaProxy.toProxiedMediaUrl(row.cover_url, openUrl),
        )
      : null,
    host: row.host || null,
    quote: row.quote || '',
    note: row.note || null,
    kind: row.kind || 'quote',
  };
}

/**
 * 登录用户为所属条目创建分享快照，返回短码。
 */
async function createSnapshot({
  userId,
  itemId,
  quote,
  note,
  kind,
  entryTitle,
}) {
  const id = Number(itemId);
  if (!Number.isFinite(id) || id <= 0) {
    const err = new Error('无效的条目');
    err.status = 400;
    err.code = 'BAD_ITEM';
    throw err;
  }

  let quoteText = String(quote || '').trim();
  if (!quoteText) {
    const err = new Error('分享正文不能为空');
    err.status = 400;
    err.code = 'EMPTY_QUOTE';
    throw err;
  }
  if (quoteText.length > MAX_QUOTE) {
    quoteText = quoteText.slice(0, MAX_QUOTE);
  }

  let noteText = String(note || '').trim();
  if (noteText.length > MAX_NOTE) {
    noteText = noteText.slice(0, MAX_NOTE);
  }
  if (!noteText) noteText = null;

  let kindVal = String(kind || 'quote').trim().slice(0, MAX_KIND);
  if (!ALLOWED_KINDS.has(kindVal)) kindVal = 'quote';

  let entryTitleText = String(entryTitle || '').trim();
  if (entryTitleText.length > 512) {
    entryTitleText = entryTitleText.slice(0, 512);
  }
  if (!entryTitleText) entryTitleText = null;

  const [rows] = await pool.execute(
    `SELECT id, url, canonical_url, title, cover_image_url, image_urls, platform
     FROM items
     WHERE id = :itemId AND user_id = :userId AND deleted_at IS NULL
     LIMIT 1`,
    { itemId: id, userId },
  );
  const row = rows[0];
  if (!row) {
    const err = new Error('条目不存在');
    err.status = 404;
    err.code = 'NOT_FOUND';
    throw err;
  }

  const canonical =
    normalizeCanonicalForPlatform(
      row.platform,
      row.canonical_url,
      row.url,
    ) || row.canonical_url || null;
  let openUrl = String(canonical || row.url || '').trim() || null;
  if (row.platform === 'xiaohongshu') {
    openUrl =
      xiaohongshuOpenUrl(canonical, row.canonical_url, row.url) || openUrl;
  }
  const coverForDb = firstCoverRaw(row);
  const host = hostFromUrl(openUrl) || null;
  const title = row.title ? String(row.title).slice(0, 512) : null;

  let code = null;
  for (let attempt = 0; attempt < 8; attempt += 1) {
    const candidate = randomCode();
    try {
      await pool.execute(
        `INSERT INTO share_snapshots
          (code, user_id, item_id, title, entry_title, url, cover_url, host, quote, note, kind)
         VALUES
          (:code, :userId, :itemId, :title, :entryTitle, :url, :coverUrl, :host, :quote, :note, :kind)`,
        {
          code: candidate,
          userId,
          itemId: id,
          title,
          entryTitle: entryTitleText,
          url: openUrl,
          coverUrl: coverForDb,
          host,
          quote: quoteText,
          note: noteText,
          kind: kindVal,
        },
      );
      code = candidate;
      break;
    } catch (err) {
      if (err && err.code === 'ER_DUP_ENTRY') continue;
      throw err;
    }
  }
  if (!code) {
    const err = new Error('生成短码失败，请稍后重试');
    err.status = 500;
    err.code = 'CODE_GEN_FAILED';
    throw err;
  }

  return { code, url: `/s/${code}` };
}

async function getByCode(code) {
  const raw = String(code || '').trim();
  if (!/^[0-9A-Za-z]{6,16}$/.test(raw)) return null;
  const [rows] = await pool.execute(
    `SELECT s.code, s.title, s.entry_title, s.url, s.cover_url, s.host,
            s.quote, s.note, s.kind,
            i.url AS item_url, i.canonical_url, i.platform
     FROM share_snapshots s
     LEFT JOIN items i
       ON i.id = s.item_id AND i.deleted_at IS NULL
     WHERE s.code = :code
     LIMIT 1`,
    { code: raw },
  );
  return mapPublicRow(rows[0] || null);
}

module.exports = {
  createSnapshot,
  getByCode,
  MAX_QUOTE,
};
