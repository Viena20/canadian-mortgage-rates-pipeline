# 这个项目到底是什么 — 一步一步讲清楚（中文版）

项目位置：`yuchen-portfolio-fabric-de/`
一句话：**把加拿大央行的官方利率数据，用"生产级"的数据工程流程
（抓取 → 清洗 → 建模 → 测试 → 历史追踪 → 调度）做成一张能直接
喂给 Power BI 的星型模型。** 本地仓库是 DuckDB，工具是 dbt Core。

---

## 第 0 步：数据是什么

来源：加拿大央行 **Valet API**（官方、免费、不用注册、不用 key）。
只用了三个利率序列，都是全国数据，没有编造任何地区/银行拆分：

| 序列代码 | 是什么 | 频率 |
|---|---|---|
| V80691335 | 5 年期常规房贷利率 | 每周 |
| V80691311 | 最优惠利率（Prime rate） | 每周 |
| V39079 | 隔夜利率目标（政策利率） | 每工作日 |

## 第 1 步：抓取 — `python/ingest.py`

做四件事（这就是 medallion 架构的前两层）：

1. **Bronze**：API 返回的原始 JSON 原封不动存进 `data/bronze/`
   （带时间戳的文件名）。原始数据永不修改，出问题能回溯。
2. **校验**：每一行都检查 — 日期能解析、利率是数字、且在 0–30%
   合理区间内。不合格的行**记日志并丢弃**，绝不偷偷"修正"。
3. **Silver**：解析成整洁的长表存 `data/silver/mortgage_rates.csv`，
   一行 = 一个序列在一天的一个利率值，共 5 列：
   `observation_date | series_code | series_label | rate_pct | source`。
4. **增量（watermark）**：读 `_watermark.json` 里每个序列已有的最大
   日期，只追加新的 (日期, 序列) 组合。重复跑是安全的空操作。
   2026-11-20 的一次真实运行追加了 3 行，总数 158 → **161 行**。

## 第 2 步：dbt 建模 — staging 层（`models/staging/`）

dbt 做的事：把 SQL 模板编译成真正的表/视图，并管理依赖顺序。

- `stg_rates`：把 Silver CSV 读进来，转类型（日期、数字），按
  (日期, 序列) 去重。**只有清洗，没有业务逻辑** —— 这是规矩，
  业务逻辑只准出现在 marts 层，那里才有测试覆盖。
- `stg_rate_types`：从数据里提炼出三个序列的维度属性，用 CASE
  给每个序列打上类别（mortgage / prime / policy）和频率
  （weekly / business_daily）。

## 第 3 步：dbt 建模 — marts 层 / Gold（`models/marts/`，星型模型）

- `dim_date`：日期维度，从最早到最晚观测日一天一行，
  主键是 YYYYMMDD 整数（如 20261119），带年/季/月等列。
- `dim_rate_type`：利率类型维度，一行一个序列，主键是
  md5(series_code) 代理键。Power BI 切片器应该用这张表。
- `dim_geography`：只有 1 行（Canada 全国）。因为源数据就是全国
  数据 —— 这张表的注释里写明了：**不编造地区拆分**。
- `fact_mortgage_rates`：事实表，一行 = 一天 × 一个序列。除了利率
  本身，还在 SQL 里算好两个业务指标（以前在 Power BI 里用 DAX
  算的东西，全部上移到这里，这样才能被测试）：
  - `spread_vs_policy_pp` = 当天该利率 − 政策利率
  - `spread_vs_prime_pp` = 当天该利率 − Prime 利率
  - 关键诚实点：周频和日频对不上的日子，spread 就是 **NULL**，
    不做静默前向填充（forward-fill）—— 没有的数据不假装有。

## 第 4 步：测试 — `models/schema.yml`，共 28 个

`dbt test` 全过才算数。测的是四类东西：

- **not_null ×17**（含源表 3 个）：关键列不许为空。
- **unique ×6**：每张维度的主键不许重复。
- **relationships ×3**：事实表的外键必须能在维度表里找到
  （不许有"孤儿"事实行）。
- **accepted_values ×1**：rate_category 只许是
  mortgage / prime / policy / other。
- **expression_is_true ×1**（dbt_utils）：每条利率必须 0 < x ≤ 30。

原则（写在 schema.yml 注释里）：**测试失败 = 数据有问题，
去查数据，不许删测试。**

## 第 5 步：Build #1 — dbt Snapshot / SCD Type 2（`snapshots/`）

问题：`dim_rate_type` 的标签/类别如果哪天变了（央行改名、分类
调整），普通表会直接覆盖，历史就没了。

解法：`snap_rate_types.sql` 用 dbt snapshot，`check` 策略盯住
`series_label / rate_category / frequency` 三列。每次运行 dbt
会对比：一旦某列变了，就把旧版本关掉（填 `dbt_valid_to`），
插入新版本（`dbt_valid_to` 为空 = 当前生效）。这就是数仓经典
概念 **SCD Type 2（缓慢变化维度类型 2）**。

演示（隔离副本，真实数据没动）：把 V39079 的名字模拟改掉后
重跑，表里变成 4 行 —— V39079 有新旧两个版本，另外两个序列
各 1 行不受影响。全量 `dbt build` = 6 模型 + 28 测试 + 1
snapshot = **PASS=35**。

## 第 6 步：Build #3 — Airflow 调度（`orchestration/`）

`dags/mortgage_rates_pipeline.py`，一个 DAG 五个 task：

```
ingest_rates → dbt_run → dbt_snapshot → dbt_test → verify_counts
```

- 为什么拆成 5 个 task：失败只失败在一步，可以单独重试那一步，
  不用从头再来；`dbt_test` 是硬门槛 —— 测试挂了整个 DAG 就
  失败，数据不会被标记为"已验证"。
- 配置：`@daily` 每日调度、catchup=False、每个 task retries=1。
- 2026-11-20 真实运行：5 个 task 全部 SUCCESS，日志在
  `orchestration/airflow_demo_run.log`。

## 第 7 步：Build #2 — Databricks（待做）

计划：把 Silver CSV 搬进 Databricks，在 Unity Catalog 里用
Spark SQL 把 Gold 层（维度 + 事实）重建成 **Delta 表**，再跑
等价校验。目的：证明同一套维度建模换到 Spark/Databricks 上
也能做 —— 这正是 Asana JD 里 "Databricks preferred" 那一条。

⚠️ 注册时**不要**用 "Databricks for work" 的 14 天试用页
（要工作邮箱、14 天到期）。点页面左下角的
**"Get Free Edition"** —— 个人版，没有到期问题，用 Gmail 注册。

---

## 面试时怎么定位这三件

都是**个人项目**，如实说。PCL 的生产对应物是 Fabric Lakehouse、
Power BI 语义模型和 Power Automate —— 概念一一对应：
staging→marts 对应 medallion 分层，snapshot 对应维度历史管理，
Airflow 对应调度编排。详见 `INTERVIEW_PREP.md`。
