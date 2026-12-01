# Week 2 Run Sheet — SaaS 验证 + Session 4 + GitHub 推送

准备于 2026-12-01。顺序：先投 Jobber（当天），再跑这个。SaaS 项目**不需要**赶在 Jobber 投递前验证——没验证的 bullet 不能写进简历，Jobber 用 v1 + 你今早的量化答案投；SaaS 验证完是给面试和后面申请用的。

Snowflake 试用期约 2026-12-22 到期，目标截止 2026-12-23，所以这周跑完最稳。

## 1. SaaS Customer Analytics（约 20 分钟）

文件：`snowflake/saas_customer_analytics.sql` + `snowflake/SAAS_CUSTOMER_ANALYTICS_GUIDE.md`

1. Snowsight 新建 Worksheet，粘贴 SQL，从头跑到尾（复用 `LEARNING_WH`，不新建仓库）。
2. 闲置后第一条查询可能等 1–2 分钟（仓库恢复），别取消。
3. 跑完把这几样发回来：
   - CHECK 1 结果
   - CHECK 4（MRR 恒等式，必须 0 行）
   - CHECK 5（必须 0）
   - CHECK 6 结果
   - `MONTHLY_MRR` 和 `LTV_CAC` 两张表
4. 数字对上之后：Muse 把 SaaS bullet 写进后续简历（标注 synthetic data），并把验证结果记进仓库 README。

注意：数据是合成的（500 客户、确定性生成），面试时说清楚——真实的是模型、指标定义和 SQL。

## 2. Session 4 — Snowflake 原生特性（约 25 分钟，如还没跑）

文件：`snowflake/session4_native_features.sql`（全部在 SANDBOX，不动 SILVER/GOLD）

三个内容：zero-copy clone、Time Travel、COPY INTO 批量加载。

跑完对三个数：
- clone：161 行
- COPY 加载：161 行（三个 series 分别 53 / 53 / 55）
- Time Travel：改前改后的利率都记下来

如果你 11 月 30 日已经跑过了，把这三个数发我就行，我记成已验证，第一周正式收尾。

## 3. GitHub 推送（约 10 分钟，需要你操作一步）

本地仓库已就绪（首个 commit 2026-11-26，敏感文件已 git-ignore，账号信息已 scrub）。

1. 你在 GitHub 建一个空仓库，建议名 `canadian-mortgage-rates-pipeline`（不要勾选自动生成 README）。
2. 把仓库 URL 发我，我来 push。
3. Push 后：LinkedIn Featured 挂仓库链接；后续简历 portfolio 行加 GitHub 链接。

SaaS 两个文件已在本地 commit；Snowflake 验证通过后再 push 也不迟，或者先 push、验证后补一个 commit 更新 README 里的验证结果。

## 完成标准

- [ ] SaaS CHECK 1/4/5/6 + MONTHLY_MRR/LTV_CAC 发回并核对通过
- [ ] Session 4 三个数发回（或确认已跑过）
- [ ] GitHub 仓库建好并 push，LinkedIn Featured 已挂
