# Incompatibility catalogue — Jupyter pins vs Airflow (v0 synced variant)

`airflow-custom-build-v0` installs **Jupyter's exact versions** into the Airflow image with no
constraint. This document tabulates every place those versions collide with what Apache Airflow
3.0.2 (and its bundled providers) require — i.e. what the "sync with Jupyter in every case" choice
costs on the Airflow side.

Sources: Apache Airflow 3.0.2 `constraints-3.11.txt`; the `mlops/airflow:3.0.2` base
image `pip freeze`; reverse-dependency scan of the installed providers; pip resolver output from
the real builds.

Legend — **Status**: 🟥 hard (breaks Airflow core or a provider) · 🟧 transitive (a sub-dependency
gets bumped past a cap) · 🟨 soft (installs, but moves Airflow off its tested version) · 🟩 OK.

---

## 1. Per-image overview — how each image uses these libraries

| Image | Role | Stack interpreter | Pin source | Conflict surface |
| --- | --- | --- | --- | --- |
| `jupyter-custom-build` | Spark **driver** / notebooks | 3.11 (conda) | its own `requirements.*.txt` (authoritative) | none — no Airflow in the image |
| `spark-executor-build` | Spark **executor** | 3.11 | mirrors Jupyter's set | none — no Airflow core to clash with |
| `airflow-custom-build-v0` | Airflow **orchestrator** | py3.11 **venv** on the `3.0.2` (py3.12) base | **Jupyter's exact pins** (this variant) | none at runtime — venv isolates; table below is what *would* clash if forced into Airflow's interpreter |
| `airflow-custom-build` | Airflow **orchestrator** | py3.11 **venv** on the `3.0.2` (py3.12) base | unpinned (resolved) | none at runtime — venv isolates |

The table below is **specific to what would happen if Jupyter's pins were installed into Airflow's
*own* interpreter.** Both Airflow variants avoid that by isolating the stack in a Python 3.11 venv
(`/opt/mlops-venv`), separate from Airflow core on the base Python 3.12 — so these never break at
runtime. The table is the **justification for that isolation** (and the version reference for v0).
Jupyter and Spark-executor carry the same versions with no problem, as neither ships Airflow.

---

## 2. Master incompatibility table

Every package whose **Jupyter version conflicts with Airflow 3.0.2** when forced into the Airflow
image, in one table. "Needed in Airflow" is the version/range Airflow requires (or the version its
base image ships). **Recommendation** = what to do to obey Airflow's constraints (this is exactly
what `utils/airflow-custom-build` does automatically via its constraint lock).

**Level:** 🟥 hard = breaks Airflow core or a provider · 🟧 transitive = a sub-dependency gets
bumped past a provider cap · 🟨 soft = installs, but moves Airflow off its certified version.

| # | Package | Version in Jupyter | Needed in Airflow | Level | Stage(s) | Constrained by (Airflow) | Recommendation (obey Airflow) | Impact if Jupyter version kept |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| 1 | `sqlalchemy` | `2.0.49` | `>=1.4.49,<1.5` (base `1.4.54`) | 🟥 hard | all | `apache-airflow-core` (`<2.0`) **and** `Flask-AppBuilder` (`<1.5`) | pin `==1.4.54` | **Most severe** — scheduler, API server, DB migrations & FAB target the 1.4 API and break on 2.0.x. |
| 2 | `pandas` | `2.2.3` | `>=2.1.2,<2.2` (base `2.1.4`) | 🟥 hard | all | providers `common-sql`, `google`, `snowflake` | pin `==2.1.4` | `df_to_sql` / BigQuery / Snowflake operators & `common-sql` pandas paths break or misbehave. |
| 3 | `cryptography` | unpinned → `48.0.0` | `<46` (base `42.0.8`) | 🟧 transitive | standard, full | `pyopenssl` (`<46`); `google`→`gcloud-aio-auth` (`<47`); `microsoft-azure`→`msal` (`<47`) | cap `<46` (use `42.0.8`) | TLS / token signing in the Google + Azure providers and pyOpenSSL can fail at runtime. |
| 4 | `cffi` | unpinned → `2.0.0` | `<2.0` | 🟧 transitive | standard, full | `snowflake`→`snowflake-connector-python` (`<2.0`) | cap `<2.0` | Snowflake connector can fail to load / connect. |
| 5 | `redis` | `7.4.0` | `5.2.x` (base `5.2.1`) | 🟨 soft (high) | full | `apache-airflow-providers-redis` (tested 5.x) | pin `==5.2.1` | Major client-major-version jump; the Redis provider/broker path may misbehave. |
| 6 | `pyarrow` | `20.0.0` | `16.1.0` (base) | 🟨 soft | full | providers tested at 16.x (no hard upper cap) | prefer `==16.1.0` | Off Airflow's tested baseline; usually works. |
| 7 | `scipy` | `1.13.1` | `1.15.3` (base) | 🟨 soft | standard, full | — (none hard) | either (or `==1.15.3`) | Off baseline; fine with numpy 1.26.4. |
| 8 | `httpx` | `0.28.1` | `0.27.0` (base) | 🟨 soft | minimal, full | `google-cloud-aiplatform` (`<=0.28.1`) | either — `0.28.1` is in range | Minor; stays within the provider cap. |
| 9 | `click` | `8.1.8` | `8.2.1` (base, needs `>=8.1`) | 🟨 soft | minimal, full | — (none hard) | prefer `==8.2.1` | Minor; a needless downgrade of Airflow's CLI dep. |
| 10 | `joblib` | `1.4.2` | `1.5.1` (base) | 🟨 soft | minimal | — (none hard) | prefer `==1.5.1` | Minor. |
| 11 | `uvicorn` | `0.34.0` | `0.34.3` (base) | 🟨 soft | full | — (none hard) | prefer `==0.34.3` | Minor. |
| 12 | `psycopg2-binary` | `2.9.11` | `2.9.10` (base) | 🟨 soft | minimal, full | — (none hard) | either | Trivial. |

**Clean (no conflict — not in the table):** `numpy 1.26.4`, `scikit-learn 1.6.1`,
`kubernetes 31.0.0`, `requests 2.32.3`, `pyyaml 6.0.2`, `python-dotenv 1.1.0`, `tqdm 4.67.1`,
`fastapi 0.115.12` already match Airflow; and every genuinely-new DS lib Airflow doesn't ship
(matplotlib, seaborn, plotly, xgboost, lightgbm, catboost, statsmodels, networkx, graphframes-py,
trino, minio, oracledb, cx_Oracle, openpyxl, papermill, ipywidgets, pyspark, h2o, pysparkling, …)
installs without touching Airflow's set.

> Rows 3–4 only occur because Jupyter doesn't pin `cryptography`/`cffi`, so unconstrained pip pulls
> the newest. In `airflow-custom-build` none of rows 1–12 occur — the constraint pins each to
> Airflow's tested version and `pip check` gates the build.

---

## 3. Stage exposure summary

| Stage | 🟥 hard | 🟧 transitive | 🟨 soft | Net for v0 |
| --- | --- | --- | --- | --- |
| `minimal` | `sqlalchemy` | `cryptography` (via providers) | click, joblib, psycopg2, httpx | sqlalchemy alone is enough to disturb Airflow core. |
| `standard` | `sqlalchemy`, `pandas` | `cryptography`, `cffi` | + scipy | Both core breakers + provider caps. |
| `full` | `sqlalchemy`, `pandas` | `cryptography`, `cffi` | + redis, pyarrow, uvicorn | Largest surface; redis 7.x is the extra worry. |

---

## 4. How both variants avoid these conflicts

Neither Airflow variant installs the Spark/DS stack into Airflow's own interpreter, so none of the
rows above break at runtime — both isolate the stack in a Python 3.11 venv (`/opt/mlops-venv`) on
the `mlops/airflow:3.0.2` (py3.12) base. The difference is only what goes *into* the venv:

- **v0 (this)** — Jupyter's **exact pins** (byte-identical to the driver). The table above is the
  version reference + the reason isolation is necessary.
- **`utils/airflow-custom-build`** — **unpinned**; pip resolves current compatible versions. Its
  divergence from Jupyter is in `utils/airflow-custom-build/docs/dependency-divergences.md`.
