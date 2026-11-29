require('dotenv').config();

module.exports = {
  port: Number(process.env.PORT) || 3001,
  mysql: {
    host: process.env.MYSQL_HOST || '127.0.0.1',
    port: Number(process.env.MYSQL_PORT) || 3306,
    user: process.env.MYSQL_USER || 'root',
    password: process.env.MYSQL_PASSWORD || '',
    database: process.env.MYSQL_DATABASE || 'collection',
  },
  auth: {
    jwtSecret: process.env.JWT_SECRET || 'dev-change-me',
    jwtAccessExpires: process.env.JWT_ACCESS_EXPIRES || '7d',
    refreshExpiresDays: Number(process.env.REFRESH_EXPIRES_DAYS) || 30,
    /** 开发阶段写死验证码；正式环境关掉后走阿里云 */
    smsDevMode: process.env.SMS_DEV_MODE !== 'false',
    smsDevCode: process.env.SMS_DEV_CODE || '123456',
    /** App Store 审核白名单：手机号不发真实短信，用固定验证码登录（生产 SMS_DEV_MODE=false 仍生效）。SMS_REVIEW_PHONE 支持逗号分隔多号 */
    smsReviewPhones: String(process.env.SMS_REVIEW_PHONE || '15868843247')
      .split(/[,，\s]+/)
      .map((s) => s.trim())
      .filter(Boolean),
    smsReviewCode: process.env.SMS_REVIEW_CODE || '888888',
  },
  aliyun: {
    accessKeyId: process.env.ALIYUN_ACCESS_KEY_ID || '',
    accessKeySecret: process.env.ALIYUN_ACCESS_KEY_SECRET || '',
    signName: process.env.ALIYUN_SMS_SIGN_NAME || '',
    templateCode: process.env.ALIYUN_SMS_TEMPLATE_CODE || '',
    /** 与控制台赠送模板变量一致；##code## 表示由阿里云生成并可核验 */
    templateParam:
      process.env.ALIYUN_SMS_TEMPLATE_PARAM ||
      JSON.stringify({ code: '##code##', min: '5' }),
    /** @deprecated 旧 NLS FileTrans，已迁移至百炼 Fun-ASR */
    nlsAppKey: process.env.ALIYUN_NLS_APP_KEY || '',
    nlsEndpoint:
      process.env.ALIYUN_NLS_ENDPOINT ||
      'http://filetrans.cn-shanghai.aliyuncs.com',
    /** 百炼 Fun-ASR 录音文件识别模型 */
    asrModel: process.env.ALIYUN_ASR_MODEL || 'fun-asr',
    /** 转写前托管防盗链 CDN（B 站等） */
    oss: {
      region: process.env.ALIYUN_OSS_REGION || '',
      bucket: process.env.ALIYUN_OSS_BUCKET || '',
      prefix: process.env.ALIYUN_OSS_PREFIX || 'transcript-cache/',
      endpoint: process.env.ALIYUN_OSS_ENDPOINT || '',
      transcriptTimeoutMs: Number(process.env.ALIYUN_OSS_TRANSCRIPT_TIMEOUT_MS) || 900000,
      transcriptDownloadTimeoutMs:
        Number(process.env.ALIYUN_OSS_TRANSCRIPT_DOWNLOAD_TIMEOUT_MS) || 900000,
    },
    /** 转写说话人后处理（毫秒 / 字） */
    asrSpeakerGapMs: Number(process.env.ALIYUN_ASR_SPEAKER_GAP_MS) || 600,
    asrSpeakerOrphanMaxChars:
      Number(process.env.ALIYUN_ASR_SPEAKER_ORPHAN_MAX_CHARS) || 15,
    /** 转写时长硬上限（秒）；默认 1 小时；设 0 关闭硬限 */
    asrMaxDurationSec:
      process.env.ALIYUN_ASR_MAX_DURATION_SEC != null &&
      String(process.env.ALIYUN_ASR_MAX_DURATION_SEC).trim() !== ''
        ? Number(process.env.ALIYUN_ASR_MAX_DURATION_SEC)
        : 3600,
    /** 百炼 DashScope（AI 标签/导图） */
    dashScopeApiKey: process.env.DASHSCOPE_API_KEY || '',
    dashScopeBaseUrl:
      process.env.DASHSCOPE_BASE_URL ||
      'https://dashscope.aliyuncs.com/compatible-mode/v1',
    /** 百炼 API 根（转写等非 compatible-mode 接口）；默认同域推导 */
    dashScopeApiRoot: process.env.DASHSCOPE_API_ROOT || '',
    /** 脑图等默认模型 */
    aiModel: process.env.ALIYUN_AI_MODEL || 'qwen3.8-max',
    /** 遗留标签建议 / 收藏页归类建议（与助手分开；调用量大，默认 flash） */
    aiModelTags: process.env.ALIYUN_AI_MODEL_TAGS || 'qwen3.8-flash',
    /**
     * AI Agent 编排（规划/回答/深挖解读；与 ALIYUN_AI_MODEL_TAGS 打标独立）。
     * 解读已收束到助手，不再单独配置 SUMMARY 模型。
     */
    aiModelAgent: process.env.ALIYUN_AI_MODEL_AGENT || 'qwen3.8-flash',
    /**
     * Agentic Search / 库内检索 ReAct（可与 AGENT 分开配更便宜型号）。
     * 未设时回退 aiModelAgent。
     */
    aiModelAgentSearch:
      process.env.ALIYUN_AI_MODEL_AGENT_SEARCH ||
      process.env.ALIYUN_AI_MODEL_AGENT ||
      'qwen3.8-flash',
    /** 图集成文 VL 看图（draft_gallery_article） */
    aiModelAgentVision:
      process.env.ALIYUN_AI_MODEL_AGENT_VISION || 'qwen3-vl-plus',
    /** 图成文最多送入模型的图数（尽量全图；向量库仍单独限 6） */
    galleryDraftMaxImages:
      Number(process.env.GALLERY_DRAFT_MAX_IMAGES) || 24,
    /** 收藏知识库 embedding（OpenAI 兼容 /embeddings） */
    embeddingModel:
      process.env.ALIYUN_EMBEDDING_MODEL || 'qwen3.7-text-embedding-flash',
    embeddingDims: Number(process.env.ALIYUN_EMBEDDING_DIMS) || 1024,
    /**
     * 图集真图向量（DashScope 原生 multimodal-embedding，与文本向量不同空间）。
     * 查询时用同模型嵌文本，再与图片向量比余弦。默认 Qwen-VL-Embedding。
     */
    multimodalEmbeddingModel:
      process.env.ALIYUN_MULTIMODAL_EMBEDDING_MODEL || 'qwen3-vl-embedding',
    /** 多模态向量维度（qwen3-vl-embedding 支持；v1 固定 1024 忽略此参） */
    multimodalEmbeddingDims:
      Number(process.env.ALIYUN_MULTIMODAL_EMBEDDING_DIMS) || 1024,
    /** false 时助手检索仍只用关键词 */
    agentKbEnabled: process.env.AGENT_KB_ENABLED !== 'false',
    /**
     * 看板 embedding 费用估（元 / 百万 token，华北2 目录价；可 env 覆盖）
     * text = qwen3.7-text-embedding-flash；vl* = qwen3-vl-embedding
     */
    embeddingCostYuanPerMillion: {
      text: Number(process.env.EMBEDDING_COST_TEXT_PER_M) || 0.125,
      vlText: Number(process.env.EMBEDDING_COST_VL_TEXT_PER_M) || 0.7,
      vlImage: Number(process.env.EMBEDDING_COST_VL_IMAGE_PER_M) || 1.8,
    },
  },
  /**
   * 月额度：free / basic / prince / emperor；USAGE_ENFORCING 控制触顶（默认 true）
   */
  usage: {
    enforcing: process.env.USAGE_ENFORCING !== 'false',
    freeItemLimit: Number(process.env.FREE_ITEM_LIMIT) || 100,
    /** 免费用户 AI/转写均为 0（不可用）；basic 仅无限收藏 */
    freeAiTokensPerMonth: Number(process.env.FREE_AI_TOKENS_PER_MONTH) || 0,
    freeTranscriptMinutesPerMonth:
      Number(process.env.FREE_TRANSCRIPT_MINUTES_PER_MONTH) || 0,
    princeAiTokensPerMonth:
      Number(process.env.PRINCE_AI_TOKENS_PER_MONTH) || 2000000,
    princeTranscriptMinutesPerMonth:
      Number(process.env.PRINCE_TRANSCRIPT_MINUTES_PER_MONTH) || 200,
    emperorAiTokensPerMonth:
      Number(process.env.EMPEROR_AI_TOKENS_PER_MONTH) || 3200000,
    emperorTranscriptMinutesPerMonth:
      Number(process.env.EMPEROR_TRANSCRIPT_MINUTES_PER_MONTH) || 400,
    /**
     * 月付免费试用额度占正式月额度的比例（默认 1/4）。
     * 也可用 TRIAL_* 绝对值覆盖。
     */
    trialQuotaFraction: (() => {
      const raw = Number(process.env.TRIAL_QUOTA_FRACTION);
      return Number.isFinite(raw) && raw > 0 && raw <= 1 ? raw : 0.25;
    })(),
    trialPrinceAiTokensPerMonth:
      process.env.TRIAL_PRINCE_AI_TOKENS_PER_MONTH != null &&
      process.env.TRIAL_PRINCE_AI_TOKENS_PER_MONTH !== ''
        ? Number(process.env.TRIAL_PRINCE_AI_TOKENS_PER_MONTH)
        : null,
    trialPrinceTranscriptMinutesPerMonth:
      process.env.TRIAL_PRINCE_TRANSCRIPT_MINUTES_PER_MONTH != null &&
      process.env.TRIAL_PRINCE_TRANSCRIPT_MINUTES_PER_MONTH !== ''
        ? Number(process.env.TRIAL_PRINCE_TRANSCRIPT_MINUTES_PER_MONTH)
        : null,
    trialEmperorAiTokensPerMonth:
      process.env.TRIAL_EMPEROR_AI_TOKENS_PER_MONTH != null &&
      process.env.TRIAL_EMPEROR_AI_TOKENS_PER_MONTH !== ''
        ? Number(process.env.TRIAL_EMPEROR_AI_TOKENS_PER_MONTH)
        : null,
    trialEmperorTranscriptMinutesPerMonth:
      process.env.TRIAL_EMPEROR_TRANSCRIPT_MINUTES_PER_MONTH != null &&
      process.env.TRIAL_EMPEROR_TRANSCRIPT_MINUTES_PER_MONTH !== ''
        ? Number(process.env.TRIAL_EMPEROR_TRANSCRIPT_MINUTES_PER_MONTH)
        : null,
    /** @deprecated 等同太子 AI */
    proAiTokensPerMonth:
      Number(process.env.PRO_AI_TOKENS_PER_MONTH) ||
      Number(process.env.PRINCE_AI_TOKENS_PER_MONTH) ||
      2000000,
    /** @deprecated 等同帝王转写 */
    proTranscriptMinutesPerMonth:
      Number(process.env.PRO_TRANSCRIPT_MINUTES_PER_MONTH) ||
      Number(process.env.EMPEROR_TRANSCRIPT_MINUTES_PER_MONTH) ||
      400,
  },
  /**
   * Apple IAP（App Store Server API）
   * 密钥：App Store Connect → 用户和访问 → 密钥 → In-App Purchase
   */
  appleIap: {
    issuerId: process.env.APPLE_IAP_ISSUER_ID || '',
    keyId: process.env.APPLE_IAP_KEY_ID || '',
    /** PEM 内容；可用 \\n 换行。也可设 APPLE_IAP_PRIVATE_KEY_PATH */
    privateKey: (process.env.APPLE_IAP_PRIVATE_KEY || '').replace(/\\n/g, '\n'),
    privateKeyPath: process.env.APPLE_IAP_PRIVATE_KEY_PATH || '',
    bundleId:
      process.env.APPLE_IAP_BUNDLE_ID || 'com.bufang.supercollection',
    productMonthly:
      process.env.APPLE_IAP_PRODUCT_MONTHLY ||
      'com.bufang.supercollection.monthly',
    productYearly:
      process.env.APPLE_IAP_PRODUCT_YEARLY ||
      'com.bufang.supercollection.yearly',
    productPrinceMonthly:
      process.env.APPLE_IAP_PRODUCT_PRINCE_MONTHLY ||
      process.env.APPLE_IAP_PRODUCT_MONTHLY ||
      'com.bufang.supercollection.monthly',
    productPrinceYearly:
      process.env.APPLE_IAP_PRODUCT_PRINCE_YEARLY ||
      process.env.APPLE_IAP_PRODUCT_YEARLY ||
      'com.bufang.supercollection.yearly',
    productEmperorMonthly:
      process.env.APPLE_IAP_PRODUCT_EMPEROR_MONTHLY ||
      'com.bufang.supercollection.emperor.monthly',
    productEmperorYearly:
      process.env.APPLE_IAP_PRODUCT_EMPEROR_YEARLY ||
      'com.bufang.supercollection.emperor.yearly',
    /** 普通会员月付 / 年付（仅识别已购；新购主售买断） */
    productBasicMonthly:
      process.env.APPLE_IAP_PRODUCT_BASIC_MONTHLY ||
      'com.bufang.supercollection.basic.monthly',
    productBasicYearly:
      process.env.APPLE_IAP_PRODUCT_BASIC_YEARLY ||
      'com.bufang.supercollection.basic.yearly',
    /** 普通会员非消耗型一次买断（永久无限收藏） */
    productBasic:
      process.env.APPLE_IAP_PRODUCT_BASIC ||
      'com.bufang.supercollection.basic',
    /** auto | production | sandbox */
    env: process.env.APPLE_IAP_ENV || 'auto',
  },
  /**
   * 微信支付 APP（Android）
   * 商户未开通时 WECHAT_PAY_ENABLED=false / 密钥不全 → configured=false
   */
  wechatPay: {
    enabled: process.env.WECHAT_PAY_ENABLED === 'true',
    appId: process.env.WECHAT_PAY_APP_ID || '',
    mchId: process.env.WECHAT_PAY_MCH_ID || '',
    apiV3Key: process.env.WECHAT_PAY_API_V3_KEY || '',
    serialNo: process.env.WECHAT_PAY_SERIAL_NO || '',
    privateKey: (process.env.WECHAT_PAY_PRIVATE_KEY || '').replace(/\\n/g, '\n'),
    privateKeyPath: process.env.WECHAT_PAY_PRIVATE_KEY_PATH || '',
    notifyUrl: process.env.WECHAT_PAY_NOTIFY_URL || '',
    /** 价格（分）；0 表示未定价不可购 */
    pricesFen: {
      basicLifetime: Number(process.env.WECHAT_PAY_PRICE_BASIC_LIFETIME_FEN) || 0,
      princeMonthly: Number(process.env.WECHAT_PAY_PRICE_PRINCE_MONTHLY_FEN) || 0,
      princeYearly: Number(process.env.WECHAT_PAY_PRICE_PRINCE_YEARLY_FEN) || 0,
      emperorMonthly:
        Number(process.env.WECHAT_PAY_PRICE_EMPEROR_MONTHLY_FEN) || 0,
      emperorYearly:
        Number(process.env.WECHAT_PAY_PRICE_EMPEROR_YEARLY_FEN) || 0,
    },
  },
  /** 内部埋点看板；未配置则 summary API / 页面拒绝访问 */
  analyticsDashboardToken: process.env.ANALYTICS_DASHBOARD_TOKEN || '',
};
