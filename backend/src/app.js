const express = require('express');
const path = require('path');
const cors = require('cors');
const healthRouter = require('./routes/health');
const authRouter = require('./routes/auth');
const itemsRouter = require('./routes/items');
const tagsRouter = require('./routes/tags');
const systemFiltersRouter = require('./routes/systemFilters');
const homeRouter = require('./routes/home');
const usageRouter = require('./routes/usage');
const billingRouter = require('./routes/billing');
const analyticsRouter = require('./routes/analytics');

const app = express();
const publicDir = path.join(__dirname, '..', 'public');

app.use(cors());
// 客户端上报微信等整页 HTML 可能达数 MB
app.use(express.json({ limit: '8mb' }));

/** Android 短链 → 蒲公英分发页 */
app.get(['/downloads/android', '/downloads/android.apk'], (_req, res) => {
  res.redirect(302, 'https://www.pgyer.com/zouzhe-android');
});

app.use(express.static(publicDir));

app.get('/', (_req, res) => {
  res.sendFile(path.join(publicDir, 'index.html'));
});

/** App Store / 外链用的隐私政策页 */
function sendPrivacy(_req, res) {
  res.sendFile(path.join(publicDir, 'privacy.html'));
}
app.get('/privacy', sendPrivacy);
app.get('/privacy-policy', sendPrivacy);
app.get('/privacy.html', sendPrivacy);

/** App Store EULA / Terms of Use */
function sendTerms(_req, res) {
  res.sendFile(path.join(publicDir, 'terms.html'));
}
app.get('/terms', sendTerms);
app.get('/terms-of-use', sendTerms);
app.get('/eula', sendTerms);
app.get('/terms.html', sendTerms);

/** App Store Support URL */
function sendSupport(_req, res) {
  res.sendFile(path.join(publicDir, 'support.html'));
}
app.get('/support', sendSupport);
app.get('/support.html', sendSupport);

/** 使用指引与技巧 */
function sendGuide(_req, res) {
  res.sendFile(path.join(publicDir, 'guide.html'));
}
app.get('/guide', sendGuide);
app.get('/guide.html', sendGuide);

/** 分享扫码安装落地页（一键去装；完整介绍仍在首页） */
function sendGet(_req, res) {
  res.sendFile(path.join(publicDir, 'get.html'));
}
app.get('/get', sendGet);
app.get('/get.html', sendGet);

/** 条目分享落地页：预览卡 + 下载；id 由前端 pathname 解析 */
function sendShare(_req, res) {
  res.setHeader('X-Robots-Tag', 'noindex, nofollow');
  res.sendFile(path.join(publicDir, 'share.html'));
}
app.get('/s/:id', sendShare);
app.get('/share.html', sendShare);

/** 内部埋点看板（需 ANALYTICS_DASHBOARD_TOKEN；不链到官网） */
function sendAnalyticsDashboard(_req, res) {
  res.setHeader('X-Robots-Tag', 'noindex, nofollow');
  res.sendFile(path.join(publicDir, 'analytics.html'));
}
app.get('/internal/analytics', sendAnalyticsDashboard);
app.get('/analytics.html', sendAnalyticsDashboard);

/** 帮助文案编辑（需 ANALYTICS_DASHBOARD_TOKEN；不链到官网） */
function sendHelpEditor(_req, res) {
  res.setHeader('X-Robots-Tag', 'noindex, nofollow');
  res.setHeader('Cache-Control', 'no-store');
  res.sendFile(path.join(publicDir, 'help-editor.html'));
}
app.get('/internal/help', sendHelpEditor);

/** App 版本更新（需 ANALYTICS_DASHBOARD_TOKEN；不链到官网） */
function sendAppUpdateEditor(_req, res) {
  res.setHeader('X-Robots-Tag', 'noindex, nofollow');
  res.setHeader('Cache-Control', 'no-store');
  res.sendFile(path.join(publicDir, 'app-update.html'));
}
app.get('/internal/app-update', sendAppUpdateEditor);

/** 公开反馈墙 */
function sendFeedbackBoard(_req, res) {
  res.sendFile(path.join(publicDir, 'feedback-board.html'));
}
app.get('/feedback', sendFeedbackBoard);
app.get('/feedback.html', sendFeedbackBoard);

/** 意见反馈后台（需 ANALYTICS_DASHBOARD_TOKEN；不链到官网） */
function sendFeedbackAdmin(_req, res) {
  res.setHeader('X-Robots-Tag', 'noindex, nofollow');
  res.setHeader('Cache-Control', 'no-store');
  res.sendFile(path.join(publicDir, 'feedback.html'));
}
app.get('/internal/feedback', sendFeedbackAdmin);

/** 用户收藏数后台（需 ANALYTICS_DASHBOARD_TOKEN；不链到官网） */
function sendUsersAdmin(_req, res) {
  res.setHeader('X-Robots-Tag', 'noindex, nofollow');
  res.setHeader('Cache-Control', 'no-store');
  res.sendFile(path.join(publicDir, 'users.html'));
}
app.get('/internal/users', sendUsersAdmin);

/** 活跃用户排名（app_open；需 ANALYTICS_DASHBOARD_TOKEN） */
function sendActiveUsersAdmin(_req, res) {
  res.setHeader('X-Robots-Tag', 'noindex, nofollow');
  res.setHeader('Cache-Control', 'no-store');
  res.sendFile(path.join(publicDir, 'active-users.html'));
}
app.get('/internal/active-users', sendActiveUsersAdmin);

app.use('/api', healthRouter);
app.use('/api/app', require('./routes/appVersion'));
app.use('/api/public/items', require('./routes/publicItems'));
app.use('/api/public/shares', require('./routes/publicShares'));
app.use('/api/share-snapshots', require('./routes/shareSnapshots'));
app.use('/api/auth', authRouter);
app.use('/api/onboarding', require('./routes/onboarding'));
app.use('/api/feedback', require('./routes/feedback'));
app.use('/api/items', itemsRouter);
app.use('/api/wiki', require('./routes/wiki'));
app.use('/api/tags', tagsRouter);
app.use('/api/tag-modules', require('./routes/tagModules'));
app.use('/api/system-filters', systemFiltersRouter);
app.use('/api/home', homeRouter);
app.use('/api/usage', usageRouter);
app.use('/api/agent', require('./routes/agent'));
app.use('/api/billing', billingRouter);
app.use('/api/analytics', analyticsRouter);
app.use('/api/admin', require('./routes/admin'));
app.use('/api/help', require('./routes/help'));
app.use('/api', require('./routes/mediaProxy'));

app.use((err, _req, res, _next) => {
  console.error(err);
  const status = err.status || 500;
  const body = {
    message: err.message || 'Internal Server Error',
  };
  if (err.code) body.code = err.code;
  if (err.quotaKind) body.quotaKind = err.quotaKind;
  if (err.requiredPlan) body.requiredPlan = err.requiredPlan;
  if (err.feature) body.feature = err.feature;
  res.status(status).json(body);
});

module.exports = app;
