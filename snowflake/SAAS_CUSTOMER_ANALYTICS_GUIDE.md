# SaaS Customer Analytics — Snowflake 项目指南（中文）

## 这是什么

一个虚构 B2B SaaS 公司的客户分析数据模型，客户是小型家政服务企业（水管工、园艺、保洁、油漆工、暖通空调——就是 Jobber 服务的那类客户）。它回答一个 Senior BI Engineer 真正会被问的问题：

- **MRR / ARR**——每个月有多少经常性收入？它是怎么变动的？
- **Logo churn / Revenue churn**——丢的是客户数，还是收入？
- **Net revenue retention（NRR）**——老客户是在长大还是在萎缩？
- **Cohort retention**——新来的客户 cohort 是不是比老 cohort 更留得住？
- **LTV : CAC**——获客花出去的钱，赚得回来吗？

## 为什么做这个项目

Jobber 那个 hiring-manager 评估（2026-11-30）把 SaaS 业务领域评为 Weak/missing：简历里没有任何 MRR、ARR、churn、留存、CAC 或产品分析。这个项目就是对这个缺口的诚实回答——跟 mortgage-rates 项目同样的严谨度（星型模型、写明的 grain、验证检查、不藏假设），只是换了一个业务领域。

## 数据——合成数据，而且明确标注是合成的

真实公司不会公开客户级的订阅数据，所以这份数据是在 SQL 里确定性生成的（不用下载，每次运行结果都一样）。所有假设都在代码注释里写明了，绝不要把它说成是真实公司数据。**真实的是：模型、指标定义、SQL 和验证逻辑**——这些才是要展示的能力。

- 规模：500 个客户，3 个套餐，24 个月（2024-01 至 2025-12）
- 套餐价格（假设的 SMB SaaS 定价）：Starter $49/月，Growth $129/月，Scale $249/月
- 生命周期：约 70% 的客户是长生命周期的（13–24 个月），约 30% 早期流失（1–12 个月）
- 升级：约 30% 符合条件的客户会在签约后 3–11 个月升一级套餐（Starter→Growth，Growth→Scale）
- 获客成本（按渠道假设）：Organic $0，Referral 约 $40–79，Partner 约 $100–149，Paid Search 约 $150–249
- SMB SaaS 每月流失率约 5–8% 是符合小企业客户现实的

## 结构

| 层 | 内容 |
|---|---|
| `SAAS_DB.RAW` | `PLANS`（3 行价目表）、`CUSTOMERS`（500 行生成）、`SUBSCRIPTIONS`（每客户 1–2 行：初始订阅 + 可能的升级行） |
| `SAAS_DB.MARTS` | `DIM_CUSTOMER`（含 cohort_month）、`DIM_PLAN`、`DIM_DATE`（24 个月）、`FACT_SUBSCRIPTION_MONTHLY`（grain：每个客户每月一行，含 mrr、prev_mrr、is_last_month） |
| `SAAS_DB.METRICS` | `MONTHLY_MRR`（MRR 变动 + ARR）、`CHURN_RATES`（logo churn、revenue churn、NRR）、`COHORT_RETENTION`、`LTV_CAC`（一行 headline 数字） |

复用 `LEARNING_WH` 仓库（X-Small），不新建仓库。

## Grain 和口径（面试会被问到的定义）

- **Fact grain**：`(customer, month)`，客户活跃的每个月一行。订阅覆盖月份 `[start_month, end_month)`：**end month 是第一个没有 MRR 的月，也就是 churn 月**。比如一个客户 2025-03 流失，fact 行到 2025-02 为止，2025-03 记一笔 churned MRR。
- **MRR 变动（标准 SaaS 定义）**：
  - `new_mrr`——新客户第一个月的 MRR
  - `expansion_mrr`——老客户升级带来的 MRR 增加
  - `contraction_mrr`——老客户降级带来的 MRR 减少（这个模拟里没有降级，所以是 0）
  - `churned_mrr`——客户流失带走的 MRR
  - `ending_mrr = starting_mrr + new + expansion − contraction − churned`
- **Logo churn rate** = 当月流失客户数 / 月初活跃客户数（上月活跃数）。
- **Revenue churn rate** = churned MRR / starting MRR。
- **NRR（净收入留存）** = ending MRR / starting MRR（不含新客户，只看老客户的扩张−收缩−流失）。
- **Cohort retention** = 某 cohort 在第 N 个月仍活跃的客户 / 该 cohort 总人数。
- **LTV : CAC**：LTV 用的是**已实现的（realised）生命周期**（fact 表里实际观测到的活跃月数，很多客户到 2025-12 还在活跃，所以是下限，不是预测值——面试时要主动说明这一点）。Blended CAC 是全部客户的平均获客成本（含 $0 的 Organic）；Paid CAC 只算花了钱的客户。经典健康线是 LTV:CAC > 3。

## 怎么跑（Snowsight）

1. 打开 Snowsight，新建一个 SQL Worksheet。
2. 把 `saas_customer_analytics.sql` 从头到尾跑一遍（Part 0 → CHECK 6）。不需要上传任何文件——数据是 SQL 生成的。
3. 每个 CHECK 都有预期结果，数字不对就停下来查，不要跳过。
4. 跑完把这些发给我：CHECK 1 的 counts、CHECK 4（必须返回 0 行）、CHECK 5（必须是 0）、CHECK 6 的输出、`MONTHLY_MRR` 和 `LTV_CAC` 两张表。

## 验证情况

- **指标算法已在本地验证过**：用 5 个手工构造的客户（升级、流失、新签约全覆盖）验算了 MRR 变动恒等式（6 个月全部成立）、logo churn 率、cohort 留存单调性，全部通过。验证脚本的逻辑和 SQL 里的是同一套算法。
- **SQL 本身没有在 Snowflake 上跑过**——这是你的 trial 账户上第一次跑。脚本里的 CHECK 4（MRR 恒等式）就是安全网：如果实现有 transcription 错误，它会立刻报出来。

## 面试 talking points

- "Jobber 的客户是 SMB，SMB 的 churn 本来就比 enterprise 高，所以我用 5–8%/月的流失率建模，并且把 LTV 标成 realised（下限），不夸大。"
- "MRR 变动我拆成 new / expansion / contraction / churned 四项，恒等式每个月都对得上——这是 BI 里最容易被问'你这个数是怎么来的'的地方。"
- "Cohort retention 我按 signup month 分 cohort，看新 cohort 是不是比老 cohort 留得住——这是判断产品和 onboarding 有没有变好的办法。"
- "升级建模：30% 的客户会升一级套餐，这是 NRR 超过 100% 的来源；没有降级，所以 contraction 是 0，我在文档里写明了。"
- "数据是合成的，我没有假装它是真实公司数据；真实的是模型和指标定义。"
- 和 mortgage 项目的对照：两个项目是同一套手艺（星型模型、dbt 式测试思维、文档），一个是宏观利率时间序列，一个是 SaaS 客户分析——合起来说明你不是只会做一种数据。

## 简历怎么写（跑通验证之后再加，在此之前不要写）

等你把 CHECK 结果发我、数字对上之后，Jobber 简历 v2 的 portfolio 部分加一行：

> Built a Snowflake SaaS customer-analytics model on a synthetic 500-customer dataset (24 months): MRR/ARR movement, logo & revenue churn, net revenue retention, cohort retention, and LTV:CAC — all reconciled monthly (MRR identity verified, 0 diffs).

以及 skills 里可以加：MRR, Churn Analysis, Cohort Analysis, LTV:CAC, Net Revenue Retention。

## 和 mortgage 项目的关系

| | Mortgage rates | SaaS customer analytics |
|---|---|---|
| 数据 | 真实公开数据（Bank of Canada API） | 合成数据（SQL 生成，明确标注） |
| 模型 | 星型模型（dim_date/dim_rate_type/fact） | 星型模型（dim_customer/dim_plan/dim_date/fact） |
| 核心技能 | dbt、增量摄入、SCD2、测试 | MRR 变动、churn、cohort、LTV:CAC |
| 状态 | Sessions 1–3 已验证（dbt PASS=35） | 待你运行验证 |
| 代码 | `full_implementation.sql` | `saas_customer_analytics.sql` |

两个项目都放在同一个 Snowflake trial 账户、同一个 `LEARNING_WH` 仓库里，互不干扰（不同的 database：`MORTGAGE_DB` 和 `SAAS_DB`）。

## 时间线

- Trial 到期约 2026-12-22：这个项目用的 credits 很少（X-Small，500 客户 × 24 个月），跑一遍就几分钟。
- 建议顺序：先跑 mortgage 的 `full_implementation.sql`（如果你还没跑过），再跑这个——两个项目都验证完，Jobber 简历 v2 就有两个拿得出手的 portfolio 项目了。
