# Snowflake 实现指南 — 加拿大房贷利率项目完整版

> 这是整个项目在 Snowflake 里从零实现出来的完整步骤。按顺序做，一个新的
> Snowflake 试用账号大约 30–45 分钟可以全部跑通。所有代码都已经验证过，
> 不是写出来没跑过的。
>
> **先说结论（针对你的问题）：** 这个项目不需要一直放在 Snowflake 里展示。
> 试用期一个月（到 2026-12-22 左右）到期后，Snowflake 账号里的表会消失，
> 但**代码、数据、验证结果都在这个仓库里**，任何人用下面的步骤都能在
> 15 分钟内重建出来。所以展示用的载体是 **GitHub 仓库链接**（见最后
> 「放到个人 profile 里」一节），不是 Snowflake 账号本身。

## 项目一张图

```
Bank of Canada Valet API（免费公开数据，不用 key）
        │  python/ingest.py（增量抓取，watermark）
        ▼
Bronze：原始 JSON（data/bronze/）
        ▼
Silver：干净长表 mortgage_rates.csv（161 行，2025-11-19 → 2026-11-19）
        │  三个 series：V80691335 五年房贷利率（53 行，周度）
        │            V80691311 Prime（53 行，周度）
        │            V39079 隔夜目标利率/政策利率（55 行，工作日）
        ▼
Snowflake MORTGAGE_DB
   SILVER.MORTGAGE_RATES_SILVER（161 行）
        │  dbt staging（stg_rates / stg_rate_types）
        ▼
Gold 星型模型（两种实现，同一套逻辑）
   A. 纯 SQL：GOLD.dim_rate_type（3）/ dim_date（97）/ dim_geography（1）
              / fact_mortgage_rates（161）
   B. dbt：DBT schema 下 6 个模型 + 28 个测试 + 1 个 SCD Type 2 快照
        ▼
验证：dbt build PASS=35（2026-11-24 实测），DuckDB 回归 35/35
```

## 0. 准备工作（5 分钟）

| 东西 | 说明 |
|---|---|
| Snowflake 试用账号 | https://signup.snowflake.com，选 Standard、AWS、离你最近的区域；30 天、$400 额度、不用信用卡。账号名形如 `xy12345-abc1234`，用户名自己定。 |
| 这个仓库 | `git clone` 到本地（或直接下载 ZIP）。关键文件都在下面列出来了。 |
| 本地 Python 3.10+ | 只在跑 dbt 那一步需要（Session 3）。Session 1、2、4 只用浏览器里的 Snowsight，不用装任何东西。 |
| 数据文件 | `data/silver/mortgage_rates.csv`（161 行，已包含在仓库里）。**不用重新抓 API**——除非你想看增量抓取的效果，那再跑 `python/ingest.py`。 |

## 1. Session 1 — 建仓、建库、加载 Silver（10 分钟）

全部在 Snowsight（浏览器）里做，不用写代码以外的任何东西。

1. 登录 Snowsight，左下角确认角色是 `ACCOUNTADMIN`（试用账号默认就是）。
2. 新建一个 SQL Worksheet，粘贴 `snowflake/full_implementation.sql`，先只运行 **Part 0**：
   - 建了一个 `LEARNING_WH` 仓库（X-Small，60 秒自动挂起，基本不花钱）。
   - 建了 `MORTGAGE_DB` 数据库和 `SILVER`、`GOLD` 两个 schema。
3. 加载 Silver 表，有两种办法（效果完全一样，任选一种）：
   - **办法 A（UI，我当时用的）：** 左侧 Data → Databases → `MORTGAGE_DB` → `SILVER` → `MORTGAGE_RATES_SILVER` → 右上角 `...` → Load Data → 上传 `data/silver/mortgage_rates.csv` → 勾上 "First row is header" → Load。结果：161 行。
   - **办法 B（COPY INTO，脚本化）：** 把 `full_implementation.sql` 里 Part 1 那段 Way B 的注释取消掉，先在 Snowsight 里把 CSV 上传到 stage（Databases → `MORTGAGE_DB` → `SILVER` → Stages → `RATES_STAGE` → + Files），再运行那段 `COPY INTO`。结果一样是 161 行，而且这个办法本身就是 Session 4 要练的技能。
4. 运行 **CHECK 1**，对一下数：总数 **161**；三个 series 分别是 **53 / 53 / 55**；日期范围 **2025-11-19 → 2026-11-19**，不重复日期 **97** 个。对不上就先别往下走——一般是 CSV 表头没跳过（多了 1 行）或者文件传错了。

## 2. Session 2 — 纯 SQL 建 Gold 星型模型（10 分钟）

继续运行 `full_implementation.sql` 的 **Part 3**。它做了四张表：

| 表 | 内容 | 行数 |
|---|---|---|
| `GOLD.DIM_RATE_TYPE` | 三个 series 的 distinct 值 | 3 |
| `GOLD.DIM_DATE` | Silver 里出现过的日期 + 年/月/季度/星期 | 97 |
| `GOLD.DIM_GEOGRAPHY` | 只有一行：加拿大、全国级（数据本身就是全国级，没有省/银行拆分，不编） | 1 |
| `GOLD.FACT_MORTGAGE_RATES` | 粒度一行 =（日期，series），带两个利差列 | 161 |

**最关键的一个设计决定（面试一定会被问）：** 利差只用**同一天**的参考利率算。某天没有同一天的政策利率或 Prime，利差就是 NULL，**不做前向填充**。比如 2026-11-19 只有政策利率 2.50，没有房贷和 Prime 的观测——那天就不编造利差。跑完用 **CHECK 4** 看一眼：2026-11-18 那行房贷 6.19、Prime 4.70、政策 2.50，利差分别是 3.69 和 1.49。

然后运行 **CHECK 2 和 CHECK 3**：四个表行数对上，四个验证查询全部返回 **0**（没有重复粒度、没有孤儿 series、没有空 key、没有超出 0–30% 的利率）。这四个查询就是 dbt 测试的 SQL 版——数据有问题先查 Silver 加载，不要删检查。

## 3. 兼容视图（dbt 要用的，1 分钟）

`full_implementation.sql` 的 **Part 2** 建了一个视图：

```sql
CREATE OR REPLACE VIEW MORTGAGE_DB.SILVER.MORTGAGE_RATES AS
SELECT observation_date, series_code, series_label, rate_pct, source
FROM MORTGAGE_DB.SILVER.MORTGAGE_RATES_SILVER;
```

为什么需要它：dbt 的 source 定义（`models/staging/_sources.yml`）写的是
source `silver`、表 `mortgage_rates`，dbt 在 Snowflake 上会把它解析成
`MORTGAGE_DB.SILVER.MORTGAGE_RATES`。视图本身没有任何逻辑，只是让 dbt
找到 Silver 表。跑完 `SELECT COUNT(*) ...` 应该是 161。

## 4. Session 3 — dbt 搬到 Snowflake（15 分钟，唯一需要本地命令行的一步）

前面三步全在浏览器里。这一步要用到本地终端，因为 dbt 是命令行工具。

### 4.1 安装

```bash
cd <仓库目录>
python3 -m venv .venv && source .venv/bin/activate
pip install dbt-core==1.12.7 dbt-snowflake==1.12.5 dbt-duckdb==1.11.1
dbt --version   # 确认能看到 snowflake 和 duckdb 两个 adapter
```

### 4.2 密钥认证（不用密码）

Snowflake 推荐用密钥对登录，不要把密码写进配置文件。只做一次：

```bash
mkdir -p ~/.snowflake
cd ~/.snowflake
# 生成私钥（不设密码）和对应的公钥
openssl genrsa 2048 | openssl pkcs8 -topk8 -inform PEM -out rsa_key.p8 -nocrypt
openssl rsa -in rsa_key.p8 -pubout -out rsa_key.pub
chmod 600 rsa_key.p8
```

然后在 Snowsight 里执行（把 `<公钥内容>` 换成 `rsa_key.pub` 文件里的内容，
去掉 `-----BEGIN PUBLIC KEY-----` 和 `-----END PUBLIC KEY-----` 这两行，
只留中间那一长串字符）：

```sql
ALTER USER <你的用户名> SET RSA_PUBLIC_KEY='<公钥内容>';
```

验证一下：`DESC USER <你的用户名>;`，看到 `RSA_PUBLIC_KEY_FP` 有值就说明
注册上了。**私钥只留在你自己的电脑上，永远不要放进仓库、不要发给任何人。**
公钥本身不是秘密（它就是用来验身份的），但公开仓库里也不用放，直接写占位符就行。

### 4.3 配置文件

把 `snowflake/profiles_snowflake.example.yml` 复制成 `profiles.yml`
（这个文件是 git-ignored，不会进仓库），把里面的占位符换成你自己的：

```yaml
mortgage_rates:
  target: snowflake
  outputs:
    snowflake:
      type: snowflake
      account: <你的账号名，如 xxxxxxx-xxxxxxx>
      user: <你的用户名>
      private_key_path: /home/<你>/.snowflake/rsa_key.p8
      warehouse: LEARNING_WH
      database: MORTGAGE_DB
      schema: DBT
      threads: 1
```

**注意 `threads: 1`：** 我第一次跑的时候设的是 4，登录在 120 秒超时了，
一个模型都没跑起来。改成单线程后立刻就登录成功了。这是 Snowflake 试用
账号冷启动（仓库从挂起状态恢复要 1–2 分钟）的一个真实坑，面试可以讲。

### 4.4 跑起来

```bash
dbt build --target snowflake --profiles-dir . --project-dir .
```

第一次跑可能会出现一个真实报错（我 2026-11-24 第一次跑就遇到了）：
`dim_date` 失败，`SQL compilation error 001015`——Snowflake 的 `GENERATOR`
要求 `ROWCOUNT` 必须是一个**写死的常量**，不能是算出来的
`datediff(...) + 1`。这个已经修好了（`models/marts/dim_date.sql` 里写的是
固定的 10000 行再过滤到最大日期，文件里有注释），你现在跑不会再遇到。
知道这件事就好，面试被问到 Snowflake 踩过的坑时可以讲。

**预期结果（我 2026-11-24 实测）：**

```
Completed successfully
Done. PASS=35 WARN=0 ERROR=0 SKIP=0
```

35 = 6 个模型 + 28 个测试 + 1 个快照。跑完去 Snowsight 看
`MORTGAGE_DB.DBT` 这个 schema：`dim_date` 是 **366** 行（注意：dbt 版的
dim_date 是从最早到最晚的**完整日历**，2025-11-19 → 2026-11-19 共 366 天，
和 Session 2 纯 SQL 版的 97 个"出现过的日期"不一样——两个版本的区别面试
可以讲），`dim_geography` 1 行，`dim_rate_type` 3 行，
`fact_mortgage_rates` 161 行，快照 `snap_rate_types` 0 行新增（因为
series 的元数据没变过，快照没有新版本要记——这正是 SCD Type 2 应该有的样子）。

顺手做个回归验证，证明 Snowflake 的方言分支没有破坏 DuckDB 那条线：

```bash
dbt build --target dev --profiles-dir . --project-dir .
# 预期：同样 PASS=35
```

### 4.5 模型文件都在哪（不用改，直接用）

| 文件 | 作用 |
|---|---|
| `models/staging/stg_rates.sql` | 类型转换 + 按（日期，series）去重 |
| `models/staging/stg_rate_types.sql` | 三个 series 的元数据（类别、频率） |
| `models/marts/dim_date.sql` | 日历维表，含 Snowflake/DuckDB 双分支 |
| `models/marts/dim_rate_type.sql` | series 维表，md5 代理键 |
| `models/marts/dim_geography.sql` | 只有一行：加拿大全国级（诚实设计） |
| `models/marts/fact_mortgage_rates.sql` | 事实表，利差在 SQL 里算好 |
| `models/schema.yml` | 28 个测试的定义 |
| `snapshots/snap_rate_types.sql` | SCD Type 2 快照（check 策略） |

`dim_date.sql` 和 `fact_mortgage_rates.sql` 里有 `{% if target.type == 'snowflake' %}`
分支——同一套模型，DuckDB 和 Snowflake 各走各的方言。这是这个项目最值得讲
的一点：**模型逻辑只写一次，换引擎只换配置**。

## 5. Session 4 — Snowflake 原生功能（25 分钟，可选但建议做）

文件已经准备好了：`snowflake/session4_native_features.sql`，直接在
Snowsight 里一段一段跑，全部在 `SANDBOX` schema 里做，不动 SILVER 和 GOLD，
最后有清理步骤。三个内容：

- **A. Zero-copy clone：** 把 Gold 事实表克隆一份做测试，161 行，几乎不花
  存储、不花时间。
- **B. Time Travel：** 在克隆表上故意把一行 Prime 改成 99.99，再用
  `AT(TIMESTAMP => ...)` 查回改之前的值——演示"改坏了能找回來"。
- **C. COPY INTO：** 用 stage + `COPY INTO` 批量加载同一份 CSV，验证 161 行、
  53/53/55——和 Session 1 的 UI 加载结果完全一致，说明加载方式可重复、
  可脚本化。

每个 block 下面都有一句面试能直接用的话。跑完把三个 `COUNT(*)` 的结果和
Time Travel 改前改后的利率发给我，我帮你记成已验证。

## 6. 试用期到期之后怎么办

- **什么会消失：** Snowflake 账号里的 warehouse、数据库、表（到期后账号冻结）。
- **什么不会消失：** 这个仓库里的全部代码、CSV 数据、这篇指南、验证结果。
  换一个新账号（或者以后公司里的 Snowflake），按上面 1–4 步重跑一遍，
  15–45 分钟就能重建出完全一样的东西。
- **不要做的事：** 不要为了续试用去换个邮箱再注册一个（一个试用名额是
  按人算的，有被检测到封号的风险，而且没必要）。
- **本地还能演示：** DuckDB 那条线永远免费。`dbt build --target dev`
  在本地就能跑出同样的 35/35，面试时电脑上直接演示也行。

## 7. 放到个人 profile 里（这才是你这次要的）

展示的载体是 **GitHub 仓库链接**，不是 Snowflake 账号：

1. **建仓库：** 在 GitHub 上新建一个公开仓库（比如
   `canadian-mortgage-rates-pipeline`），把这个项目文件夹推上去。
   敏感文件已经处理好了：`profiles.yml`、`.venv/`、`target/`、
   `data/bronze/` 都在 `.gitignore` 里；`data/silver/mortgage_rates.csv`
   是故意留下来能提交的（公开数据，161 行，别人拿到就能复现加载步骤）。
   推之前检查一下：`git status` 里不应该出现 `profiles.yml`、
   `rsa_key.p8`、`.env` 之类的东西。
2. **README 就是门面：** 仓库根目录的 `README.md` 已经按展示用的方式
   写好了（英文）：一句话讲清楚项目、架构图、验证结果表、Snowflake
   和 DuckDB 两条复现路径、诚实说明（哪些是 portfolio、哪些不是生产经验）。
3. **挂到 LinkedIn：** 个人主页 → Featured → 加链接，贴仓库地址，
   标题可以写 "Canadian Mortgage Rates Pipeline — dbt + Snowflake + Databricks"，
   再配一句 "Star-schema mortgage-rate pipeline: Python ingest → dbt (35/35
   tests) → Snowflake / Databricks / DuckDB"。
4. **简历上：** portfolio 那行直接放仓库链接。面试被问到时，按这篇指南
   里的"设计决定"讲：为什么利差不用前向填充、为什么 dim_geography 只有
   一行、GENERATOR 那个坑是怎么修的、为什么 threads 要设成 1——这些都是
   真实做过的细节，比罗列工具名有说服力得多。

## 文件清单（Snowflake 相关的都在这）

| 文件 | 说明 |
|---|---|
| `snowflake/full_implementation.sql` | Session 1+2 的完整 SQL，一次跑通 |
| `snowflake/SNOWFLAKE_IMPLEMENTATION_GUIDE.md` | 就是这篇 |
| `snowflake/star_schema.sql` | Session 2 原始 SQL（已被合并进 full_implementation.sql，留作记录） |
| `snowflake/session4_native_features.sql` | Session 4：clone / Time Travel / COPY INTO |
| `snowflake/profiles_snowflake.example.yml` | dbt Snowflake 配置模板（占位符版） |
| `snowflake/README.md` | 每次 session 的实测记录（日期、行数、报错） |
| `models/`、`snapshots/`、`python/ingest.py` | dbt 模型、快照、抓取脚本（跨引擎共用） |
| `data/silver/mortgage_rates.csv` | 161 行输入数据（已提交到仓库） |
