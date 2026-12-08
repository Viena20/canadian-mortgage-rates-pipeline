# SaaS 客户分析模型（Snowflake，合成数据）

先说清楚：数据是编的，500 个假客户。真实公司不会把客户级订阅数据公开，所以这份数据在 SQL 里确定性生成，每次跑结果一样。假的是数据，真的是指标定义和验证逻辑。我不打算把这两件事混着说。

为什么做这个？我投 SaaS 公司的 BI 岗时被问到 MRR、churn、NRR 这些东西，我的简历里一个都没有。补课的方式就是自己建一个，把定义一个个写对，然后被自己的检查脚本打脸，再改。NRR 我第一版就写错了，写的是 ending/starting，那其实是 MRR 增长率，把新客户的钱也算进去了。后来改成标准定义：只看老客户，(starting + expansion − contraction − churned) / starting。写错过一次之后这个定义我就忘不了了，也算值。

## 模型长什么样

客户是小型家政服务企业，水管工、园艺、保洁那种。3 个套餐（$49 / $129 / $249），24 个月。

- RAW：套餐表、客户表、订阅表，SQL 生成
- MARTS：dim_customer（带 cohort_month）、dim_plan、dim_date、fact_subscription_monthly。Fact 的 grain 是每个客户每月一行，这个 grain 定下来之后其他事都好办了
- METRICS：monthly_mrr、churn_rates、cohort_retention、ltv_cac

订阅覆盖的月份是 [start_month, end_month)，end_month 是第一个没有 MRR 的月，也就是 churn 月。这个约定看着小，写错一次所有 churn 数字全错，所以我在 SQL 注释里写了三遍。

## 几个我比较在意的口径

MRR 变动拆四项：new、expansion、contraction、churned。恒等式 ending = starting + new + expansion − contraction − churned 每个月必须对上。CHECK 4 就是查这个的，返回 0 行才算过。对不上就停下来查，不许跳过，这是我给自己定的规矩，跳过一次以后每个数字都不可信。

LTV 用的是已实现生命周期，就是 fact 表里实际观测到的活跃月数。很多客户到 2025-12 还在活跃，所以这个 LTV 是下限不是预测。我在文档里写明了，面试时也会主动说。用预测 LTV 把 LTV:CAC 刷到 5 以上很容易，也很没意思。

获客成本按渠道假设的：Organic 0，Referral 几十，Partner 一百多，Paid Search 一百五到二百五。Blended CAC 把 $0 的也算进去，Paid CAC 只算花了钱的。两个都给，看的人自己选口径，但选了就得说清楚。

流失率我用每月 5–8% 建模。SMB 客户的流失本来就比 enterprise 高得多，用 enterprise 的流失率建模会得出一个很好看但完全不真实的模型。

## 怎么跑

Snowsight 里把 `saas_customer_analytics.sql` 从头跑到尾，不用上传文件。每个 CHECK 都有预期结果。CHECK 4 必须 0 行，CHECK 5 必须是 0。

验证情况说实话：指标算法我在本地用 5 个手工构造的客户验算过（升级、流失、新签都覆盖），恒等式 6 个月全对，cohort 单调性也过了。SQL 本身还没在 Snowflake 上完整跑过，这是我欠自己的一次运行，CHECK 就是为这次运行准备的安全网。跑完我会把结果补到这里，对不上我也会写出来，不藏。

## 和房贷项目的关系

同一个手艺，两个领域。房贷那个是真实公开数据加 dbt 工程化，这个是合成数据加 SaaS 指标口径。放在一起是想说明：我做数据模型的方式不依赖于业务领域，换个领域我还是会先定 grain、写检查、把假设摊开。

Yuchen Zhang，Richmond BC。PCL 做 BI 和数据方案，这个项目是我给自己补的 SaaS 课。
