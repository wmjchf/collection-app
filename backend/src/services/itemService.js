const { pool } = require('../db');
const {
  normalizeUrl,
  detectPlatform,
  placeholderTitle,
  resolveParseUrl,
  normalizeBilibiliCanonical,
  normalizeXiaohongshuCanonical,
  normalizeDoubanCanonical,
} = require('../utils/url');

/** 防盗链：短链不能作 canonical（App 用其 origin 作 Referer） */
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
const { fetchQuickMeta, parseFullContent } = require('./parser');
const {
  getAdapter,
  prefersClientFetch,
  listClientFetchPlatformIds,
} = require('./parser/adapters/registry');
const transcriptSegments = require('./transcriptSegments');
const aiMeta = require('./aiMeta');
const { parseItemThoughts } = require('./itemThoughts');
const guideItemService = require('./guideItemService');
const mediaProxy = require('./mediaProxy');
const itemMediaOss = require('./itemMediaOss');
const itemMediaKind = require('./itemMediaKind');

/** 服务端抓取被拦时，等待客户端上报 HTML */
const NEED_CLIENT_FETCH = 'NEED_CLIENT_FETCH';

function mapItem(row) {
  if (!row) return null;
  let imageUrls = [];
  if (row.image_urls != null) {
    try {
      const parsed =
        typeof row.image_urls === 'string'
          ? JSON.parse(row.image_urls)
          : row.image_urls;
      if (Array.isArray(parsed)) {
        imageUrls = parsed.map((u) => String(u)).filter(Boolean);
      }
    } catch {
      imageUrls = [];
    }
  }
  const coverRaw = row.cover_image_url || null;
  const contentRaw = row.content || null;
  return {
    id: row.id,
    userId: row.user_id,
    url: row.url,
    canonicalUrl:
      normalizeCanonicalForPlatform(
        row.platform,
        row.canonical_url,
        row.url,
      ) || row.canonical_url,
    title: row.title,
    content: mediaProxy.rewriteMediaUrlsInText(contentRaw),
    summary: row.summary,
    coverImageUrl: coverRaw
      ? itemMediaOss.rewriteOutgoingUrl(mediaProxy.toProxiedMediaUrl(coverRaw))
      : null,
    imageUrls: itemMediaOss.rewriteOutgoingList(
      mediaProxy.rewriteMediaUrlList(imageUrls),
    ),
    videoUrl: row.video_url || null,
    mediaKind: row.media_kind || null,
    transcriptSegments: transcriptSegments.mapSegmentsForApi(
      transcriptSegments.parseSegments(row.transcript_segments),
    ),
    platform: row.platform,
    status: row.status,
    errorMessage: row.error_message,
    note: row.note,
    contentEditedAt: row.content_edited_at || null,
    folderId: row.folder_id,
    isStarred: !!row.is_starred,
    isUnread: !!row.is_unread,
    isArchived: !!row.is_archived,
    lastReadAt: row.last_read_at,
    deletedAt: row.deleted_at,
    createdAt: row.created_at,
    updatedAt: row.updated_at,
    annotationCount:
      row.annotation_count != null ? Number(row.annotation_count) : undefined,
    aiMeta: aiMeta.mapAiMetaForApi(row.ai_meta),
    tags: Array.isArray(row._tags) ? row._tags : [],
  };
}

/**
 * 为已 map 的条目批量挂上用户标签（仅 id/name，供列表展示）
 */
async function attachTagsToItems(userId, mappedItems) {
  const items = Array.isArray(mappedItems) ? mappedItems.filter(Boolean) : [];
  if (items.length === 0) return items;

  const idParams = { userId };
  const placeholders = items
    .map((it, i) => {
      idParams[`iid${i}`] = it.id;
      return `:iid${i}`;
    })
    .join(', ');

  const [rows] = await pool.execute(
    `SELECT
       it.item_id AS item_id,
       c.id AS id,
       c.name AS name
     FROM item_tags it
     INNER JOIN categories c ON c.id = it.category_id
     WHERE it.item_id IN (${placeholders})
       AND c.section = 'tag'
       AND c.user_id = :userId
     ORDER BY c.sort_order ASC, c.id ASC`,
    idParams,
  );

  const byItem = new Map();
  for (const row of rows) {
    const itemId = Number(row.item_id);
    if (!byItem.has(itemId)) byItem.set(itemId, []);
    byItem.get(itemId).push({
      id: Number(row.id),
      name: row.name,
    });
  }

  return items.map((it) => ({
    ...it,
    tags: byItem.get(it.id) || [],
  }));
}

async function getUncategorizedFolderId() {
  const [rows] = await pool.execute(
    `SELECT id FROM categories
     WHERE user_id = 0 AND section = 'folder' AND code = 'uncategorized'
     LIMIT 1`,
  );
  if (!rows[0]) {
    throw Object.assign(new Error('系统未分类不存在，请先执行数据库迁移'), {
      status: 500,
    });
  }
  return rows[0].id;
}

async function findByCanonical(userId, canonicalUrl) {
  const [rows] = await pool.execute(
    `SELECT * FROM items
     WHERE user_id = :userId
       AND canonical_url = :canonicalUrl
       AND deleted_at IS NULL
     LIMIT 1`,
    { userId, canonicalUrl },
  );
  return rows[0] || null;
}

/**
 * @param {{ includeDeleted?: boolean }} [opts]
 */
async function getByIdForUser(userId, itemId, opts = {}) {
  const includeDeleted = !!opts.includeDeleted;
  const [rows] = await pool.execute(
    `SELECT * FROM items
     WHERE id = :itemId AND user_id = :userId
       ${includeDeleted ? '' : 'AND deleted_at IS NULL'}
     LIMIT 1`,
    { itemId, userId },
  );
  const mapped = mapItem(rows[0] || null);
  if (!mapped) return null;
  const [withTags] = await attachTagsToItems(userId, [mapped]);
  return withTags;
}

/**
 * 创建条目：同步快速元信息 → 写库 → 触发异步正文解析
 */
async function createItem(userId, rawUrl) {
  const url = String(rawUrl || '').trim();
  let canonicalUrl = normalizeUrl(url);

  if (guideItemService.isGuideItem({ canonicalUrl })) {
    const seeded = await guideItemService.ensureForUser(userId);
    if (seeded?.id) {
      const item = await getByIdForUser(userId, seeded.id);
      return { item, existed: !seeded.created };
    }
  }

  let meta = null;
  const earlyPlatform = detectPlatform(canonicalUrl);

  // B 站 / 小红书 / 豆瓣：创建时展开短链并规范 canonical（CDN 不认错误 Referer）
  if (
    earlyPlatform === 'bilibili' ||
    earlyPlatform === 'xiaohongshu' ||
    earlyPlatform === 'douban'
  ) {
    try {
      meta = await fetchQuickMeta(canonicalUrl);
      const fixed = normalizeCanonicalForPlatform(
        earlyPlatform,
        meta.finalUrl,
        meta.adapterParsed?.pageUrl,
      );
      if (fixed) canonicalUrl = fixed;
    } catch (err) {
      meta = {
        platform: earlyPlatform,
        finalUrl: canonicalUrl,
        title: placeholderTitle(canonicalUrl),
        summary: null,
        coverImageUrl: null,
        blocked: false,
        html: null,
        fetchError: err.message,
      };
    }
  }

  const existing = await findByCanonical(userId, canonicalUrl);
  if (existing) {
    return { item: mapItem(existing), existed: true };
  }

  const usageService = require('./usageService');
  await usageService.assertItemQuota(userId);

  if (!meta) {
    try {
      meta = await fetchQuickMeta(canonicalUrl);
    } catch (err) {
      // 快速阶段失败仍入库，标题用域名占位，交给异步重试正文
      meta = {
        platform: detectPlatform(canonicalUrl),
        finalUrl: canonicalUrl,
        title: placeholderTitle(canonicalUrl),
        summary: null,
        coverImageUrl: null,
        blocked: false,
        html: null,
        fetchError: err.message,
      };
    }
  }

  const folderId = await getUncategorizedFolderId();
  const title = meta.title || placeholderTitle(canonicalUrl);

  const [result] = await pool.execute(
    `INSERT INTO items (
       user_id, url, canonical_url, title, summary, cover_image_url,
       platform, status, folder_id, is_unread
     ) VALUES (
       :userId, :url, :canonicalUrl, :title, :summary, :coverImageUrl,
       :platform, 'pending', :folderId, 1
     )`,
    {
      userId,
      url,
      canonicalUrl,
      title,
      summary: meta.summary || null,
      coverImageUrl: meta.coverImageUrl || null,
      platform: meta.platform || 'web',
      folderId,
    },
  );

  const itemId = result.insertId;

  // 异步正文解析；把阶段 1 HTML / 专项结果暂存，供 runContentParse 复用
  const { enqueueParse } = require('./parseQueue');
  if (meta.html) {
    _htmlCache.set(itemId, { html: meta.html, at: Date.now() });
  }
  if (meta.adapterParsed) {
    _parsedCache.set(itemId, { parsed: meta.adapterParsed, at: Date.now() });
  }
  enqueueParse(itemId);

  const item = await getByIdForUser(userId, itemId);
  return { item, existed: false };
}

/** itemId -> { html, at }，5 分钟过期 */
const _htmlCache = new Map();
/** itemId -> { parsed, at }，专项 API 结果缓存 */
const _parsedCache = new Map();

function takeCachedHtml(itemId) {
  const entry = _htmlCache.get(itemId);
  _htmlCache.delete(itemId);
  if (!entry) return null;
  if (Date.now() - entry.at > 5 * 60 * 1000) return null;
  return entry.html;
}

function takeCachedParsed(itemId) {
  const entry = _parsedCache.get(itemId);
  _parsedCache.delete(itemId);
  if (!entry) return null;
  if (Date.now() - entry.at > 5 * 60 * 1000) return null;
  return entry.parsed;
}

async function runContentParse(itemId) {
  const [rows] = await pool.execute(
    'SELECT * FROM items WHERE id = :itemId AND deleted_at IS NULL LIMIT 1',
    { itemId },
  );
  const row = rows[0];
  if (!row) return;

  // 适配器声明 fetchMode=client（如微信）：云端不抓正文，等本机回传 HTML
  if (prefersClientFetch(row.platform)) {
    await pool.execute(
      `UPDATE items SET status = 'pending', error_message = :errorMessage
       WHERE id = :itemId`,
      { itemId, errorMessage: NEED_CLIENT_FETCH },
    );
    return;
  }

  const cachedHtml = takeCachedHtml(itemId);
  const adapterParsed = takeCachedParsed(itemId);

  try {
    const parsed = await parseFullContent(
      resolveParseUrl(row.canonical_url, row.url),
      {
      platform: row.platform,
      existingSummary: row.summary,
      html: cachedHtml,
      adapterParsed,
    });

    if (parsed.ok) {
      const imageUrlsRaw = Array.isArray(parsed.imageUrls)
        ? parsed.imageUrls.filter(Boolean).slice(0, 30)
        : [];
      const persisted = await itemMediaOss.persistItemImages({
        platform: row.platform,
        userId: row.user_id,
        itemId,
        pageUrl:
          parsed.pageUrl ||
          resolveParseUrl(row.canonical_url, row.url),
        coverImageUrl: parsed.coverImageUrl || null,
        imageUrls: imageUrlsRaw,
      });
      const imageUrls = persisted.imageUrls;
      const coverImageUrl = persisted.coverImageUrl;
      const fixedCanonical = normalizeCanonicalForPlatform(
        row.platform,
        parsed.pageUrl,
        row.canonical_url,
        row.url,
      );
      const preserveUserContent = !!row.content_edited_at;
      const content = preserveUserContent ? row.content : parsed.content;
      const canonicalUrl = fixedCanonical || row.canonical_url;
      const mediaKind = itemMediaKind.resolveMediaKind({
        video_url: parsed.videoUrl || null,
        image_urls: imageUrls,
        content,
        platform: row.platform,
        canonical_url: canonicalUrl,
        url: row.url,
      });
      await pool.execute(
        `UPDATE items SET
           title = COALESCE(:title, title),
           summary = :summary,
           cover_image_url = COALESCE(:coverImageUrl, cover_image_url),
           image_urls = CAST(:imageUrls AS JSON),
           video_url = :videoUrl,
           media_kind = :mediaKind,
           content = :content,
           canonical_url = COALESCE(:canonicalUrl, canonical_url),
           status = 'success',
           error_message = NULL
         WHERE id = :itemId`,
        {
          itemId,
          title: parsed.title || null,
          summary: parsed.summary || null,
          coverImageUrl,
          imageUrls: JSON.stringify(imageUrls),
          videoUrl: parsed.videoUrl || null,
          mediaKind,
          content,
          canonicalUrl: fixedCanonical,
        },
      );
      require('./analyticsService').trackParseOutcome(row, {
        ok: true,
        via: 'server',
      });
      setImmediate(() => {
        require('./aiSuggestService')
          .maybeAutoTagAfterParse(row.user_id, itemId)
          .catch(() => {});
      });
      require('./itemEmbeddingService').scheduleIndexItem(row.user_id, itemId);
      require('./wiki/wikiIngestService').schedule(itemId);
      return;
    }

    if (parsed.blocked) {
      await pool.execute(
        `UPDATE items SET
           title = COALESCE(:title, title),
           summary = COALESCE(:summary, summary),
           cover_image_url = COALESCE(:coverImageUrl, cover_image_url),
           status = 'pending',
           error_message = :errorMessage
         WHERE id = :itemId`,
        {
          itemId,
          title: parsed.title || null,
          summary: parsed.summary || null,
          coverImageUrl: parsed.coverImageUrl || null,
          errorMessage: NEED_CLIENT_FETCH,
        },
      );
      return;
    }

    // B站：云端常 -412；改由本机调 view/playurl 回传（非 HTML 壳页）
    if (String(row.platform || '') === 'bilibili' && !parsed.ok) {
      await pool.execute(
        `UPDATE items SET
           title = COALESCE(:title, title),
           summary = COALESCE(:summary, summary),
           cover_image_url = COALESCE(:coverImageUrl, cover_image_url),
           status = 'pending',
           error_message = :errorMessage
         WHERE id = :itemId`,
        {
          itemId,
          title: parsed.title || null,
          summary: parsed.summary || null,
          coverImageUrl: parsed.coverImageUrl || null,
          errorMessage: NEED_CLIENT_FETCH,
        },
      );
      return;
    }

    // 云上壳页/空正文 → 本机抓 HTML。其它 server 专项 API 已失败时除外
    // （HTML 补不出 playurl，勿「伪成功」）。
    const adapter = getAdapter(row.platform);
    const serverFetchParsed =
      typeof adapter.fetchParsed === 'function' &&
      (adapter.fetchMode || 'server') === 'server';
    if (
      !serverFetchParsed &&
      (parsed.errorMessage === '未能提取到可读正文' ||
        (!parsed.content &&
          !(parsed.imageUrls && parsed.imageUrls.length) &&
          !parsed.videoUrl))
    ) {
      await pool.execute(
        `UPDATE items SET
           title = COALESCE(:title, title),
           summary = COALESCE(:summary, summary),
           cover_image_url = COALESCE(:coverImageUrl, cover_image_url),
           status = 'pending',
           error_message = :errorMessage
         WHERE id = :itemId`,
        {
          itemId,
          title: parsed.title || null,
          summary: parsed.summary || null,
          coverImageUrl: parsed.coverImageUrl || null,
          errorMessage: NEED_CLIENT_FETCH,
        },
      );
      return;
    }

    await pool.execute(
      `UPDATE items SET
         title = COALESCE(:title, title),
         summary = COALESCE(:summary, summary),
         cover_image_url = COALESCE(:coverImageUrl, cover_image_url),
         status = 'failed',
         error_message = :errorMessage
       WHERE id = :itemId`,
      {
        itemId,
        title: parsed.title || null,
        summary: parsed.summary || null,
        coverImageUrl: parsed.coverImageUrl || null,
        errorMessage: parsed.errorMessage || '解析失败',
      },
    );
    require('./analyticsService').trackParseOutcome(row, {
      ok: false,
      errorMessage: parsed.errorMessage || '解析失败',
      via: 'server',
    });
  } catch (err) {
    await pool.execute(
      `UPDATE items SET status = 'failed', error_message = :errorMessage
       WHERE id = :itemId`,
      {
        itemId,
        errorMessage: (err.message || '解析失败').slice(0, 500),
      },
    );
    require('./analyticsService').trackParseOutcome(row, {
      ok: false,
      errorMessage: err.message || '解析失败',
      via: 'server',
    });
  }
}

/** 客户端上报 HTML，服务端只负责抽取正文（不再向源站请求） */
async function parseWithClientHtml(userId, itemId, html) {
  const item = await getByIdForUser(userId, itemId);
  if (!item) {
    throw Object.assign(new Error('条目不存在'), { status: 404 });
  }
  const raw = typeof html === 'string' ? html : '';
  if (raw.trim().length < 80) {
    throw Object.assign(new Error('页面内容过短'), { status: 400 });
  }
  if (raw.length > 8 * 1024 * 1024) {
    throw Object.assign(new Error('页面内容过大'), { status: 400 });
  }

  // B站请走 parseWithClientAdapter（本机 API）；HTML 抽不出 playurl
  if (String(item.platform || '') === 'bilibili') {
    throw Object.assign(
      new Error('B站请使用本机专项解析回传'),
      { status: 400 },
    );
  }

  const parsed = await parseFullContent(
    resolveParseUrl(item.canonicalUrl, item.url),
    {
      platform: item.platform,
      existingSummary: item.summary,
      html: raw,
      preferProvidedHtml: true,
    },
  );

  if (parsed.ok) {
    const imageUrlsRaw = Array.isArray(parsed.imageUrls)
      ? parsed.imageUrls.filter(Boolean).slice(0, 30)
      : [];
    const persisted = await itemMediaOss.persistItemImages({
      platform: item.platform,
      userId,
      itemId,
      pageUrl:
        parsed.pageUrl ||
        resolveParseUrl(item.canonicalUrl, item.url),
      coverImageUrl: parsed.coverImageUrl || null,
      imageUrls: imageUrlsRaw,
    });
    const imageUrls = persisted.imageUrls;
    const coverImageUrl = persisted.coverImageUrl;
    const mediaKind = itemMediaKind.resolveMediaKind({
      video_url: parsed.videoUrl || null,
      image_urls: imageUrls,
      content: parsed.content,
      platform: item.platform,
      canonical_url: item.canonicalUrl,
      url: item.url,
    });
    await pool.execute(
      `UPDATE items SET
         title = COALESCE(:title, title),
         summary = :summary,
         cover_image_url = COALESCE(:coverImageUrl, cover_image_url),
         image_urls = CAST(:imageUrls AS JSON),
         video_url = :videoUrl,
         media_kind = :mediaKind,
         content = :content,
         status = 'success',
         error_message = NULL
       WHERE id = :itemId AND user_id = :userId`,
      {
        itemId,
        userId,
        title: parsed.title || null,
        summary: parsed.summary || null,
        coverImageUrl,
        imageUrls: JSON.stringify(imageUrls),
        videoUrl: parsed.videoUrl || null,
        mediaKind,
        content: parsed.content,
      },
    );
    require('./analyticsService').trackParseOutcome(
      {
        id: itemId,
        user_id: userId,
        platform: item.platform,
        created_at: item.createdAt,
      },
      { ok: true, via: 'client_html' },
    );
    setImmediate(() => {
      require('./aiSuggestService')
        .maybeAutoTagAfterParse(userId, itemId)
        .catch(() => {});
    });
    require('./itemEmbeddingService').scheduleIndexItem(userId, itemId);
    require('./wiki/wikiIngestService').schedule(itemId);
    return getByIdForUser(userId, itemId);
  }

  await pool.execute(
    `UPDATE items SET
       title = COALESCE(:title, title),
       summary = COALESCE(:summary, summary),
       cover_image_url = COALESCE(:coverImageUrl, cover_image_url),
       status = 'failed',
       error_message = :errorMessage
     WHERE id = :itemId AND user_id = :userId`,
    {
      itemId,
      userId,
      title: parsed.title || null,
      summary: parsed.summary || null,
      coverImageUrl: parsed.coverImageUrl || null,
      errorMessage: parsed.errorMessage || '解析失败',
    },
  );
  require('./analyticsService').trackParseOutcome(
    {
      id: itemId,
      user_id: userId,
      platform: item.platform,
      created_at: item.createdAt,
    },
    {
      ok: false,
      errorMessage: parsed.errorMessage || '解析失败',
      via: 'client_html',
    },
  );
  return getByIdForUser(userId, itemId);
}

/**
 * 本机专项解析结果回传（B站 view+playurl）。
 * body 字段与 adapter fetchParsed 对齐。
 */
async function parseWithClientAdapter(userId, itemId, body = {}) {
  const item = await getByIdForUser(userId, itemId);
  if (!item) {
    throw Object.assign(new Error('条目不存在'), { status: 404 });
  }
  if (String(item.platform || '') !== 'bilibili') {
    throw Object.assign(new Error('该平台不支持本机专项回传'), {
      status: 400,
    });
  }

  const videoUrl = String(body.videoUrl || '').trim();
  const ok = body.ok === true && /^https?:\/\//i.test(videoUrl);
  if (!ok) {
    const errMsg =
      String(body.errorMessage || '').trim() ||
      '本机未能获取 B站 播放地址';
    await pool.execute(
      `UPDATE items SET
         title = COALESCE(:title, title),
         summary = COALESCE(:summary, summary),
         cover_image_url = COALESCE(:coverImageUrl, cover_image_url),
         status = 'failed',
         error_message = :errorMessage
       WHERE id = :itemId AND user_id = :userId`,
      {
        itemId,
        userId,
        title: body.title ? String(body.title).slice(0, 500) : null,
        summary: body.summary ? String(body.summary).slice(0, 500) : null,
        coverImageUrl: body.coverImageUrl
          ? String(body.coverImageUrl).slice(0, 2000)
          : null,
        errorMessage: errMsg.slice(0, 500),
      },
    );
    require('./analyticsService').trackParseOutcome(
      {
        id: itemId,
        user_id: userId,
        platform: item.platform,
        created_at: item.createdAt,
      },
      { ok: false, errorMessage: errMsg, via: 'client_adapter' },
    );
    return getByIdForUser(userId, itemId);
  }

  const pageUrl = body.pageUrl ? String(body.pageUrl).trim() : null;
  const content =
    typeof body.content === 'string' && body.content.trim()
      ? body.content
      : item.content;
  const imageUrlsRaw = Array.isArray(body.imageUrls)
    ? body.imageUrls.filter(Boolean).map(String).slice(0, 30)
    : [];
  const persisted = await itemMediaOss.persistItemImages({
    platform: item.platform,
    userId,
    itemId,
    pageUrl: pageUrl || resolveParseUrl(item.canonicalUrl, item.url),
    coverImageUrl: body.coverImageUrl
      ? String(body.coverImageUrl).slice(0, 2000)
      : null,
    imageUrls: imageUrlsRaw,
  });
  const fixedCanonical = normalizeCanonicalForPlatform(
    item.platform,
    pageUrl,
    item.canonicalUrl,
    item.url,
  );
  const canonicalUrl = fixedCanonical || item.canonicalUrl;
  const mediaKind = itemMediaKind.resolveMediaKind({
    video_url: videoUrl,
    image_urls: persisted.imageUrls,
    content,
    platform: item.platform,
    canonical_url: canonicalUrl,
    url: item.url,
  });

  await pool.execute(
    `UPDATE items SET
       title = COALESCE(:title, title),
       summary = :summary,
       cover_image_url = COALESCE(:coverImageUrl, cover_image_url),
       image_urls = CAST(:imageUrls AS JSON),
       video_url = :videoUrl,
       media_kind = :mediaKind,
       content = :content,
       canonical_url = COALESCE(:canonicalUrl, canonical_url),
       status = 'success',
       error_message = NULL
     WHERE id = :itemId AND user_id = :userId`,
    {
      itemId,
      userId,
      title: body.title ? String(body.title).slice(0, 500) : null,
      summary: body.summary ? String(body.summary).slice(0, 500) : null,
      coverImageUrl: persisted.coverImageUrl,
      imageUrls: JSON.stringify(persisted.imageUrls),
      videoUrl,
      mediaKind,
      content,
      canonicalUrl: fixedCanonical,
    },
  );
  require('./analyticsService').trackParseOutcome(
    {
      id: itemId,
      user_id: userId,
      platform: item.platform,
      created_at: item.createdAt,
    },
    { ok: true, via: 'client_adapter' },
  );
  setImmediate(() => {
    require('./aiSuggestService')
      .maybeAutoTagAfterParse(userId, itemId)
      .catch(() => {});
  });
  require('./itemEmbeddingService').scheduleIndexItem(userId, itemId);
  require('./wiki/wikiIngestService').schedule(itemId);
  return getByIdForUser(userId, itemId);
}

async function reparseItem(userId, itemId, { forceOverwrite = false } = {}) {
  const existing = await getByIdForUser(userId, itemId);
  if (!existing) {
    throw Object.assign(new Error('条目不存在'), { status: 404 });
  }
  if (guideItemService.isGuideItem(existing)) {
    if (existing.contentEditedAt && !forceOverwrite) {
      throw Object.assign(
        new Error('正文已手工修改，重新解析将覆盖您的编辑'),
        { status: 409, code: 'CONTENT_USER_EDITED' },
      );
    }
    await guideItemService.syncGuideItemFields(itemId);
    return getByIdForUser(userId, itemId);
  }

  const [rows] = await pool.execute(
    `SELECT content_edited_at FROM items
     WHERE id = :itemId AND user_id = :userId AND deleted_at IS NULL
     LIMIT 1`,
    { itemId, userId },
  );
  const row = rows[0];
  if (!row) {
    throw Object.assign(new Error('条目不存在'), { status: 404 });
  }
  if (row.content_edited_at && !forceOverwrite) {
    throw Object.assign(
      new Error('正文已手工修改，重新解析将覆盖您的编辑'),
      { status: 409, code: 'CONTENT_USER_EDITED' },
    );
  }

  await pool.execute(
    `UPDATE items
     SET status = 'pending',
         error_message = NULL,
         content_edited_at = NULL
     WHERE id = :itemId AND user_id = :userId`,
    { itemId, userId },
  );

  const { enqueueParse } = require('./parseQueue');
  enqueueParse(itemId);

  return getByIdForUser(userId, itemId);
}

/**
 * 刷新易过期的 CDN 播放直链（B站顶栏、头条正文内嵌等）。
 * 会重跑该平台专项抓取，更新 video_url 与正文里的播放地址。
 */
async function refreshItemVideo(userId, itemId) {
  const item = await getByIdForUser(userId, itemId);
  if (!item) {
    throw Object.assign(new Error('条目不存在'), { status: 404 });
  }

  const adapter = getAdapter(item.platform);
  const target = resolveParseUrl(item.canonicalUrl, item.url);
  let parsed;
  if (typeof adapter.fetchParsed === 'function') {
    parsed = await adapter.fetchParsed(target);
  } else {
    parsed = await parseFullContent(target, { platform: item.platform });
  }
  const hasInlineVideo =
    typeof parsed.content === 'string' && /(?:^|\n)\s*!v\[/m.test(parsed.content);
  if (!parsed?.ok || (!parsed.videoUrl && !hasInlineVideo)) {
    throw Object.assign(
      new Error(parsed?.errorMessage || '未能获取到新的视频链接'),
      { status: 502 },
    );
  }

  const [rows] = await pool.execute(
    `SELECT content_edited_at FROM items
     WHERE id = :itemId AND user_id = :userId AND deleted_at IS NULL
     LIMIT 1`,
    { itemId, userId },
  );
  const preserveUserContent = !!rows[0]?.content_edited_at;
  const nextContent = preserveUserContent
    ? item.content
    : parsed.content || item.content;
  const nextCanonical =
    normalizeCanonicalForPlatform(
      item.platform,
      parsed.pageUrl,
      item.canonicalUrl,
      item.url,
    ) || item.canonicalUrl;
  const persisted = await itemMediaOss.persistItemImages({
    platform: item.platform,
    userId,
    itemId,
    pageUrl: parsed.pageUrl || nextCanonical || item.url,
    coverImageUrl: parsed.coverImageUrl || null,
    imageUrls: Array.isArray(parsed.imageUrls)
      ? parsed.imageUrls.filter(Boolean).slice(0, 30)
      : item.imageUrls || [],
  });
  const mediaKind = itemMediaKind.resolveMediaKind({
    video_url: parsed.videoUrl || null,
    image_urls: persisted.imageUrls.length
      ? persisted.imageUrls
      : item.imageUrls,
    content: nextContent,
    platform: item.platform,
    canonical_url: nextCanonical,
    url: item.url,
  });

  await pool.execute(
    `UPDATE items
     SET video_url = :videoUrl,
         media_kind = :mediaKind,
         content = COALESCE(:content, content),
         cover_image_url = COALESCE(:coverImageUrl, cover_image_url),
         image_urls = COALESCE(CAST(:imageUrls AS JSON), image_urls),
         canonical_url = COALESCE(:canonicalUrl, canonical_url),
         updated_at = CURRENT_TIMESTAMP
     WHERE id = :itemId AND user_id = :userId`,
    {
      itemId,
      userId,
      videoUrl: parsed.videoUrl || null,
      mediaKind,
      content: preserveUserContent ? null : parsed.content || null,
      coverImageUrl: persisted.coverImageUrl || null,
      imageUrls: persisted.imageUrls.length
        ? JSON.stringify(persisted.imageUrls)
        : null,
      canonicalUrl: normalizeCanonicalForPlatform(
        item.platform,
        parsed.pageUrl,
        item.canonicalUrl,
        item.url,
      ),
    },
  );

  return getByIdForUser(userId, itemId);
}

async function getParseStatus(userId, itemId) {
  const [rows] = await pool.execute(
    `SELECT id, status, title, updated_at, error_message, url, canonical_url, platform
     FROM items
     WHERE id = :itemId AND user_id = :userId AND deleted_at IS NULL
     LIMIT 1`,
    { itemId, userId },
  );
  const row = rows[0];
  if (!row) {
    throw Object.assign(new Error('条目不存在'), { status: 404 });
  }
  const needsClientFetch =
    row.error_message === NEED_CLIENT_FETCH ||
    (row.status === 'pending' && prefersClientFetch(row.platform));
  return {
    id: row.id,
    status: row.status,
    title: row.title,
    updatedAt: row.updated_at,
    errorMessage:
      row.error_message === NEED_CLIENT_FETCH ? null : row.error_message,
    needsClientFetch,
    url: row.canonical_url || row.url,
    platform: row.platform,
  };
}

/** 待客户端抓取的 pending 条目（快捷指令后台入库后补齐） */
async function listNeedsClientFetch(userId, { limit = 20 } = {}) {
  const safeLimit = Math.min(Math.max(Number(limit) || 20, 1), 50);
  const clientPlatforms = listClientFetchPlatformIds();
  const platformClause =
    clientPlatforms.length > 0
      ? `OR platform IN (${clientPlatforms.map(() => '?').join(', ')})`
      : '';
  const [rows] = await pool.query(
    `SELECT id, title, url, canonical_url, platform, status, error_message, updated_at
     FROM items
     WHERE user_id = ?
       AND deleted_at IS NULL
       AND status = 'pending'
       AND (
         error_message = ?
         ${platformClause}
       )
     ORDER BY updated_at ASC
     LIMIT ${safeLimit}`,
    [userId, NEED_CLIENT_FETCH, ...clientPlatforms],
  );
  return rows.map((row) => ({
    id: row.id,
    title: row.title,
    url: row.canonical_url || row.url,
    platform: row.platform,
    status: row.status,
    updatedAt: row.updated_at,
  }));
}

const systemFilterService = require('./systemFilterService');

async function listBySystemFilter(userId, code, options = {}) {
  const result = await systemFilterService.listItemsBySystemFilter(
    userId,
    code,
    options,
  );
  const items = await attachTagsToItems(
    userId,
    result.items.map(mapItem),
  );
  return {
    ...result,
    items,
  };
}

/** 进入阅读：标为已读并更新最近阅读时间 */
async function markAsRead(userId, itemId) {
  const existing = await getByIdForUser(userId, itemId);
  if (!existing) {
    throw Object.assign(new Error('条目不存在'), { status: 404 });
  }
  await pool.execute(
    `UPDATE items
     SET is_unread = 0, last_read_at = CURRENT_TIMESTAMP(3)
     WHERE id = :itemId AND user_id = :userId AND deleted_at IS NULL`,
    { itemId, userId },
  );
  return getByIdForUser(userId, itemId);
}

/** 标回未读（保留 last_read_at，最近阅读仍可见） */
async function markAsUnread(userId, itemId) {
  const existing = await getByIdForUser(userId, itemId);
  if (!existing) {
    throw Object.assign(new Error('条目不存在'), { status: 404 });
  }
  await pool.execute(
    `UPDATE items
     SET is_unread = 1
     WHERE id = :itemId AND user_id = :userId AND deleted_at IS NULL`,
    { itemId, userId },
  );
  return getByIdForUser(userId, itemId);
}

/** 切换星标 */
async function setStarred(userId, itemId, starred) {
  const existing = await getByIdForUser(userId, itemId);
  if (!existing) {
    throw Object.assign(new Error('条目不存在'), { status: 404 });
  }
  await pool.execute(
    `UPDATE items
     SET is_starred = :starred
     WHERE id = :itemId AND user_id = :userId AND deleted_at IS NULL`,
    { itemId, userId, starred: starred ? 1 : 0 },
  );
  return getByIdForUser(userId, itemId);
}

/** 更新备注 */
async function updateNote(userId, itemId, note) {
  const existing = await getByIdForUser(userId, itemId);
  if (!existing) {
    throw Object.assign(new Error('条目不存在'), { status: 404 });
  }
  const value = note == null ? null : String(note).trim().slice(0, 5000);
  await pool.execute(
    `UPDATE items SET note = :note
     WHERE id = :itemId AND user_id = :userId AND deleted_at IS NULL`,
    { itemId, userId, note: value || null },
  );
  return getByIdForUser(userId, itemId);
}

const CONTENT_MAX_LEN = 512000;
const TITLE_MAX_LEN = 500;

/** 用户手工修改标题 */
async function updateTitle(userId, itemId, title) {
  const existing = await getByIdForUser(userId, itemId);
  if (!existing) {
    throw Object.assign(new Error('条目不存在'), { status: 404 });
  }
  const value = String(title ?? '').trim().slice(0, TITLE_MAX_LEN);
  if (!value) {
    throw Object.assign(new Error('标题不能为空'), { status: 400 });
  }
  await pool.execute(
    `UPDATE items
     SET title = :title,
         updated_at = CURRENT_TIMESTAMP(3)
     WHERE id = :itemId AND user_id = :userId AND deleted_at IS NULL`,
    { itemId, userId, title: value },
  );
  require('./itemEmbeddingService').scheduleIndexItem(userId, itemId);
  require('./wiki/wikiIngestService').schedule(itemId);
  return getByIdForUser(userId, itemId);
}

/** 用户手工更新正文（Markdown 原文）；保留已有 AI 标签/思维导图（微调场景） */
async function updateContent(userId, itemId, content) {
  const existing = await getByIdForUser(userId, itemId);
  if (!existing) {
    throw Object.assign(new Error('条目不存在'), { status: 404 });
  }
  const value =
    content == null ? null : String(content).slice(0, CONTENT_MAX_LEN);
  const mediaKind = itemMediaKind.resolveMediaKind({
    video_url: existing.videoUrl,
    image_urls: existing.imageUrls,
    content: value,
    platform: existing.platform,
    canonical_url: existing.canonicalUrl,
    url: existing.url,
  });
  await pool.execute(
    `UPDATE items
     SET content = :content,
         media_kind = :mediaKind,
         content_edited_at = CURRENT_TIMESTAMP(3),
         updated_at = CURRENT_TIMESTAMP(3)
     WHERE id = :itemId AND user_id = :userId AND deleted_at IS NULL`,
    { itemId, userId, content: value, mediaKind },
  );
  require('./itemEmbeddingService').scheduleIndexItem(userId, itemId);
  require('./wiki/wikiIngestService').schedule(itemId);
  return getByIdForUser(userId, itemId);
}

/** 移动到收藏夹 */
async function moveToFolder(userId, itemId, folderId) {
  const existing = await getByIdForUser(userId, itemId);
  if (!existing) {
    throw Object.assign(new Error('条目不存在'), { status: 404 });
  }
  const [folders] = await pool.execute(
    `SELECT id FROM categories
     WHERE id = :folderId AND section = 'folder'
       AND (user_id = :userId OR (user_id = 0 AND is_system = 1))
     LIMIT 1`,
    { folderId, userId },
  );
  if (!folders[0]) {
    throw Object.assign(new Error('收藏夹不存在'), { status: 404 });
  }
  await pool.execute(
    `UPDATE items SET folder_id = :folderId
     WHERE id = :itemId AND user_id = :userId AND deleted_at IS NULL`,
    { itemId, userId, folderId },
  );
  return getByIdForUser(userId, itemId);
}

/** 永久删除条目 */
async function deleteItem(userId, itemId) {
  const existing = await getByIdForUser(userId, itemId);
  if (!existing) {
    throw Object.assign(new Error('条目不存在'), { status: 404 });
  }
  if (guideItemService.isGuideItem(existing)) {
    throw Object.assign(new Error('使用指引不可删除'), { status: 403 });
  }
  await pool.execute(
    `DELETE FROM items
     WHERE id = :itemId AND user_id = :userId`,
    { itemId, userId },
  );
  return { id: itemId, deleted: true };
}

const BATCH_DELETE_MAX = 100;

/**
 * 批量永久删除。使用指引跳过；不存在的 id 忽略。
 * @returns {{ deletedIds: number[], skippedGuideIds: number[], deletedCount: number }}
 */
async function deleteItems(userId, rawIds) {
  const uniqueIds = [
    ...new Set(
      (Array.isArray(rawIds) ? rawIds : [])
        .map((id) => Number(id))
        .filter((id) => Number.isInteger(id) && id > 0),
    ),
  ];
  if (uniqueIds.length === 0) {
    throw Object.assign(new Error('请选择要删除的条目'), { status: 400 });
  }
  if (uniqueIds.length > BATCH_DELETE_MAX) {
    throw Object.assign(new Error(`一次最多删除 ${BATCH_DELETE_MAX} 条`), {
      status: 400,
    });
  }

  const idParams = { userId };
  const placeholders = uniqueIds
    .map((id, i) => {
      idParams[`iid${i}`] = id;
      return `:iid${i}`;
    })
    .join(', ');

  const [rows] = await pool.execute(
    `SELECT id, platform, canonical_url
     FROM items
     WHERE user_id = :userId AND id IN (${placeholders})`,
    idParams,
  );

  const skippedGuideIds = [];
  const deletableIds = [];
  for (const row of rows) {
    if (guideItemService.isGuideItem(row)) {
      skippedGuideIds.push(row.id);
    } else {
      deletableIds.push(row.id);
    }
  }

  if (deletableIds.length > 0) {
    const delParams = { userId };
    const delPlaceholders = deletableIds
      .map((id, i) => {
        delParams[`did${i}`] = id;
        return `:did${i}`;
      })
      .join(', ');
    await pool.execute(
      `DELETE FROM items
       WHERE user_id = :userId AND id IN (${delPlaceholders})`,
      delParams,
    );
  }

  return {
    deletedIds: deletableIds,
    skippedGuideIds,
    deletedCount: deletableIds.length,
  };
}

/** 条目当前标签 */
async function listItemTags(userId, itemId) {
  const existing = await getByIdForUser(userId, itemId);
  if (!existing) {
    throw Object.assign(new Error('条目不存在'), { status: 404 });
  }
  const [rows] = await pool.execute(
    `SELECT c.id, c.name, c.code, c.is_system, c.sort_order, c.created_at, c.updated_at
     FROM item_tags it
     INNER JOIN categories c ON c.id = it.category_id
     INNER JOIN items i ON i.id = it.item_id
     WHERE it.item_id = :itemId
       AND i.user_id = :userId
       AND c.section = 'tag'
       AND c.is_system = 0
     ORDER BY c.sort_order ASC, c.id ASC`,
    { itemId, userId },
  );
  return rows.map((row) => ({
    id: row.id,
    name: row.name,
    code: row.code,
    isSystem: !!row.is_system,
    sortOrder: row.sort_order,
    itemCount: 0,
    createdAt: row.created_at,
    updatedAt: row.updated_at,
  }));
}

/** 覆盖设置条目标签（仅用户自建标签 id） */
async function setItemTags(userId, itemId, tagIds) {
  const existing = await getByIdForUser(userId, itemId);
  if (!existing) {
    throw Object.assign(new Error('条目不存在'), { status: 404 });
  }
  const ids = [...new Set((tagIds || []).map((n) => Number(n)).filter((n) => n > 0))];

  if (ids.length) {
    for (const tagId of ids) {
      const [owned] = await pool.execute(
        `SELECT id FROM categories
         WHERE id = :tagId AND section = 'tag'
           AND user_id = :userId AND is_system = 0
         LIMIT 1`,
        { tagId, userId },
      );
      if (!owned[0]) {
        throw Object.assign(new Error('包含无效标签'), { status: 400 });
      }
    }
  }

  const conn = await pool.getConnection();
  try {
    await conn.beginTransaction();
    await conn.execute(`DELETE FROM item_tags WHERE item_id = :itemId`, { itemId });
    for (const tagId of ids) {
      await conn.execute(
        `INSERT INTO item_tags (item_id, category_id) VALUES (:itemId, :tagId)`,
        { itemId, tagId },
      );
    }
    await conn.commit();
  } catch (err) {
    await conn.rollback();
    throw err;
  } finally {
    conn.release();
  }

  return listItemTags(userId, itemId);
}

function sleep(ms) {
  return new Promise((resolve) => setTimeout(resolve, ms));
}

/** Fun-ASR 直拉防盗链 CDN 常见失败码 */
function isAsrHotlinkForbidden(errorMessage) {
  const s = String(errorMessage || '').toUpperCase();
  return (
    s.includes('FILE_402') ||
    s.includes('FILE_403') ||
    s.includes('FILE_402_FORBIDDEN') ||
    s.includes('FILE_403_FORBIDDEN')
  );
}

async function listTranscriptTargetsForUser(userId, itemId) {
  const [rows] = await pool.execute(
    `SELECT * FROM items
     WHERE id = :itemId AND user_id = :userId AND deleted_at IS NULL
     LIMIT 1`,
    { itemId, userId },
  );
  const row = rows[0];
  if (!row) {
    throw Object.assign(new Error('条目不存在'), { status: 404 });
  }
  return {
    id: row.id,
    targets: transcriptSegments.listTranscriptTargets(row),
  };
}

/**
 * 用户触发：按 segmentKey 提交阿里云录音文件识别。
 * 已有任一段 pending 时拒绝（409）。
 */
async function beginTranscriptSegment(
  userId,
  itemId,
  segmentKey,
  { force = false, mediaUrl: clientMediaUrl } = {},
) {
  const aliyunAsr = require('./aliyunAsr');
  const { enqueueTranscript } = require('./transcriptQueue');

  if (!aliyunAsr.isConfigured()) {
    throw Object.assign(
      new Error('语音转写未配置：请设置 DASHSCOPE_API_KEY'),
      { status: 503 },
    );
  }

  const usageService = require('./usageService');
  await usageService.assertPlanFeatureForUser(userId, 'transcript');
  await usageService.assertTranscriptQuota(userId);

  const key = String(segmentKey || '').trim();
  if (!key) {
    throw Object.assign(new Error('缺少 segmentKey'), { status: 400 });
  }

  const [rows] = await pool.execute(
    `SELECT * FROM items
     WHERE id = :itemId AND user_id = :userId AND deleted_at IS NULL
     LIMIT 1`,
    { itemId, userId },
  );
  const row = rows[0];
  if (!row) {
    throw Object.assign(new Error('条目不存在'), { status: 404 });
  }

  const targets = transcriptSegments.listTranscriptTargets(row);
  const target = targets.find((t) => t.segmentKey === key);
  if (!target) {
    throw Object.assign(new Error('无效的转写对象'), { status: 400 });
  }

  let segments = transcriptSegments.parseSegments(row.transcript_segments);
  if (transcriptSegments.hasPendingSegment(segments)) {
    throw Object.assign(new Error('请等当前转写完成'), { status: 409 });
  }

  const cur = transcriptSegments.normalizeSegment(segments[key]);
  if (cur.status === 'success' && String(cur.text || '').trim() && !force) {
    throw Object.assign(new Error('该段已有文稿，无需重复转写'), { status: 409 });
  }

  const mediaUrl = transcriptSegments.resolveMediaUrlForSegment(
    row,
    key,
    clientMediaUrl,
  );
  if (!mediaUrl) {
    throw Object.assign(
      new Error('该段没有可转写的音视频直链，请先刷新视频'),
      { status: 400 },
    );
  }

  segments = transcriptSegments.setSegment(segments, key, {
    status: 'pending',
    text: null,
    cues: [],
    error: null,
    taskId: null,
    mediaUrl,
    transcribedAt: null,
    phase: 'queued',
    phaseLabel: '排队等待中',
    phaseHint: '即将开始准备音视频并提交识别',
    phaseAt: new Date().toISOString(),
    mediaDurationSec: null,
  });

  await pool.execute(
    `UPDATE items
     SET transcript_segments = :segments,
         updated_at = CURRENT_TIMESTAMP(3)
     WHERE id = :itemId AND user_id = :userId`,
    { itemId, userId, segments: JSON.stringify(segments) },
  );

  enqueueTranscript(itemId);
  return getByIdForUser(userId, itemId);
}

async function requestTranscript(
  userId,
  itemId,
  { segmentKey, force = false, mediaUrl: clientMediaUrl } = {},
) {
  return beginTranscriptSegment(userId, itemId, segmentKey, {
    force,
    mediaUrl: clientMediaUrl,
  });
}

async function getTranscriptStatus(userId, itemId) {
  const [rows] = await pool.execute(
    `SELECT id, transcript_segments, updated_at
     FROM items
     WHERE id = :itemId AND user_id = :userId AND deleted_at IS NULL
     LIMIT 1`,
    { itemId, userId },
  );
  const row = rows[0];
  if (!row) {
    throw Object.assign(new Error('条目不存在'), { status: 404 });
  }
  const segments = transcriptSegments.parseSegments(row.transcript_segments);
  const pendingSegmentKey = transcriptSegments.findPendingSegmentKey(segments);
  return {
    id: row.id,
    segments: transcriptSegments.mapSegmentsForApi(segments),
    pendingSegmentKey,
    hasPending: pendingSegmentKey != null,
    updatedAt: row.updated_at,
  };
}

async function saveTranscriptSegments(itemId, segments) {
  await pool.execute(
    `UPDATE items
     SET transcript_segments = :segments, updated_at = CURRENT_TIMESTAMP(3)
     WHERE id = :itemId`,
    { itemId, segments: JSON.stringify(segments) },
  );
}

/**
 * 队列执行：对 pending 段提交 FileTrans → 轮询 → 写回该段。
 * 日志含分阶段耗时：download / upload / submit / poll / total。
 * pending 期间写入 phase / phaseLabel 供 App 轮询展示。
 */
async function runTranscriptJob(itemId) {
  const aliyunAsr = require('./aliyunAsr');
  const transcriptMediaOss = require('./transcriptMediaOss');
  const analyticsService = require('./analyticsService');
  const jobT0 = Date.now();
  const [rows] = await pool.execute(
    `SELECT * FROM items WHERE id = :itemId AND deleted_at IS NULL LIMIT 1`,
    { itemId },
  );
  const row = rows[0];
  if (!row) return;

  let segments = transcriptSegments.parseSegments(row.transcript_segments);
  const segmentKey = transcriptSegments.findPendingSegmentKey(segments);
  if (!segmentKey) return;

  const seg = transcriptSegments.normalizeSegment(segments[segmentKey]);
  const mediaUrl = seg.mediaUrl;
  if (!mediaUrl) {
    segments = transcriptSegments.setSegment(segments, segmentKey, {
      status: 'failed',
      error: '没有可转写的音视频直链',
      ...clearTranscriptPhaseFields(),
    });
    await saveTranscriptSegments(itemId, segments);
    analyticsService.trackTranscriptOutcome(row, segmentKey, {
      ok: false,
      errorMessage: '没有可转写的音视频直链',
    });
    return;
  }

  let taskId = seg.taskId;
  let ossKeyToDelete = null;
  let viaOss = false;
  let forceOss = false;
  let ossForbiddenRetried = false;
  let downloadMs = 0;
  let uploadMs = 0;
  let submitMs = 0;
  let pollMs = 0;
  let pollAttempts = 0;
  let lastStatus = '';
  let probedDurationSec =
    seg.mediaDurationSec != null && Number(seg.mediaDurationSec) > 0
      ? Number(seg.mediaDurationSec)
      : null;
  const pageUrl = row.canonical_url || row.url;

  const persistPhase = async (phase, phaseLabel, meta = {}) => {
    const prev = transcriptSegments.normalizeSegment(segments[segmentKey]);
    const phaseChanged = prev.phase !== phase;
    const patch = {
      phase,
      phaseLabel,
      phaseHint:
        meta.phaseHint != null
          ? meta.phaseHint
          : defaultTranscriptPhaseHint(phase),
    };
    // 同阶段只刷新文案时保留 phaseAt，避免「已等待」被重置
    if (phaseChanged || !prev.phaseAt) {
      patch.phaseAt = new Date().toISOString();
    }
    if (
      meta.mediaDurationSec != null &&
      Number.isFinite(Number(meta.mediaDurationSec)) &&
      Number(meta.mediaDurationSec) > 0
    ) {
      patch.mediaDurationSec = Number(meta.mediaDurationSec);
      probedDurationSec = Number(meta.mediaDurationSec);
    }
    segments = transcriptSegments.setSegment(segments, segmentKey, patch);
    await saveTranscriptSegments(itemId, segments);
  };

  console.log(
    `[runTranscriptJob] start item=${itemId} segment=${segmentKey} ` +
      `platform=${row.platform} viaOssHint=${transcriptMediaOss.needsOssProxy(mediaUrl, {
        platform: row.platform,
        pageUrl,
      })} ` +
      `mediaHost=${safeMediaHost(mediaUrl)}`,
  );

  try {
    const maxAttempts = 180;
    const intervalMs = 10000;
    let pollT0 = Date.now();
    let lastPhase = '';
    let lastWaitBucket = -1;
    let pollIndex = 0;

    while (pollIndex < maxAttempts) {
      if (!taskId) {
        const resolveT0 = Date.now();
        const resolved = await transcriptMediaOss.resolveAsrFileLink({
          mediaUrl,
          pageUrl,
          itemId,
          segmentKey,
          userId: row.user_id,
          platform: row.platform,
          forceOss,
          onPhase: persistPhase,
        });
        viaOss = !!resolved.viaOss;
        downloadMs = resolved.downloadMs || 0;
        uploadMs = resolved.uploadMs || 0;
        ossKeyToDelete = resolved.ossKey;
        if (
          resolved.durationSec != null &&
          Number.isFinite(Number(resolved.durationSec))
        ) {
          probedDurationSec = Number(resolved.durationSec);
        }
        console.log(
          `[runTranscriptJob] file_link ready item=${itemId} viaOss=${viaOss} ` +
            `forceOss=${!!forceOss} resolveMs=${Date.now() - resolveT0} ` +
            `downloadMs=${downloadMs} uploadMs=${uploadMs} ` +
            `durationSec=${resolved.durationSec == null ? 'unknown' : Number(resolved.durationSec).toFixed(1)}`,
        );

        await persistPhase('submitting', '正在提交识别任务', {
          mediaDurationSec: probedDurationSec,
        });
        const submitT0 = Date.now();
        const submitted = await aliyunAsr.submitFileTrans(resolved.fileLink);
        submitMs = Date.now() - submitT0;
        taskId = submitted.taskId;
        console.log(
          `[runTranscriptJob] submitted item=${itemId} taskId=${taskId} submitMs=${submitMs}`,
        );
        await persistPhase(
          'queueing',
          buildRecognizePhaseLabel('queueing', probedDurationSec, 0),
          {
            mediaDurationSec: probedDurationSec,
            phaseHint: defaultTranscriptPhaseHint('queueing'),
          },
        );
        segments = transcriptSegments.setSegment(segments, segmentKey, {
          taskId,
        });
        await saveTranscriptSegments(itemId, segments);
        pollT0 = Date.now();
        pollIndex = 0;
        lastPhase = '';
        lastWaitBucket = -1;
      } else if (pollIndex === 0 && !forceOss) {
        // 续跑已有 task：直接进入识别态
        await persistPhase(
          'recognizing',
          buildRecognizePhaseLabel('recognizing', probedDurationSec, 0),
        );
      }

      pollAttempts = pollIndex + 1;
      const result = await aliyunAsr.getFileTransResult(taskId);
      lastStatus = result.statusText || '';
      if (!result.done) {
        const phase =
          lastStatus === 'QUEUEING' ? 'queueing' : 'recognizing';
        const waitMin = Math.floor((Date.now() - pollT0) / 60000);
        const waitBucket = waitMin; // 每满 1 分钟刷新一次文案
        const phaseLabel = buildRecognizePhaseLabel(
          phase,
          probedDurationSec,
          waitMin,
        );
        if (phase !== lastPhase || waitBucket !== lastWaitBucket) {
          lastPhase = phase;
          lastWaitBucket = waitBucket;
          await persistPhase(phase, phaseLabel, {
            mediaDurationSec: probedDurationSec,
          });
        }
        if (pollIndex === 0 || pollIndex % 6 === 5) {
          console.log(
            `[runTranscriptJob] polling item=${itemId} attempt=${pollAttempts} ` +
              `status=${lastStatus} elapsedMs=${Date.now() - pollT0}`,
          );
        }
        await sleep(intervalMs);
        pollIndex += 1;
        continue;
      }
      pollMs = Date.now() - pollT0;
      if (!result.ok) {
        const errMsg = String(result.errorMessage || '转写失败');
        const canRetryOss =
          !viaOss &&
          !ossForbiddenRetried &&
          isAsrHotlinkForbidden(errMsg) &&
          transcriptMediaOss.isOssConfigured();
        if (canRetryOss) {
          console.warn(
            `[runTranscriptJob] hotlink forbidden; retry via OSS item=${itemId} ` +
              `err=${errMsg.slice(0, 120)}`,
          );
          ossForbiddenRetried = true;
          forceOss = true;
          taskId = null;
          segments = transcriptSegments.setSegment(segments, segmentKey, {
            taskId: null,
          });
          await saveTranscriptSegments(itemId, segments);
          continue;
        }
        console.warn(
          `[runTranscriptJob] failed item=${itemId} status=${lastStatus} ` +
            `pollMs=${pollMs} attempts=${pollAttempts} totalMs=${Date.now() - jobT0}`,
        );
        segments = transcriptSegments.setSegment(segments, segmentKey, {
          status: 'failed',
          error: errMsg.slice(0, 500),
          taskId: null,
          mediaUrl: null,
          ...clearTranscriptPhaseFields(),
        });
        await saveTranscriptSegments(itemId, segments);
        analyticsService.trackTranscriptOutcome(row, segmentKey, {
          ok: false,
          errorMessage: result.errorMessage || '转写失败',
        });
        return;
      }
      console.log(
        `[runTranscriptJob] ok item=${itemId} segment=${segmentKey} viaOss=${viaOss} ` +
          `downloadMs=${downloadMs} uploadMs=${uploadMs} submitMs=${submitMs} ` +
          `pollMs=${pollMs} attempts=${pollAttempts} lastStatus=${lastStatus} ` +
          `totalMs=${Date.now() - jobT0} textLen=${(result.text || '').length} ` +
          `cues=${Array.isArray(result.cues) ? result.cues.length : 0}`,
      );
      const transcribedAt = new Date().toISOString();
      segments = transcriptSegments.setSegment(segments, segmentKey, {
        status: 'success',
        text: result.text || '',
        cues: Array.isArray(result.cues) ? result.cues : [],
        error: null,
        taskId: null,
        mediaUrl: null,
        transcribedAt,
        ...clearTranscriptPhaseFields(),
      });
      await saveTranscriptSegments(itemId, segments);

      analyticsService.trackTranscriptOutcome(row, segmentKey, { ok: true });

      try {
        const usageService = require('./usageService');
        const fromCues = usageService.durationSecFromCues(result.cues);
        const durationSec =
          probedDurationSec != null && probedDurationSec > 0
            ? probedDurationSec
            : fromCues;
        await usageService.recordTranscriptUsage({
          userId: row.user_id,
          itemId,
          segmentKey,
          durationSec,
          transcribedAt,
        });
      } catch (usageErr) {
        console.warn(
          `[runTranscriptJob] usage record failed item=${itemId}`,
          usageErr.message,
        );
      }
      try {
        require('./itemEmbeddingService').scheduleIndexItem(
          row.user_id,
          itemId,
        );
      } catch (embErr) {
        console.warn(
          `[runTranscriptJob] embedding schedule failed item=${itemId}`,
          embErr.message,
        );
      }
      try {
        require('./wiki/wikiIngestService').schedule(itemId);
      } catch (digestErr) {
        console.warn(
          `[runTranscriptJob] agent-digest schedule failed item=${itemId}`,
          digestErr.message,
        );
      }
      return;
    }

    pollMs = Date.now() - pollT0;
    console.warn(
      `[runTranscriptJob] timeout item=${itemId} pollMs=${pollMs} attempts=${pollAttempts} ` +
        `lastStatus=${lastStatus} totalMs=${Date.now() - jobT0}`,
    );
    segments = transcriptSegments.setSegment(segments, segmentKey, {
      status: 'failed',
      error: '转写超时，请稍后重试',
      taskId: null,
      mediaUrl: null,
      ...clearTranscriptPhaseFields(),
    });
    await saveTranscriptSegments(itemId, segments);
    analyticsService.trackTranscriptOutcome(row, segmentKey, {
      ok: false,
      errorMessage: '转写超时，请稍后重试',
    });
  } catch (err) {
    console.error(
      `[runTranscriptJob] error item=${itemId} segment=${segmentKey} ` +
        `totalMs=${Date.now() - jobT0}`,
      err,
    );
    segments = transcriptSegments.setSegment(segments, segmentKey, {
      status: 'failed',
      error: String(err.message || '转写异常').slice(0, 500),
      taskId: null,
      mediaUrl: null,
      ...clearTranscriptPhaseFields(),
    });
    await saveTranscriptSegments(itemId, segments);
    analyticsService.trackTranscriptOutcome(row, segmentKey, {
      ok: false,
      errorMessage: err.message,
    });
  } finally {
    if (ossKeyToDelete) {
      transcriptMediaOss.deleteOssObject(ossKeyToDelete).catch((err) => {
        console.warn(`[runTranscriptJob] OSS cleanup ${ossKeyToDelete}`, err.message);
      });
    }
    try {
      const aiMindmapService = require('./aiMindmapService');
      await aiMindmapService.onTranscriptSettledForMindmap(itemId);
    } catch (err) {
      console.error(
        `[runTranscriptJob] mindmap resume failed item=${itemId}`,
        err.message,
      );
    }
    try {
      const aiSummaryService = require('./aiSummaryService');
      await aiSummaryService.onTranscriptSettledForSummary(itemId);
    } catch (err) {
      console.error(
        `[runTranscriptJob] summary resume failed item=${itemId}`,
        err.message,
      );
    }
    try {
      const aiSuggestService = require('./aiSuggestService');
      await aiSuggestService.onTranscriptSettledForAiSuggest(itemId);
    } catch (err) {
      console.error(
        `[runTranscriptJob] ai-suggest resume failed item=${itemId}`,
        err.message,
      );
    }
  }
}

function clearTranscriptPhaseFields() {
  return {
    phase: null,
    phaseLabel: null,
    phaseHint: null,
    phaseAt: null,
    mediaDurationSec: null,
  };
}

function defaultTranscriptPhaseHint(phase) {
  switch (String(phase || '')) {
    case 'queued':
      return '即将开始准备音视频并提交识别';
    case 'checking':
      return '确认时长是否超限、本月转写分钟是否足够';
    case 'downloading':
      return '正在拉取音视频，文件较大时会久一些';
    case 'uploading':
      return '防盗链资源需先上传到安全地址再识别';
    case 'submitting':
      return '正在把任务交给语音识别服务';
    case 'queueing':
      return '识别服务排队中，一般很快会开始';
    case 'recognizing':
      return '模型识别中，通常比完整播放更快，可先去做别的事';
    default:
      return '转写进行中，请稍候';
  }
}

function buildRecognizePhaseLabel(phase, _durationSec, waitMin) {
  const waitPart =
    waitMin >= 1 ? ` · 已等待约 ${waitMin} 分钟` : '';
  if (phase === 'queueing') {
    return `识别排队中${waitPart}`;
  }
  return `正在识别文稿${waitPart}`;
}

function safeMediaHost(mediaUrl) {
  try {
    return new URL(String(mediaUrl)).host;
  } catch {
    return 'invalid';
  }
}

const HIT_LABELS = {
  title: '标题',
  content: '正文',
  summary: '摘要',
  note: '感想',
  aiSummary: 'AI 解读',
  transcript: '文稿',
  url: '链接',
  platform: '来源',
  tag: '标签',
  annotation: '批注',
};

const PLATFORM_ALIASES = {
  微信: 'weixin',
  视频号: 'channels',
  channels: 'channels',
  小红书: 'xiaohongshu',
  豆瓣: 'douban',
  douban: 'douban',
  抖音: 'douyin',
  微博: 'weibo',
  B站: 'bilibili',
  bilibili: 'bilibili',
  即刻: 'jike',
  jike: 'jike',
  知乎: 'zhihu',
  头条: 'toutiao',
  今日头条: 'toutiao',
  toutiao: 'toutiao',
  人民日报: 'people',
  people: 'people',
  腾讯新闻: 'qqnews',
  qqnews: 'qqnews',
  新浪: 'sina',
  新浪新闻: 'sina',
  sina: 'sina',
  澎湃: 'thepaper',
  澎湃新闻: 'thepaper',
  thepaper: 'thepaper',
  南方周末: 'infzm',
  infzm: 'infzm',
  新华社: 'xinhuaxmt',
  xinhuaxmt: 'xinhuaxmt',
  小宇宙: 'xiaoyuzhou',
  xiaoyuzhou: 'xiaoyuzhou',
  律动: 'blockbeats',
  BlockBeats: 'blockbeats',
  blockbeats: 'blockbeats',
  网页: 'web',
  zaker: 'zaker',
  扎克: 'zaker',
};

function escapeLike(text) {
  return String(text).replace(/\\/g, '\\\\').replace(/%/g, '\\%').replace(/_/g, '\\_');
}

function textIncludesQuery(value, query) {
  return value != null && String(value).toLowerCase().includes(query);
}

function mapSearchAnnotationNote(row) {
  const extra = row.extra != null ? String(row.extra).trim() : '';
  const text = String(row.text || '').trim();
  const annotationSource =
    row.annotation_source != null
      ? String(row.annotation_source).trim()
      : '';
  return {
    id: `a:${row.annotation_id}`,
    kind: extra ? 'note' : 'highlight',
    text: extra ? extra : text,
    quote: extra ? text : null,
    itemId: Number(row.item_id),
    annotationId: Number(row.annotation_id),
    annotationSource: annotationSource || null,
    itemTitle: row.item_title || null,
    entryTitle: null,
    createdAt: row.sort_at,
    _sortAt: row.sort_at,
  };
}

function mapSearchThoughtNote(row, thought) {
  const kind = thought.kind === 'article' ? 'article' : 'thought';
  const title = thought.title != null ? String(thought.title).trim() : '';
  return {
    id: `t:${row.item_id}:${thought.id}`,
    kind,
    text: String(thought.text || '').trim(),
    quote: null,
    itemId: Number(row.item_id),
    annotationId: null,
    annotationSource: null,
    itemTitle: row.item_title || null,
    entryTitle: title || null,
    createdAt: thought.createdAt || row.sort_at,
    _sortAt: thought.createdAt || row.sort_at,
  };
}

function sortAtMs(value) {
  if (value instanceof Date) return value.getTime();
  const t = Date.parse(value);
  return Number.isFinite(t) ? t : 0;
}

/**
 * 搜索命中的笔记拆卡：高亮 / 批注 / 想法 / 文章。
 * 与漫游不同：文章也出卡；含已归档条目，与全文搜索口径一致。
 */
async function searchNoteSnippets(userId, query, like) {
  const q = String(query || '').toLowerCase();
  const params = { userId, like };
  const [annRows] = await pool.execute(
    `SELECT
       a.id AS annotation_id,
       a.selected_text AS text,
       a.note AS extra,
       a.source AS annotation_source,
       i.id AS item_id,
       i.title AS item_title,
       COALESCE(a.updated_at, a.created_at) AS sort_at
     FROM annotations a
     INNER JOIN items i ON i.id = a.item_id
     WHERE i.user_id = :userId
       AND i.deleted_at IS NULL
       AND (a.selected_text LIKE :like OR a.note LIKE :like)
     ORDER BY sort_at DESC, a.id DESC
     LIMIT 80`,
    params,
  );

  const [noteRows] = await pool.execute(
    `SELECT i.id AS item_id, i.title AS item_title, i.note, i.updated_at AS sort_at
     FROM items i
     WHERE i.user_id = :userId
       AND i.deleted_at IS NULL
       AND i.note IS NOT NULL
       AND TRIM(i.note) <> ''
       AND i.note LIKE :like
     ORDER BY i.updated_at DESC, i.id DESC
     LIMIT 80`,
    params,
  );

  const snippets = annRows.map(mapSearchAnnotationNote);
  for (const row of noteRows) {
    for (const thought of parseItemThoughts(row.note)) {
      const titleHit = textIncludesQuery(thought.title, q);
      const textHit = textIncludesQuery(thought.text, q);
      if (!titleHit && !textHit) continue;
      snippets.push(mapSearchThoughtNote(row, thought));
    }
  }

  snippets.sort((a, b) => {
    const byTime = sortAtMs(b._sortAt) - sortAtMs(a._sortAt);
    if (byTime !== 0) return byTime;
    return String(b.id).localeCompare(String(a.id));
  });
  const page = snippets.slice(0, 80).map(({ _sortAt, ...rest }) => rest);

  const itemIds = [...new Set(page.map((s) => s.itemId))];
  if (itemIds.length === 0) return page;

  const tagged = await attachTagsToItems(
    userId,
    itemIds.map((id) => ({ id })),
  );
  const tagsByItem = new Map(tagged.map((it) => [it.id, it.tags || []]));
  return page.map((s) => ({
    ...s,
    tags: tagsByItem.get(s.itemId) || [],
  }));
}

function buildMatchedFields(row, query, platformAlias) {
  const q = query.toLowerCase();
  const hits = [];
  const includes = (value) =>
    value != null && String(value).toLowerCase().includes(q);

  if (includes(row.title)) hits.push('title');
  if (includes(row.content)) hits.push('content');
  if (includes(row.summary)) hits.push('summary');
  if (includes(row.note)) hits.push('note');
  const aiSummaryText = aiMeta.parseAiMeta(row.ai_meta).summary?.text;
  if (includes(aiSummaryText)) hits.push('aiSummary');
  const transcriptBlob = transcriptSegments.allTranscriptText(
    transcriptSegments.parseSegments(row.transcript_segments),
  );
  if (includes(transcriptBlob)) hits.push('transcript');
  if (includes(row.url) || includes(row.canonical_url)) hits.push('url');
  if (
    includes(row.platform) ||
    (platformAlias && row.platform === platformAlias)
  ) {
    hits.push('platform');
  }
  if (Number(row.hit_tag) === 1) hits.push('tag');
  if (Number(row.hit_annotation) === 1) hits.push('annotation');

  return [...new Set(hits)];
}

/**
 * 全局搜索（未删除条目）
 * 匹配：标题 / 正文 / 摘要 / 感想 / AI 解读 / 文稿 / 链接 / 来源 / 标签名 / 标注原文与短注
 * 另返回 notes：命中的高亮 / 批注 / 想法 / 文章卡片；contentTotal 为不含仅笔记命中的条目数。
 */
async function searchItems(userId, rawQuery, { limit = 50, offset = 0 } = {}) {
  const query = String(rawQuery || '').trim();
  if (!query) {
    return {
      query: '',
      total: 0,
      contentTotal: 0,
      items: [],
      notes: [],
      tags: [],
    };
  }
  if (query.length > 100) {
    throw Object.assign(new Error('关键词过长'), { status: 400 });
  }

  const safeLimit = Math.min(Math.max(Number(limit) || 50, 1), 100);
  const safeOffset = Math.max(Number(offset) || 0, 0);
  const like = `%${escapeLike(query)}%`;
  const platformAlias = PLATFORM_ALIASES[query] || PLATFORM_ALIASES[query.toLowerCase()] || null;

  const params = { userId, like };
  let platformClause = '';
  if (platformAlias) {
    platformClause = ' OR i.platform = :platformAlias';
    params.platformAlias = platformAlias;
  }

  const contentMatchInner = `
      i.title LIKE :like
      OR i.summary LIKE :like
      OR i.content LIKE :like
      OR JSON_UNQUOTE(JSON_EXTRACT(i.ai_meta, '$.summary.text')) LIKE :like
      OR JSON_UNQUOTE(JSON_EXTRACT(i.ai_meta, '$.summary.brief')) LIKE :like
      OR CAST(i.transcript_segments AS CHAR) LIKE :like
      OR i.url LIKE :like
      OR i.canonical_url LIKE :like
      OR i.platform LIKE :like
      ${platformClause}
      OR EXISTS (
        SELECT 1 FROM item_tags it
        INNER JOIN categories c ON c.id = it.category_id
        WHERE it.item_id = i.id
          AND c.section = 'tag'
          AND c.name LIKE :like
      )
  `;

  const matchClause = `
    (
      ${contentMatchInner}
      OR i.note LIKE :like
      OR EXISTS (
        SELECT 1 FROM annotations a
        WHERE a.item_id = i.id
          AND (a.selected_text LIKE :like OR a.note LIKE :like)
      )
    )
  `;
  const contentMatchClause = `(${contentMatchInner})`;

  const [countRows] = await pool.execute(
    `SELECT COUNT(*) AS cnt
     FROM items i
     WHERE i.user_id = :userId
       AND i.deleted_at IS NULL
       AND ${matchClause}`,
    params,
  );
  const total = Number(countRows[0]?.cnt || 0);

  const [contentCountRows] = await pool.execute(
    `SELECT COUNT(*) AS cnt
     FROM items i
     WHERE i.user_id = :userId
       AND i.deleted_at IS NULL
       AND ${contentMatchClause}`,
    params,
  );
  const contentTotal = Number(contentCountRows[0]?.cnt || 0);

  const [rows] = await pool.execute(
    `SELECT i.*,
       EXISTS (
         SELECT 1 FROM item_tags it
         INNER JOIN categories c ON c.id = it.category_id
         WHERE it.item_id = i.id
           AND c.section = 'tag'
           AND c.name LIKE :like
       ) AS hit_tag,
       EXISTS (
         SELECT 1 FROM annotations a
         WHERE a.item_id = i.id
           AND (a.selected_text LIKE :like OR a.note LIKE :like)
       ) AS hit_annotation
     FROM items i
     WHERE i.user_id = :userId
       AND i.deleted_at IS NULL
       AND ${matchClause}
     ORDER BY i.created_at DESC, i.id DESC
     LIMIT ${safeLimit} OFFSET ${safeOffset}`,
    params,
  );

  const items = rows.map((row) => {
    const matchedFields = buildMatchedFields(row, query, platformAlias);
    return {
      ...mapItem(row),
      matchedFields,
      matchedLabels: matchedFields.map((f) => HIT_LABELS[f] || f),
    };
  });

  const withTags = await attachTagsToItems(userId, items);

  // 全部命中内容上的标签（不限本页），供搜索页顶部展示
  const [tagRows] = await pool.execute(
    `SELECT c.id AS id, c.name AS name, COUNT(DISTINCT i.id) AS item_count
     FROM items i
     INNER JOIN item_tags it ON it.item_id = i.id
     INNER JOIN categories c
       ON c.id = it.category_id
      AND c.section = 'tag'
      AND c.user_id = :userId
     WHERE i.user_id = :userId
       AND i.deleted_at IS NULL
       AND ${matchClause}
     GROUP BY c.id, c.name
     ORDER BY item_count DESC, c.id ASC`,
    params,
  );

  const notes =
    safeOffset === 0 ? await searchNoteSnippets(userId, query, like) : [];

  return {
    query,
    total,
    contentTotal,
    items: withTags,
    notes,
    tags: tagRows.map((row) => ({
      id: Number(row.id),
      name: row.name,
      itemCount: Number(row.item_count || 0),
      isSystem: false,
      sortOrder: 0,
    })),
    limit: safeLimit,
    offset: safeOffset,
  };
}

/**
 * 分享落地页公开预览：无登录；不含正文/笔记/批注/userId。
 */
async function getPublicSharePreview(itemId) {
  const id = Number(itemId);
  if (!Number.isFinite(id) || id <= 0) return null;
  const [rows] = await pool.execute(
    `SELECT id, url, canonical_url, title, cover_image_url, image_urls, platform
     FROM items
     WHERE id = :itemId AND deleted_at IS NULL
     LIMIT 1`,
    { itemId: id },
  );
  const row = rows[0];
  if (!row) return null;

  const canonical =
    normalizeCanonicalForPlatform(
      row.platform,
      row.canonical_url,
      row.url,
    ) || row.canonical_url || null;
  const openUrl = String(canonical || row.url || '').trim();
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
  let host = '';
  try {
    host = openUrl ? new URL(openUrl).hostname : '';
  } catch {
    host = '';
  }

  return {
    id: row.id,
    title: row.title || null,
    url: openUrl || null,
    coverUrl: coverRaw
      ? itemMediaOss.rewriteOutgoingUrl(
          mediaProxy.toProxiedMediaUrl(coverRaw, openUrl || null),
        )
      : null,
    host: host || null,
  };
}

module.exports = {
  createItem,
  getByIdForUser,
  getParseStatus,
  listNeedsClientFetch,
  reparseItem,
  refreshItemVideo,
  runContentParse,
  parseWithClientHtml,
  parseWithClientAdapter,
  mapItem,
  attachTagsToItems,
  listBySystemFilter,
  getPublicSharePreview,
  markAsRead,
  markAsUnread,
  setStarred,
  updateNote,
  updateTitle,
  updateContent,
  deleteItem,
  deleteItems,
  listItemTags,
  setItemTags,
  searchItems,
  listTranscriptTargetsForUser,
  beginTranscriptSegment,
  requestTranscript,
  getTranscriptStatus,
  runTranscriptJob,
  requestAiSuggest: require('./aiSuggestService').requestAiSuggest,
  getAiSuggestStatus: require('./aiSuggestService').getAiSuggestStatus,
  applyAiSuggest: require('./aiSuggestService').applyAiSuggest,
  dismissAiSuggest: require('./aiSuggestService').dismissAiSuggest,
  runAiSuggestJob: require('./aiSuggestService').runAiSuggestJob,
  requestMindmap: require('./aiMindmapService').requestMindmap,
  getMindmapStatus: require('./aiMindmapService').getMindmapStatus,
  runMindmapJob: require('./aiMindmapService').runMindmapJob,
  requestSummary: require('./aiSummaryService').requestSummary,
  getSummaryStatus: require('./aiSummaryService').getSummaryStatus,
  runSummaryJob: require('./aiSummaryService').runSummaryJob,
};
