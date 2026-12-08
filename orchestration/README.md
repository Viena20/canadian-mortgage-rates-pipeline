# Airflow DAG

`dags/mortgage_rates_pipeline.py`，五个任务一条线：

```
ingest_rates >> dbt_run >> dbt_snapshot >> dbt_test >> verify_counts
```

拆成五个任务不是为了显得专业。是因为失败要能定位到一步，dbt_test 要当闸门用，测试不过整个 run 就失败，数据不许被当成"已验证"。一个大任务全包的话，失败了你都不知道死在哪。

schedule 是 @daily，catchup=False，每任务 retries=1。API 偶尔抽风重试一次通常就好了，再不行就该人去看了。

本地跑（不用起 scheduler）：

```bash
export AIRFLOW_HOME=$PWD/orchestration/airflow_home
export AIRFLOW__CORE__DAGS_FOLDER=$PWD/orchestration/dags
export AIRFLOW__CORE__LOAD_EXAMPLES=False
orchestration/.venv/bin/airflow db migrate
orchestration/.venv/bin/airflow dags test mortgage_rates_pipeline 2026-11-20
```

2026-11-20 实测：5 个任务全 SUCCESS。那次 ingest 真的拉到了新数据，fact 从 158 涨到 161 行。增量 watermark 端到端通了，这是那天我最满意的一个数字。
