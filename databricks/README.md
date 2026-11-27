# Databricks gold layer — 说明

## 文件
- `gold_layer_notebook.py` — 要导入 Databricks 的 notebook
  （Databricks notebook source 格式）。在 Databricks 里：
  Workspace → Import → 选这个文件，就能逐 cell 运行。

## 前置条件
1. **Databricks Free Edition** 账号（不是 14 天试用版）。
   试用版要工作邮箱且 14 天到期；Free Edition 个人版不过期。
2. 本地 Silver 数据：`data/silver/mortgage_rates.csv`
   （notebook 的 Cell 1 跑完后，按 cell 里的说明上传到 volume）。

## notebook 做什么（和 dbt 版一一对应）
| Databricks | 本地 dbt 对应 |
|---|---|
| Cell 1 建 schema + volume | Unity Catalog 结构准备 |
| Cell 2 CSV → `silver_mortgage_rates` Delta 表 | Silver 层 |
| Cell 3 `dim_rate_type` | stg_rate_types + dim_rate_type |
| Cell 4 `dim_date`（sequence 生成日期） | dim_date（generate_series） |
| Cell 5 `dim_geography`（1 行） | dim_geography |
| Cell 6 `fact_mortgage_rates`（含利差） | fact_mortgage_rates |
| Cell 7 校验查询（应全为 0） | dbt test 的核心检查 |
| Cell 8 对账 + DESCRIBE DETAIL | 行数核对 + 证明是 Delta 表 |

## 完成标准
silver = fact = 161 行（以当时 CSV 为准）、dim_rate_type = 3 行、
校验全 0、DESCRIBE DETAIL 显示 format = delta。
跑通后把结果截图留存 —— 这是面试展示的证据。
