# 数据库表结构（第一期）

库名：`collection`  
字符集：`utf8mb4` / `utf8mb4_unicode_ci`  
引擎：`InnoDB`

## 账号与登录

- 第一期：**手机号 + 短信验证码登录**（登录即注册）
- 短信能力：**阿里云号码认证**（`Dypnsapi`：`SendSmsVerifyCode` / `CheckSmsVerifyCode`）
- 校验通过后发自有登录态（如 JWT access + refresh）；**验证码明文不落库**（由阿里云生成并校验）

---

## 产品模型（树 + 多维归属）

```
第一层 section（分区，不建表，用枚举）
  ├─ system   系统分类
  ├─ folder   收藏夹
  ├─ tag      标签
  └─ other    其他
       │
       ▼
第二层 categories（具体入口，含「未分类」与用户自建标签等）
       │
       ▼
第三层 items（一条可同时命中多个第二层：多标签 + 多系统规则）
```

| 第一层 | 第二层例子 | 一条 item 与第二层关系 |
| --- | --- | --- |
| system | 所有 / 今天 / 最近阅读 / 批注 | **规则命中**（不算归属边）；未读在首页入口；收藏页瓷砖为上述四项（`untagged` 仍保留 API，不在收藏页展示） |
| folder | **未分类** / 用户自建夹 | **恰好一个**（`items.folder_id`） |
| tag | （仅用户自建） | **0～N 个**（`item_tags`） |
| other | 已归档 / 最近删除 | **状态字段**（`is_archived` / `deleted_at`） |

**多用户约定**

- `user_id = 0`：系统预置第二层（全局共享，仅导航/默认未分类）
- `user_id > 0`：该用户自建的收藏夹 / 标签
- `items.user_id` 必填；列表与写操作均按当前用户隔离
- 新用户首条收藏：`folder_id` 指向系统「未分类」（`user_id=0, code=uncategorized`）

---

## 表一览

| 表 | 说明 |
| --- | --- |
| `users` | 用户（手机号） |
| `user_feedback` | 意见反馈 |
| `user_sessions` | 登录会话 / refresh |
| `sms_send_logs` | 发码流水（限流/审计；验证码本身不存） |
| `categories` | 第二层分类（标签可挂 `module_id`） |
| `tag_modules` | 归类标签模块（仅分组标题，无父子） |
| `items` | 收藏条目（含 `transcript_segments` 分段转写） |
| `item_tags` | 条目 ↔ 标签 |
| `annotations` | 阅读标注 |
| `usage_events` | 用量事件（转写秒 / AI token） |
| `analytics_events` | 产品行为埋点（P0：入库/阅读/搜索/Pro） |
| `share_landing_events` | 分享落地页公开埋点（进来 / 点下载 / 点阅读原文；访客去重） |
| `subscriptions` | 订阅（Pro；支付前可有 `source=dev`） |
| `home_roam_cache` | 首页漫游缓存 |
| `agent_conversations` | AI Agent 会话（迁移 `039`/`040`；`focus_item_id` 按篇隔离） |
| `agent_messages` | AI Agent 消息 / 出处 / tool trace（迁移 `039`） |

---

## 1. `users`

| 字段 | 类型 | 说明 |
| --- | --- | --- |
| id | BIGINT UNSIGNED PK AI | |
| phone | VARCHAR(20) NOT NULL | 国内手机号，唯一 |
| nickname | VARCHAR(64) NULL | 默认可用「用户」+ 手机号后四位 |
| avatar_url | VARCHAR(512) NULL | |
| status | ENUM('active','disabled') NOT NULL DEFAULT 'active' | |
| last_login_at | DATETIME(3) NULL | |
| survey_completed_at | DATETIME(3) NULL | 首次问卷完成/跳过时间 |
| survey_age_range | VARCHAR(32) NULL | 年龄段 |
| survey_source | VARCHAR(32) NULL | 获客来源 id |
| survey_interests | JSON NULL | 所选兴趣类 id 列表 |
| tag_organize_full_at | DATETIME(3) NULL | 上次标签全量重排（迁移 `037`） |
| tag_organize_ai_created_since | INT NOT NULL DEFAULT 0 | 距上次全量新建的 AI 标签数 |
| created_at / updated_at | DATETIME(3) | |

### `user_feedback`（迁移 `031` + `033`）

| 字段 | 类型 | 说明 |
| --- | --- | --- |
| id | BIGINT UNSIGNED PK AI | |
| user_id | BIGINT UNSIGNED NULL | FK → users；游客网页提交为空 |
| nickname | VARCHAR(32) NULL | 公开显示名 |
| category | VARCHAR(32) | feature / bug / parse / other |
| content | VARCHAR(2000) | 正文 |
| contact | VARCHAR(128) NULL | 选填联系方式（不进公开接口） |
| app_version | VARCHAR(32) NULL | App 版本；游客提交存 `web:{ip}` 限流标记 |
| status | VARCHAR(32) NOT NULL | pending / in_progress / done，默认 pending |
| images | JSON NULL | OSS 键数组，最多 3 张（迁移 `034`） |
| created_at | DATETIME(3) | |

- `POST /api/feedback`（需登录）：body `{ category, content, contact?, appVersion?, nickname? }`；每用户每日最多 10 条。  
- `GET/POST /api/feedback/public`：公开列表 / 游客提交（无 PII；可带 `images` 键；按昵称·联系方式·IP 日限 5）。  
- `POST /api/feedback/public/image`：上传附图 dataUrl → `{ key, imageUrl }`（PNG/JPG/WebP，≤2.5MB）。  
- 后台：`GET/PATCH /api/feedback/admin`（`X-Analytics-Token`）· 页面 `/internal/feedback`；公开墙 `/feedback`。

---

## 2. `user_sessions`

| 字段 | 类型 | 说明 |
| --- | --- | --- |
| id | BIGINT UNSIGNED PK AI | |
| user_id | BIGINT UNSIGNED NOT NULL | FK → users |
| refresh_token_hash | CHAR(64) NOT NULL | refresh token 的 SHA-256 |
| device_info | VARCHAR(255) NULL | 可选 |
| expires_at | DATETIME(3) NOT NULL | |
| revoked_at | DATETIME(3) NULL | 登出/失效 |
| created_at | DATETIME(3) NOT NULL | |

---

## 3. `sms_send_logs`

| 字段 | 类型 | 说明 |
| --- | --- | --- |
| id | BIGINT UNSIGNED PK AI | |
| phone | VARCHAR(20) NOT NULL | |
| scene | VARCHAR(32) NOT NULL DEFAULT 'login' | |
| provider_request_id | VARCHAR(64) NULL | 阿里云 RequestId |
| created_at | DATETIME(3) NOT NULL | |

用于同一手机号发码间隔、日限额等；**不存验证码**。

---

## 4. `categories`（第二层）

| 字段 | 类型 | 说明 |
| --- | --- | --- |
| id | BIGINT UNSIGNED PK AI | |
| user_id | BIGINT UNSIGNED NOT NULL DEFAULT 0 | 0=系统预置 |
| section | ENUM('system','folder','tag','other') | |
| code | VARCHAR(32) NULL | 系统入口键；用户自建为 NULL |
| name | VARCHAR(64) NOT NULL | |
| is_system | TINYINT(1) NOT NULL DEFAULT 0 | |
| sort_order | INT NOT NULL DEFAULT 0 | |
| module_id | BIGINT UNSIGNED NULL | **遗留**；层级改用 `parent_id`（迁移 `049` 后清空） |
| parent_id | BIGINT UNSIGNED NULL | 父标签；NULL=顶层；FK → `categories.id` ON DELETE SET NULL（`049`）；任意层（应用层防环） |
| origin | ENUM('user','ai') NOT NULL DEFAULT 'user' | 标签创建来源（迁移 `037`） |
| placement_origin | ENUM('user','ai') NULL | 挂到父标签的来源；用户移动后为 `user`；NULL=顶层或 AI 留顶层 |
| created_at / updated_at | DATETIME(3) | |

约束：`UNIQUE (user_id, section, name)`
系统 `code` 由 seed 保证唯一（`user_id=0`）。  
AI 可挪条件：`origin=ai` 且 `placement_origin<>'user'`。

产品口径：**只有标签**（可父子）。旧「归类」`tag_modules` 在 `049` 迁成同名父标签；`/api/tag-modules` 兼容。

### `tag_modules`（迁移 `022`；遗留）

历史归类匣表；`049` 起以 `categories.parent_id` 为准，新逻辑不依赖。

| 字段 | 说明 |
| --- | --- |
| id / user_id / name / sort_order | 用户维度唯一 `name` |
| origin | ENUM('user','ai') NOT NULL DEFAULT 'user' | 归类创建来源；空 AI 归类可在全量重排后清理 |
| created_at / updated_at | |

### 预置（user_id = 0）

| section | code | name |
| --- | --- | --- |
| system | unread / all / today / untagged / annotated / recent_read | 未读/所有/今天/无标签/批注/最近阅读 |
| system | recent_read | 最近阅读（已读、近 7 天内有 `last_read_at`；排除未读，避免与未读区重复） |
| system | article / gallery / video | 文章/图集/视频（收藏页「内容类型」；按 `items.media_kind`） |
| folder | uncategorized | 未分类 |
| other | archived | 已归档（不在 App 导航展示；`filter=archived` API 仍可用） |
| system | trash | 回收站（原 other，见 `009_trash_system_section.sql`） |

---

## 5. `items`

| 字段 | 类型 | 说明 |
| --- | --- | --- |
| user_id | BIGINT UNSIGNED NOT NULL | FK → users |
| folder_id | BIGINT UNSIGNED NOT NULL | 默认系统未分类 |
| is_starred / is_unread / is_archived / deleted_at | … | 同前 |
| **last_read_at** | DATETIME(3) NULL | **最近一次打开本地阅读页的时间**；NULL=从未阅读 |
| **media_kind** | ENUM('article','gallery','video') | 内容形态；解析/改正文时写入；索引 `(user_id, media_kind, created_at)` |
| … | … | url、解析字段等 |
| **note** | TEXT NULL | 笔记 JSON 数组 `[{id,text,title?,kind?,format?,createdAt?}]`；`kind=thought` 想法（可有 `title`）/ `article` 助手整理成文；想法 `format` 默认 `plain`；文章默认 `markdown`（预留 `html`/`delta`）；旧 `excerpt` 仍可解析（App 并入想法只读）；旧纯文本视为单条想法 |

去重：同一用户下按 `canonical_url`（或 url）判重，索引建议 `(user_id, canonical_url(255))`。  
首页「最近阅读」索引：`(user_id, last_read_at)`。

**音视频转写（分段，独立于 `content`）**

| 字段 | 说明 |
| --- | --- |
| `transcript_segments` | JSON：`{segmentKey:{status,text,cues,error,taskId,mediaUrl,transcribedAt,phase?,phaseLabel?}}`；`cues` 为 `[{startMs,endMs,speaker,text}]`；pending 时 `phase`/`phaseLabel` 为粗粒度进度 |

segmentKey：`video_url`（顶栏，仅无内嵌 `!v` 时）或 `inline:N`。  
API：`GET …/transcript-targets`、`POST …/transcript`（body.segmentKey）、`GET …/transcript-status`。  
迁移：`backend/sql/007_transcript_segments.sql`；执行：`cd backend && pnpm db:migrate:007`（或 `pnpm db:migrate` 跑全部未执行增量）。

**阅读时写入**：进入阅读页 → `last_read_at = NOW()`，且 `is_unread = 0`。  
**标回未读**：只改 `is_unread = 1`，保留 `last_read_at`；`recent_read` 筛选仍要求已读，故不会与未读列表重复。

---

## 6. `item_tags` / 7. `annotations`

同前；数据隔离通过 `items.user_id` 间接保证（操作前校验 item 归属）。

---

## 6b. LLM Wiki（助手检索用；用户无感）

`raw` = `items` 正文/转写；Wiki 只读 raw、不改 raw。ingest 免费、不计解读/Agent 额度。

### `wiki_pages`

| 字段 | 类型 | 说明 |
| --- | --- | --- |
| user_id | BIGINT UNSIGNED | FK → users |
| kind | ENUM(`source`,`entity`,`concept`,`index`) | 源页 / 实体 / 概念 / 每用户目录 |
| slug | VARCHAR(191) | 用户内唯一（与 kind 组合） |
| title / body / summary | … | Markdown body；可含 `[[slug]]` |
| item_id | BIGINT UNSIGNED NULL | 仅 `source`：一对一绑定收藏 |
| content_hash | CHAR(24) NULL | 源页对 item 内容哈希；未变则跳过 ingest |

唯一：`(user_id, kind, slug)`；`source` 另唯一 `(user_id, item_id)`。

### `wiki_links`

| 字段 | 说明 |
| --- | --- |
| from_page_id / to_page_id / rel | 交叉链接；`rel` 如 `mentions`；唯一 `(from, to, rel)`；反向查询 = 日后双链 backlinks |

App 划选「关联」：`GET /api/wiki/relate?q=&excludeItemId=` —— 用当前篇 Wiki 源页作语境 + 选中字，**语义召回**实体/概念（`wiki_page_embeddings`），再用 `item_embeddings` 过滤同词异义；向量未就绪时回退关键字。

### `wiki_page_embeddings`

| 字段 | 说明 |
| --- | --- |
| page_id | FK → wiki_pages；仅索引 `entity` / `concept` |
| chunk_index / chunk_text / content_hash / embedding / model / dims | 对齐 `item_embeddings`；同文本 embedding 模型 |

ingest 后异步索引；存量：`pnpm wiki:embed-backfill`。

### `wiki_log`

append-only：`op`=`ingest`/`lint` 等，便于排障（不进 App）。

迁移：`046_user_wiki.sql`；退役检索卡列：`047_drop_item_agent_digest.sql`；Wiki 向量：`048_wiki_page_embeddings.sql`。执行：`cd backend && pnpm db:migrate`。

---

## 6c. 分享落地页埋点

### `share_landing_events`

| 字段 | 说明 |
| --- | --- |
| code | 分享短码 |
| name | `share_open`（快照加载成功）/ `share_download`（点下载）/ `share_read_original`（点阅读原文） |
| visitor_id | 浏览器本地访客 id，用于人数去重 |

公开上报：`POST /api/public/shares/:code/events`。迁移 `052_share_landing_events.sql`。

---

## 登录 API（约定）

| 接口 | 说明 |
| --- | --- |
| `POST /api/auth/sms/send` | 手机号 → 调阿里云 SendSmsVerifyCode |
| `POST /api/auth/sms/login` | 手机号 + 验证码 → CheckSmsVerifyCode → 无用户则创建 → 返回 token |
| `POST /api/auth/logout` | 作废 refresh |
| `GET /api/me` | 当前用户 |

## 收藏夹 API（约定）

| 接口 | 说明 |
| --- | --- |
| `GET /api/folders` | 系统「未分类」+ 当前用户自建；含 `itemCount` |
| `POST /api/folders` | body `{ name }` 新建；不可与未分类/已有夹重名 |
| `DELETE /api/folders/:id` | 仅自建夹；夹内条目移回「未分类」，不删条目 |

## 标签 API（约定）

| 接口 | 说明 |
| --- | --- |
| `GET /api/tags` | 当前用户自建标签；含 `itemCount`、`moduleId`、`description` |
| `GET /api/tags/search?q=` | 按名称或说明匹配标签找条目；`tags` 为基集文章全部标签（命中靠前，`primaryTagId` 第一）；`filterTagIds` 二次 AND 筛选；`items` 含 `tags` |
| `POST /api/tags` | body `{ name, moduleId?, description? }` 新建；可选归入模块与短说明 |
| `PATCH /api/tags/:id` | body `{ name?, description? }` 更新；或 `{ moduleId, beforeTagId? }` 换模块/组内排序（`beforeTagId` 空=追加末尾） |
| `DELETE /api/tags/:id` | 仅自建标签；解除 `item_tags` 关联，不删条目 |
| `GET /api/tag-modules` | `{ modules:[{ id, name, tags[] }], ungrouped: Tag[] }` |
| `GET /api/tag-modules/:id/items` | 归类下全部条目（组内任一标签 OR，去重分页）；含 `tags` |
| `POST /api/tag-modules` | body `{ name }` 新建模块（仅标题） |
| `PATCH /api/tag-modules/:id` | body `{ name }` 重命名 |
| `DELETE /api/tag-modules/:id` | 删除模块；组内标签回未归类 |
| （已下线）`POST /api/tag-modules/ai-organize*` | 归类建议/应用改走 AI Agent `propose_organize` + `/api/agent/actions/confirm` |

## 系统筛选 API（约定）

| 接口 | 说明 |
| --- | --- |
| `GET /api/system-filters` | 未读/所有/今天/无标签/批注/最近阅读 + 数量；`tzOffsetMinutes` 可选（默认 480） |
| `GET /api/items?filter=` | 按系统筛选列条目；`filter` 同上，另支持 `week`/`month`（日历本周/本月，不进 categories）；可选 `mediaKind`、`period=today\|week\|month`（与状态 filter 叠加）；`limit`/`offset`/`tzOffsetMinutes`；条目含 `tags:[{id,name}]` |
| `GET /api/home` | 首页：未读（最多 3 条）+ `recentRead`（最多 3 条）+ 漫游摘录 `roam`（标注/批注/感想，最多 8 条） |
| `GET /api/home/roam` | 漫游摘录分页（`limit`/`offset`） |
| `GET /api/items/:id` | 单条详情；含 `tags` |
| `GET /api/tags/:id/items` | 标签下条目列表；含 `tags` |
| `GET /api/items/search` | 全文搜索；命中条目含 `tags`；`notes` 为命中的高亮/批注/想法/文章；`contentTotal` 不含仅笔记命中的条目 |

未读无数据时 `countLabel` 为「无」；列表默认排除已删除与已归档。

环境变量（示例）：`ALIYUN_ACCESS_KEY_ID` / `ALIYUN_ACCESS_KEY_SECRET` / `ALIYUN_SMS_SIGN_NAME` / `ALIYUN_SMS_TEMPLATE_CODE`

---

## `subscriptions`（迁移 `015`）

| 字段 | 说明 |
| --- | --- |
| user_id | FK → users |
| plan | `basic` / `prince` / `emperor`（legacy `pro`） |
| status | `active` / `expired` / `cancelled` |
| source | `manual` / `dev` / `apple` / `google` / `wechat` / `alipay` … |
| external_id | 商店订单号 / 微信 transaction_id |
| expires_at | NULL=不限期；有效付费档 = active 且未过期 |
| meta | JSON | 含 `productId`、`sku`、`isTrial`、`lifetime` 等 |

当前是否付费：查有效 active 行；额度数字在环境变量，不写进本表。

## `wechat_pay_orders`（迁移 `041`）

Android 微信 APP 支付订单；成功后 `activateSubscription(source=wechat)`。

| 字段 | 说明 |
| --- | --- |
| out_trade_no | 商户订单号（唯一） |
| user_id | FK → users |
| sku | `basic_lifetime` / `prince_monthly` … |
| plan | `basic` / `prince` / `emperor` |
| amount_fen | 金额（分） |
| period_days | NULL=买断 |
| status | `pending` / `paid` / `closed` |
| transaction_id | 微信支付订单号 |

---

## `agent_conversations` / `agent_messages`（迁移 `039`）

AI Agent 会话。详见 `docs/AI-Agent-实现.md`。

| 表 | 要点 |
| --- | --- |
| `agent_conversations` | `user_id`、`title`、`focus_item_id`（NULL=全局）、`status`=`active`/`archived` |
| `agent_messages` | `role`=`user`/`assistant`/`tool`/`system`；`citations_json`；`tool_calls_json`（trace） |

删除用户时 CASCADE。

## 二期预留

- 收藏夹嵌套（`categories.parent_id`）
- 一键登录（运营商取号，同属号码认证，可后加）
- 支付校验与商店回调写入 `subscriptions`

## DDL

见 [`backend/sql/001_schema.sql`](../backend/sql/001_schema.sql) 与增量 `backend/sql/015_subscriptions.sql`、`039_agent_conversations.sql`、`040_agent_conversation_focus_item.sql`
