# GitHub 发布清单 — canadian-mortgage-rates-pipeline

现状（2026-12-02 核对）：本地仓库干净、2 个提交（mortgage pipeline + SaaS 项目），无 remote，密钥已脱敏（profiles.yml 等在 .gitignore）。只差你建空仓库这一步。

## 你做的（约 3 分钟）
1. GitHub 新建仓库，名字 `canadian-mortgage-rates-pipeline`，Public。
2. **不要勾选** "Add a README file" / .gitignore / license（保持空仓库，否则 push 会冲突）。
3. 把仓库 URL 发我（形如 https://github.com/<你的用户名>/canadian-mortgage-rates-pipeline）。

## 我做的（你发 URL 后）
```
git remote add origin <URL>
git push -u origin main   # 若默认分支是 master 则推 master 并改名
```
Push 后我会：① 在线核对仓库文件清单（确认无 profiles.yml、无账号标识）；② 把链接回给你确认；③ 更新简历 portfolio 行。

## 仓库 About 文案（建仓库时粘贴）
Description: `Canadian mortgage-rates data pipeline: dbt star schema (6 models, 28 tests, SCD2 snapshot) on DuckDB and Snowflake (35/35 checks), Airflow DAG, Databricks gold layer, plus a synthetic SaaS customer-analytics model with MRR reconciliation checks.`
Topics: `dbt` `snowflake` `duckdb` `airflow` `databricks` `analytics-engineering` `data-modeling`

## LinkedIn Featured 文案（push 后用）
标题：`Canadian Mortgage Rates Pipeline — dbt + Snowflake`
说明：`End-to-end analytics-engineering portfolio: dbt star schema with 28 automated tests and an SCD Type 2 snapshot, ported from DuckDB to Snowflake (35/35 checks passing), orchestrated with Airflow and rebuilt on Databricks. Includes a synthetic SaaS customer-analytics model (MRR movement, churn, NRR, LTV:CAC) with reconciliation checks.`

## 简历 portfolio 行（两版）
- 现在（SaaS 未验证前）：`Portfolio: Canadian mortgage-rates pipeline — dbt star schema (6 models, 28 tests, SCD2 snapshot) on DuckDB/Snowflake (35/35 checks), Airflow, Databricks · github.com/<用户名>/canadian-mortgage-rates-pipeline`
- SaaS 验证通过后加一句：`· SaaS customer-analytics model (synthetic data): MRR reconciliation, churn/NRR, cohort retention, LTV:CAC`

## 时机提醒
Snowflake 试用约 2026-12-22 到期、目标截止 12-23。仓库 push 不依赖试用期，但 Session 4 与 SaaS 验证依赖——这两件本周跑完，仓库里就能补"verified on Snowflake"的结果截图/日志，面试时更有说服力。
