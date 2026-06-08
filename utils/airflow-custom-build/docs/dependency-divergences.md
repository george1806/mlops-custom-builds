# Dependency Divergences — Airflow custom image

The Airflow custom image (base `mlops/airflow:3.0.2`, Python 3.12) runs the Spark/data-science
stack in an isolated **Python 3.11 venv** (`/opt/mlops-venv`). The venv exists precisely because
installing the Jupyter stack into Airflow's **own** interpreter would collide with Apache Airflow
3.0.2 and its providers — this document enumerates those collisions, which are the justification
for the venv isolation.

**This variant (`utils/airflow-custom-build`) does NOT sync to Jupyter:** `requirements.*.txt` are
unpinned, so the venv resolves current compatible versions. The resulting divergence from Jupyter's
pins is captured from a build run. (The synced sibling `utils/airflow-custom-build-v0` puts
Jupyter's exact pins in the venv; its `docs/incompatibilities.md` carries the same analysis.)

## Method & sources

| Source | What it tells us |
| ------ | ---------------- |
| `mlops/airflow:3.0.2` `pip freeze` (the base image) | The exact, already-resolved versions Airflow + its providers ship with. |
| Airflow [`constraints-3.11.txt`](https://raw.githubusercontent.com/apache/airflow/constraints-3.0.2/constraints-3.11.txt) (tag `constraints-3.0.2`, generated 2025-06-03) | The versions Airflow 3.0.2 was tested against. |
| `importlib.metadata` reverse-dependency scan of the base image | Which dist actually constrains each conflicting package. |
| pip resolver warnings from the real build (step #13/#17) | Authoritative “these are incompatible” verdicts. |
| `utils/jupyter-custom-build/requirements.*.txt` + `utils/.env.local` build-args | What the Airflow image *wants* (Jupyter parity). |

## Airflow 3.0.2 baseline (key installed versions in the base image)

```
apache-airflow 3.0.2            SQLAlchemy 1.4.54         oauthlib 3.2.2
Flask-AppBuilder 4.6.3          Flask 2.2.5               Authlib 1.3.1
numpy 1.26.4                    pandas 2.1.4              pyarrow 16.1.0
scipy 1.15.3                    kubernetes 31.0.0         requests-oauthlib 2.0.0
protobuf 4.25.8                 cryptography 42.0.8       pydantic 2.11.5
redis 5.2.1                     click 8.2.1              httpx 0.27.0
psycopg2-binary 2.9.10          joblib 1.5.1             uvicorn 0.34.3
setuptools 80.9.0              fastapi 0.115.12 (match)  requests 2.32.3 (match)
```

Bundled providers present: amazon, celery, cncf-kubernetes, common-sql/io/compat/messaging,
docker, elasticsearch, fab, ftp, git, google, grpc, hashicorp, http, microsoft-azure, mysql,
odbc, openlineage, postgres, redis, sendgrid, sftp, slack, smtp, snowflake, ssh, standard.

---

## A. HARD conflicts — must override (break Airflow core/providers or the package itself)

These are the only ones that genuinely break things. Resolution = pin the Airflow-compatible
version in `utils/airflow-custom-build/requirements.*.txt` (Jupyter files stay untouched).

| Package | Jupyter wants | Airflow needs | Constrained by | Resolution |
| ------- | ------------- | ------------- | -------------- | ---------- |
| **sqlalchemy** | `2.0.49` | `>=1.4.49,<1.5` | `apache-airflow-core` (`<2.0`) **and** `Flask-AppBuilder` (`<1.5`) | Pin **`1.4.54`** (match base). 2.0.x hard-breaks the scheduler/webserver. |
| **pandas** | `2.2.3` | `>=2.1.2,<2.2` | `providers-common-sql`, `providers-google`, `providers-snowflake` | Pin **`2.1.4`** (match base). numpy 1.26.4 + pyspark 3.5.8 are fine with 2.1.4. |
| **flask-oauthlib** | `0.9.6` | (removed) | needs `oauthlib<3.0` + `requests-oauthlib<1.2`, but Airflow ships `oauthlib 3.2.2` / `requests-oauthlib 2.0.0` | **DROP it.** Deprecated and **not used by Airflow 3.0 FAB** — FAB OAuth uses Authlib. Keeping it forces a mutually-exclusive oauthlib downgrade that also breaks `kubernetes 31.0.0` (needs `oauthlib>=3.2.2`). |
| **authlib** | `1.2.1` (our OAuth pin) | `1.3.1` | `apache-airflow-providers-fab` / FAB OAuth | **Do NOT pin** — leave Airflow's `Authlib 1.3.1`. Pinning 1.2.1 downgrades the library FAB actually uses for Keycloak login. |
| **requests-oauthlib** | `1.1.0` (our OAuth pin) | `2.0.0` | only needed by `flask-oauthlib` | **DROP** the pin — leave Airflow's `2.0.0`. |

> Net OAuth change: install **nothing** for OAuth — Airflow 3.0.2 already ships `Authlib 1.3.1`
> + `oauthlib 3.2.2`, which is exactly what `webserver_config.py` (FAB `AUTH_OAUTH`) uses. The
> three OAuth pip lines from the original `apps/airflow` image were legacy cargo.

---

## B. SOFT divergences — Jupyter pin ≠ Airflow pin, installs but shifts Airflow's tested baseline

pip will replace Airflow's version with the Jupyter one. None are hard-capped by a provider
(verified via reverse-dependency scan), so they *install*, but they move Airflow off its
constraint-tested versions. **Recommendation: let Airflow's version win** (drop the pin or match
base) unless the Spark/ML stack specifically needs the newer one.

| Package | Jupyter | Airflow base | Hard cap? | Recommendation |
| ------- | ------- | ------------ | --------- | -------------- |
| click | 8.1.8 | 8.2.1 | no | match base `8.2.1` (downgrade is pointless) |
| httpx | 0.28.1 | 0.27.0 | `google-cloud-aiplatform <=0.28.1` → 0.28.1 allowed | either; keep `0.28.1` |
| joblib | 1.4.2 | 1.5.1 | no | match base `1.5.1` |
| psycopg2-binary | 2.9.11 | 2.9.10 | no | either (trivial) |
| scipy | 1.13.1 | 1.15.3 | no | match base `1.15.3` (1.15 works with numpy 1.26.4) |
| uvicorn | 0.34.0 | 0.34.3 | no | match base `0.34.3` |
| setuptools | 59.8.0 | 80.9.0 | n/a (build-time) | **keep `59.8.0`** only for the pysparkling/cx_Oracle build; note it downgrades the image's setuptools globally |
| pyarrow (full) | 20.0.0 | 16.1.0 | providers want `>=10/14`, no hard upper found | prefer base `16.1.0` to stay on the tested set |
| redis (full) | 7.4.0 | 5.2.1 | `providers-redis` ships with 5.2.1 | **pin `5.2.1`** — redis 7.x is a major client jump; safest to match the provider |

---

## C. NEW packages — not in Airflow, install fresh, but pull transitive conflicts

These aren't in the base, so they install — but their **dependencies** fight Airflow's. Mostly a
`standard`/`full` problem.

| New package (stage) | Transitive conflict observed | Note |
| ------------------- | ---------------------------- | ---- |
| `mlflow 3.11.1` (standard) | pulls `cryptography 46.x` → `pyopenssl 25.1.0` needs `<46`; also pulls `cffi 2.0.0` → `snowflake-connector-python` needs `<2.0` | mlflow's own `sqlalchemy>=1.4` is fine with 1.4.54. The cryptography/cffi bumps upset Airflow's snowflake/azure stack. Pin `cryptography<46` + `cffi<2.0` if those providers matter. |
| `tensorflow 2.21.0`, `torch 2.11.0` (full) | pull `protobuf`/`typing-extensions`/`ml-dtypes`; protobuf must stay `<7,>=4.25` for google providers | tf 2.21 needs numpy>=1.26 (OK). Heavy; high conflict surface. `full` is **not recommended** on a shared Airflow interpreter. |
| `great-expectations 1.16.0` (full) | pulls `marshmallow`/`altair`/`pydantic` ranges | can shift Airflow's `pydantic 2.11.5`. |
| `wandb`, `dvc` (full) | pull `protobuf`, `gitpython`, `pydantic` ranges | additional surface. |
| `kubernetes 31.0.0` (standard/full) | **none** — base already ships `kubernetes 31.0.0` | ✅ no conflict; it was a red herring. The earlier oauthlib clash was caused by `flask-oauthlib`, not kubernetes. |

---

## D. Clean matches (no action)

`numpy 1.26.4`, `scikit-learn 1.6.1`, `kubernetes 31.0.0`, `requests 2.32.3`, `pyyaml 6.0.2`,
`python-dotenv 1.1.0`, `tqdm 4.67.1`, `fastapi 0.115.12`. Plus all genuinely-new, non-conflicting
libs (matplotlib, seaborn, plotly, xgboost, lightgbm, catboost, statsmodels, networkx,
graphframes-py, trino, minio, oracledb, cx_Oracle, openpyxl, papermill, ipywidgets, pyspark, h2o,
pysparkling, …) which install without touching Airflow's constrained set.

---

## Implemented resolution: isolate the stack in a Python 3.11 venv

Rather than reconcile each collision in-place, the stack is installed into an isolated
**`/opt/mlops-venv` (Python 3.11)**, completely separate from Airflow's own dependencies (which
stay on the base Python 3.12). So **none** of the collisions below can occur at runtime — Airflow
core/providers are physically untouched, and the venv also gives the Spark stack the Python ≤3.11
it requires. A `pip check` gate on the venv fails the build if the stack is internally inconsistent.

This variant leaves `requirements.*.txt` **unpinned**, so the venv carries current compatible
versions (not Jupyter's pins). The table below is the collision analysis that justifies the venv;
it is also what *would* break if the stack were forced into Airflow's interpreter instead.

Per-package picture (Jupyter pin vs Airflow's requirement):

1. **OAuth — APPLIED:** dropped the deprecated `flask-oauthlib` + `requests-oauthlib` (and the old
   `authlib==1.2.1` pin); the Dockerfile now installs **`authlib` unpinned** (the maintained lib
   FAB's `AUTH_OAUTH` actually uses; Airflow 3.0.2 already ships a current Authlib + oauthlib 3.x).
   `verify_packages.py` CRITICAL now checks `authlib` + `oauthlib`; the smoke test imports them
   plus `FAB AUTH_OAUTH`. `webserver_config.py` is unchanged — Keycloak OIDC behaviour preserved.
2. **sqlalchemy → `1.4.54`** (all stages).
3. **pandas → `2.1.4`** (all stages).
4. **redis → `5.2.1`** (full).
5. **pyarrow → `16.1.0`** (full).
6. **Align soft pins to base** where harmless: `click 8.2.1`, `joblib 1.5.1`, `scipy 1.15.3`,
   `uvicorn 0.34.3` — or simply drop these pins so Airflow's win.
7. If the Snowflake/Azure providers are used, also pin `cryptography<46` and `cffi<2.0` to absorb
   mlflow's transitive bumps.

## Stage risk summary

| Stage | Verdict |
| ----- | ------- |
| `minimal` | **Low risk.** After sqlalchemy→1.4.54 + pandas→2.1.4 + dropping the OAuth pins, no remaining conflicts. Recommended for the orchestrator-role Airflow image. |
| `standard` | **Moderate.** Adds mlflow (cryptography/cffi transitive bumps) + kubernetes (no conflict). Manageable with the cryptography/cffi pins. |
| `full` | **High / not recommended on a shared interpreter.** tensorflow + torch + great-expectations + wandb + dvc + redis 7.x materially perturb Airflow's protobuf/pydantic/cryptography/redis baseline. If full parity is truly required, prefer the two-interpreter venv variant (kept in git history) so the heavy stack stays isolated from Airflow core. |

## Why this happens (one-liner)

A single interpreter means the data-science stack and Airflow core must satisfy **one** dependency
graph. Jupyter optimizes for the latest DS libs; Airflow 3.0.2 pins an older, mutually-consistent
set (sqlalchemy 1.4, pandas 2.1, oauthlib 3.2). The overrides above bend the DS stack to Airflow's
hard constraints while keeping everything that doesn't actually clash at Jupyter parity. See
[[project_airflow_custom_build]] and [[project_spark_executor_python_drift]].
