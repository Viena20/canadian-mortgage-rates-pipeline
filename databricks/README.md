# Databricks gold layer

`gold_layer_notebook.py` 是要导入 Databricks 的 notebook（Workspace → Import，选这个文件，逐 cell 跑）。

账号用 Free Edition 就够了，个人版不过期。14 天试用版要工作邮箱，我没走那条路。

notebook 做的事和本地 dbt 版一一对应：建 schema 和 volume、CSV 落成 Delta 表、三个维度、fact（带利差，规则和 dbt 版一样，同日才有 spread）、校验查询、最后 DESCRIBE DETAIL 确认是 Delta 格式。

跑通的标准：silver 和 fact 都是 161 行，dim_rate_type 3 行，校验全 0，DESCRIBE DETAIL 里 format = delta。我 2026-11-20 跑通了，10 个 cell 全绿，中途因为漏了个 FROM dates 挂过一次，改完重跑过的。这种小错误我留着不删，面试时能讲。
