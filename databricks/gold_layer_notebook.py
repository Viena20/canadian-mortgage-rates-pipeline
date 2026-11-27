# Databricks notebook source
# MAGIC %md
# MAGIC # Gold layer on Databricks — mortgage rates portfolio project
# MAGIC
# MAGIC 把本地 dbt 项目（DuckDB）的 Gold 层搬到 Databricks：
# MAGIC Silver CSV → Unity Catalog 里的 **Delta 表**（维度 + 事实，星型模型），
# MAGIC 逻辑和 dbt 版本一一对应，最后跑等价的数据校验。
# MAGIC
# MAGIC **运行顺序很重要**：先跑 Cell 1 建好 schema 和 volume，
# MAGIC 然后按 Cell 1 后面的说明把 CSV 上传进 volume，再继续跑后面的 cell。

# COMMAND ----------

# MAGIC %md
# MAGIC ## Cell 1 — 建 catalog 结构（schema + volume）
# MAGIC 如果报错说 catalog `workspace` 不存在：看左侧 Catalog 面板里
# MAGIC 你的 catalog 叫什么名字，把下面和后面所有 `workspace` 换掉。

# COMMAND ----------

spark.sql("CREATE SCHEMA IF NOT EXISTS workspace.mortgage_rates")
spark.sql("CREATE VOLUME IF NOT EXISTS workspace.mortgage_rates.raw")
spark.sql("USE CATALOG workspace")
spark.sql("USE SCHEMA mortgage_rates")
print("schema + volume ready")

# COMMAND ----------

# MAGIC %md
# MAGIC ## ⏸ 先上传数据，再跑 Cell 2
# MAGIC 1. 左侧点 **Catalog** → `workspace` → `mortgage_rates` → `raw` (volume)
# MAGIC 2. 点 **Upload to this volume**，选本地项目里的
# MAGIC    `data/silver/mortgage_rates.csv`
# MAGIC 3. 上传完后它的路径应该是：
# MAGIC    `/Volumes/workspace/mortgage_rates/raw/mortgage_rates.csv`
# MAGIC
# MAGIC 上传好了再继续。

# COMMAND ----------

# MAGIC %md
# MAGIC ## Cell 2 — 读 CSV，落成 Silver Delta 表

# COMMAND ----------

silver = (
    spark.read.option("header", True)
    .option("inferSchema", True)
    .csv("/Volumes/workspace/mortgage_rates/raw/mortgage_rates.csv")
    .selectExpr(
        "CAST(observation_date AS DATE) AS observation_date",
        "CAST(series_code AS STRING) AS series_code",
        "CAST(series_label AS STRING) AS series_label",
        "CAST(rate_pct AS DOUBLE) AS rate_pct",
        "CAST(source AS STRING) AS source_system",
    )
)
silver.write.mode("overwrite").saveAsTable("silver_mortgage_rates")
print("silver_mortgage_rates rows:", silver.count())

# COMMAND ----------

# MAGIC %md
# MAGIC ## Cell 3 — dim_rate_type（对应 dbt 的 stg_rate_types + dim_rate_type）

# COMMAND ----------

# MAGIC %sql
# MAGIC CREATE OR REPLACE TABLE dim_rate_type AS
# MAGIC SELECT
# MAGIC     md5(series_code) AS rate_type_key,
# MAGIC     series_code,
# MAGIC     series_label,
# MAGIC     CASE
# MAGIC         WHEN series_code = 'V80691335' THEN 'mortgage'
# MAGIC         WHEN series_code = 'V80691311' THEN 'prime'
# MAGIC         WHEN series_code = 'V39079' THEN 'policy'
# MAGIC         ELSE 'other'
# MAGIC     END AS rate_category,
# MAGIC     CASE
# MAGIC         WHEN series_code = 'V39079' THEN 'business_daily'
# MAGIC         ELSE 'weekly'
# MAGIC     END AS frequency
# MAGIC FROM (SELECT DISTINCT series_code, series_label FROM silver_mortgage_rates)

# COMMAND ----------

# MAGIC %md
# MAGIC ## Cell 4 — dim_date（日期维度，Spark 用 sequence 生成日期序列）

# COMMAND ----------

# MAGIC %sql
# MAGIC CREATE OR REPLACE TABLE dim_date AS
# MAGIC WITH bounds AS (
# MAGIC     SELECT MIN(observation_date) AS min_date, MAX(observation_date) AS max_date
# MAGIC     FROM silver_mortgage_rates
# MAGIC ),
# MAGIC dates AS (
# MAGIC     SELECT explode(sequence(min_date, max_date, INTERVAL 1 DAY)) AS d FROM bounds
# MAGIC )
# MAGIC SELECT
# MAGIC     CAST(date_format(d, 'yyyyMMdd') AS INT) AS date_key,
# MAGIC     d AS full_date,
# MAGIC     YEAR(d) AS year_number,
# MAGIC     QUARTER(d) AS quarter_number,
# MAGIC     MONTH(d) AS month_number,
# MAGIC     date_format(d, 'MMMM') AS month_name,
# MAGIC     DAY(d) AS day_of_month
# MAGIC FROM dates

# COMMAND ----------

# MAGIC %md
# MAGIC ## Cell 5 — dim_geography（只有一行：源数据是全国数据，不编造地区拆分）

# COMMAND ----------

# MAGIC %sql
# MAGIC CREATE OR REPLACE TABLE dim_geography AS
# MAGIC SELECT
# MAGIC     1 AS geography_key,
# MAGIC     'Canada' AS country,
# MAGIC     'Canada — national' AS region,
# MAGIC     'National series — no regional split in the Bank of Canada source' AS region_note

# COMMAND ----------

# MAGIC %md
# MAGIC ## Cell 6 — fact_mortgage_rates（事实表 + 利差，和 dbt 版同样的业务逻辑）
# MAGIC 周频/日频对不上的日子利差是 NULL，不做静默填充。

# COMMAND ----------

# MAGIC %sql
# MAGIC CREATE OR REPLACE TABLE fact_mortgage_rates AS
# MAGIC WITH reference_rates AS (
# MAGIC     SELECT
# MAGIC         observation_date,
# MAGIC         MAX(CASE WHEN series_code = 'V39079' THEN rate_pct END) AS policy_rate_pct,
# MAGIC         MAX(CASE WHEN series_code = 'V80691311' THEN rate_pct END) AS prime_rate_pct
# MAGIC     FROM silver_mortgage_rates
# MAGIC     GROUP BY observation_date
# MAGIC )
# MAGIC SELECT
# MAGIC     md5(concat(CAST(b.observation_date AS STRING), '|', b.series_code)) AS mortgage_rate_key,
# MAGIC     CAST(date_format(b.observation_date, 'yyyyMMdd') AS INT) AS date_key,
# MAGIC     md5(b.series_code) AS rate_type_key,
# MAGIC     1 AS geography_key,
# MAGIC     b.observation_date,
# MAGIC     b.series_code,
# MAGIC     b.rate_pct,
# MAGIC     r.policy_rate_pct,
# MAGIC     r.prime_rate_pct,
# MAGIC     CASE WHEN b.series_code = 'V39079' THEN NULL
# MAGIC          ELSE b.rate_pct - r.policy_rate_pct END AS spread_vs_policy_pp,
# MAGIC     CASE WHEN b.series_code = 'V80691311' THEN NULL
# MAGIC          ELSE b.rate_pct - r.prime_rate_pct END AS spread_vs_prime_pp
# MAGIC FROM silver_mortgage_rates b
# MAGIC LEFT JOIN reference_rates r ON b.observation_date = r.observation_date

# COMMAND ----------

# MAGIC %md
# MAGIC ## Cell 7 — 校验（对应 dbt 的 28 个测试的核心几项，全部应该返回 0）

# COMMAND ----------

# MAGIC %sql
# MAGIC SELECT
# MAGIC   (SELECT COUNT(*) FROM fact_mortgage_rates WHERE rate_pct IS NULL) AS null_rate_rows,
# MAGIC   (SELECT COUNT(*) FROM fact_mortgage_rates f
# MAGIC      LEFT JOIN dim_rate_type d ON f.rate_type_key = d.rate_type_key
# MAGIC      WHERE d.rate_type_key IS NULL) AS orphan_fact_rows,
# MAGIC   (SELECT COUNT(*) FROM (
# MAGIC      SELECT mortgage_rate_key FROM fact_mortgage_rates
# MAGIC      GROUP BY mortgage_rate_key HAVING COUNT(*) > 1)) AS duplicate_key_groups,
# MAGIC   (SELECT COUNT(*) FROM silver_mortgage_rates
# MAGIC      WHERE rate_pct <= 0 OR rate_pct > 30) AS out_of_range_rows

# COMMAND ----------

# MAGIC %md
# MAGIC ## Cell 8 — 对账 + 看一眼成果

# COMMAND ----------

# MAGIC %sql
# MAGIC SELECT 'silver' AS layer, COUNT(*) AS rows_ FROM silver_mortgage_rates
# MAGIC UNION ALL SELECT 'fact', COUNT(*) FROM fact_mortgage_rates
# MAGIC UNION ALL SELECT 'dim_rate_type', COUNT(*) FROM dim_rate_type

# COMMAND ----------

# MAGIC %sql
# MAGIC DESCRIBE DETAIL fact_mortgage_rates

# COMMAND ----------

# MAGIC %sql
# MAGIC SELECT f.observation_date, d.series_label, f.rate_pct,
# MAGIC        f.spread_vs_policy_pp, f.spread_vs_prime_pp
# MAGIC FROM fact_mortgage_rates f
# MAGIC JOIN dim_rate_type d ON f.rate_type_key = d.rate_type_key
# MAGIC ORDER BY f.observation_date DESC, d.series_label
# MAGIC LIMIT 9

# COMMAND ----------

# MAGIC %md
# MAGIC ## ✅ 完成标准
# MAGIC - Cell 2 输出 silver 行数 = **161**（和本地 Silver CSV 一致；
# MAGIC   以后 ingest 拉了新数据，这个数会变大，以 CSV 实际行数为准）
# MAGIC - Cell 7 四个校验值全部 = **0**
# MAGIC - Cell 8 对账：silver = fact = 161，dim_rate_type = 3；
# MAGIC   `DESCRIBE DETAIL` 里 format = **delta**
# MAGIC - 最后一个查询能看到最近日期的三个利率和它们的利差
# MAGIC
# MAGIC 这就证明了：同一套维度建模（staging → 星型 Gold 层 + 校验）
# MAGIC 在 Databricks / Spark SQL + Delta Lake + Unity Catalog 上完整跑通。
