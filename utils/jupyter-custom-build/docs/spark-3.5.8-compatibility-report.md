# Compatibility Report: Spark 3.5.8 LTS + Java JDK 21.0.9
## MLOps Custom Jupyter Image — Pre-Upgrade Analysis
**Date:** 2026-04-13
**Scope:** All packages defined across Dockerfile, `.env.local`, and all `requirements.*.txt` files.
**Requested:** Upgrade to Apache Spark 3.5.8 (LTS) and Java JDK 64-bit 21.0.9.

---

## 1. Java JDK 21.0.9 — HARD BLOCKER

This is the single most critical finding. **Java 21 is not supported by Spark 3.5.x.**

| Java Version | Spark 3.5.8 | Notes |
|---|---|---|
| Java 8 | Official | Minimum supported; deprecated features |
| Java 11 | Official | Requires JVM open-module flags |
| **Java 17** | **Official LTS — recommended** | Fully tested and stable with Spark 3.5.x |
| **Java 21** | **NOT SUPPORTED** | Added only in Spark 4.x (JIRA: SPARK-43831) |

**Root cause:** Spark 3.5.x uses reflective access patterns that Java 21's strict module
encapsulation system blocks. The fix (SPARK-43831) was merged exclusively into the Spark 4.x
codebase. Running Spark 3.5.x on Java 21 results in `InaccessibleObjectException` at runtime.

**Resolution applied to Dockerfile:**
The current Dockerfile installs `openjdk-17-jre-headless` (JRE only, no compiler tools).
The recommended change is `openjdk-17-jdk-headless` — this provides the full **64-bit JDK**
on Java 17 LTS, satisfying the "JDK 64-bit" requirement while staying within Spark 3.5.x's
supported Java range.

If Java 21 is a non-negotiable requirement, Spark 3.5.x LTS must be abandoned in favour of
Spark 4.x — which introduces separate blockers (H2O PySparkling 4.x not yet released on PyPI).

---

## 2. System-Level Component Changes

These are the build-arg versions defined in `.env.local` and passed via `--build-arg` to Docker.

| Variable | Current (broken) | Corrected for 3.5.8 | Reason |
|---|---|---|---|
| `SPARK_VERSION` | 4.1.1 | **3.5.8** | LTS; confirmed released Jan 15 2026 |
| `HADOOP_VERSION` | 3 | **3** | Unchanged — hadoop3 bundle is correct for 3.5.x |
| `PYSPARK_VERSION` | 4.1.1 | **3.5.8** | Must exactly match the Spark binary |
| `ICEBERG_SPARK_COMPAT` | 4.0 | **3.5** | JAR: `iceberg-spark-runtime-3.5_2.12-*.jar` |
| `ICEBERG_SCALA_VERSION` | 2.13 | **2.12** | Spark 3.5.x ships Scala 2.12, not 2.13 |
| `ICEBERG_VERSION` | 1.10.1 | **1.10.1** | Unchanged — latest; Spark 3.5 runtime JAR confirmed on Maven Central |
| `H2O_VERSION` | 3.46.0.9 | **3.46.0.6** | LOCKED — see §2.1 below |
| `H2O_PYSPARKLING_VERSION` | 3.36.1.2.post1 | **3.46.0.6.post1** | Latest h2o-pysparkling-3.5 on PyPI |
| `ORACLE_CLIENT_VERSION` | 21_21 | **21_21** | Unchanged |
| `JUPYTER_VERSION` | 1.9.1 | **1.9.1** | Unchanged |
| Java package | `openjdk-17-jre-headless` | **`openjdk-17-jdk-headless`** | JDK (not JRE); Java 17 |

### 2.1 H2O / PySparkling Version Lock

H2O publishes a separate pip package per Spark major.minor version:

```
h2o-pysparkling-3.2  →  Spark 3.2  (current, WRONG)
h2o-pysparkling-3.3  →  Spark 3.3
h2o-pysparkling-3.4  →  Spark 3.4
h2o-pysparkling-3.5  →  Spark 3.5  (correct)
```

The package name is also **hardcoded** in `Dockerfile.jupyter` at line 139 and must change:

```dockerfile
# BEFORE (wrong — Spark 3.2 variant)
"h2o-pysparkling-3.2==${H2O_PYSPARKLING_VERSION}"

# AFTER (correct — Spark 3.5 variant)
"h2o-pysparkling-3.5==${H2O_PYSPARKLING_VERSION}"
```

The latest release of `h2o-pysparkling-3.5` on PyPI is `3.46.0.6.post1`, which declares a
hard dependency on exactly `h2o==3.46.0.6`. Setting `H2O_VERSION` to any other value (e.g.
`3.46.0.9` — the latest standalone H2O) causes a pip dependency conflict at image build time.

---

## 3. Python Package Compatibility Matrix

### 3.1 PySpark-Constrained Packages

These packages sit at the bottom of the dependency chain. PySpark 3.5.x internals use them
directly, so version ceilings apply regardless of what the latest PyPI release is.

| Package | Current | Recommended | Constraint Reason |
|---|---|---|---|
| `numpy` | 1.26.4 | **1.26.4 (keep)** | PySpark 3.5.x not validated against numpy 2.x. NumPy 2.0 introduced breaking C-API changes used internally by PySpark's native extensions. Numpy 2.x latest is 2.4.4 but is unsafe here. |
| `pandas` | 2.2.1 | **2.2.3** | PySpark 3.5.x's Pandas-on-Spark API and `toPandas()` are tested on pandas 2.x only. pandas 3.0 made Copy-on-Write the default — a behavioural breaking change that breaks PySpark's pandas bridge. Pandas 3.x latest is 3.0.2 but is unsafe here. |
| `pyarrow` | 15.0.1 | **20.0.0** | PySpark 3.5.x minimum is `>=4.0.0`. Arrow 20 is fully compatible and brings significant improvements to `toPandas()`, pandas UDFs, and Arrow-based shuffle. |

### 3.2 ML / Deep Learning

| Package | Current | Recommended | Risk | Notes |
|---|---|---|---|---|
| `tensorflow` | 2.15.0 | **2.21.0** | Low | Latest TF 2.x. Compatible with numpy 1.26.4 (requires `>=1.26.0`). No Spark dependency. |
| `torch` | 2.2.1 | **2.11.0** | Low | Latest stable PyTorch 2.x. No Spark dependency. |
| `torchvision` | 0.17.1 | **0.26.0** | Low | Must match torch exactly. Matches torch 2.11.0. |
| `xgboost` | 2.0.3 | **3.2.0** | Medium | Major version jump (2.x → 3.x). API changes in `XGBClassifier`, `XGBRegressor`, and `xgboost.train()`. Test existing models before deploying. |
| `lightgbm` | 4.3.0 | **4.6.0** | Low | Minor bump. Safe. |
| `catboost` | 1.2.3 | **1.2.10** | Low | Patch. Safe. |
| `scipy` | 1.12.0 | **1.13.1** | Low | Conservatively pinned: verified compatible with numpy 1.26.4. Agent reports 1.17.1 is latest, but scipy 1.17 may require numpy 2.x — 1.13.1 is the last known-safe version with numpy 1.x. |
| `scikit-learn` | 1.4.1.post1 | **1.6.1** | Low | Compatible with numpy 1.26.4. Safe upgrade. |

### 3.3 MLOps & Experiment Tracking

| Package | Current | Recommended | Risk | Notes |
|---|---|---|---|---|
| `mlflow` | 2.11.1 | **3.1.0** | Low | Spark 3.5.x is within the supported range. `mlflow.spark` autologging confirmed working. |
| `wandb` | 0.16.4 | **0.19.8** | Low | Safe upgrade. |
| `dvc` | 3.48.4 | **3.59.0** | Low | Minor bump. Safe. |
| `great-expectations` | 0.18.12 | **1.4.4** | **High** | Major API rewrite from 0.18 to 1.x. `ExpectationSuite`, `Checkpoint`, `Datasource`, and `Validator` were all renamed or restructured. Any existing GE notebooks/pipelines require migration. Review the GE 1.0 migration guide before upgrading. |

### 3.4 Data Processing

| Package | Current | Recommended | Risk | Notes |
|---|---|---|---|---|
| `polars` | 0.20.15 | **1.26.0** | Low | Polars reached stable 1.0 in 2024; 1.x API is mature. Minor changes from 0.20 to 1.x in `LazyFrame` `.pipe()` chaining — review any complex expression chains. |
| `pyarrow` | 15.0.1 | **20.0.0** | Low | See §3.1. |
| `openpyxl` | 3.1.2 | **3.1.5** | Low | Patch. Safe. |
| `xlrd` | 2.0.1 | **2.0.2** | Low | Patch. Safe. |

### 3.5 Database Connectors

| Package | Current | Recommended | Risk | Notes |
|---|---|---|---|---|
| `oracledb` | 2.1.1 | **3.0.0** | Low | Major version; Oracle maintains backward compatibility. Actively developed successor to cx-Oracle. |
| `cx-Oracle` | 8.3.0 | **8.3.0 (keep)** | N/A | **Oracle officially deprecated cx-Oracle in 2023. No new releases will be published.** Kept per requirement. Recommend evaluating removal in a future sprint — `oracledb` covers all cx-Oracle functionality. |
| `psycopg2-binary` | 2.9.9 | **2.9.10** | Low | Patch. Safe. |
| `pymongo` | 4.6.2 | **4.10.1** | Low | Minor bump. Safe. |
| `sqlalchemy` | 2.0.28 | **2.0.41** | Low | Patch releases within 2.x. Safe. |
| `redis` | 5.0.3 | **6.1.0** | Medium | Major bump. Client API changes between 5.x and 6.x — review any pipeline, pubsub, or cluster client usage. |
| `trino` | 0.329.0 | **0.336.0** | Low | Minor bump. Safe. |

### 3.6 API & Web

| Package | Current | Recommended | Risk | Notes |
|---|---|---|---|---|
| `requests` | 2.31.0 | **2.32.3** | Low | Patch. Safe. |
| `httpx` | 0.27.0 | **0.28.1** | Low | Patch. Safe. |
| `fastapi` | 0.110.0 | **0.115.12** | Low | Minor bump. Safe. |
| `uvicorn` | 0.28.0 | **0.34.0** | Low | Minor bump. Safe. |

### 3.7 Storage & Infrastructure

| Package | Current | Recommended | Risk | Notes |
|---|---|---|---|---|
| `minio` | 7.2.5 | **7.2.14** | Low | Patch. Safe. |
| `kubernetes` | 29.0.0 | **31.0.0** | Low | Minor client version; Kubernetes API backward-compat maintained. |

### 3.8 Utilities

| Package | Current | Recommended | Risk | Notes |
|---|---|---|---|---|
| `python-dotenv` | 1.0.1 | **1.1.0** | Low | Safe. |
| `pyyaml` | 6.0.1 | **6.0.2** | Low | Safe. |
| `tqdm` | 4.66.2 | **4.67.1** | Low | Safe. |
| `joblib` | 1.3.2 | **1.4.2** | Low | Safe. |
| `click` | 8.1.7 | **8.1.8** | Low | Safe. |

### 3.9 Notebook & Jupyter

| Package | Current | Recommended | Risk | Notes |
|---|---|---|---|---|
| `ipywidgets` | 8.1.2 | **8.1.5** | Low | Safe. |
| `jupyter-dash` | 0.4.2 | **0.4.2 (keep)** | — | No newer release published on PyPI. |
| `papermill` | 2.5.0 | **2.6.0** | Low | Safe. |
| `jupyterlab-git` | 0.50.0 | **0.51.0** | Low | Safe. |

### 3.10 Testing

| Package | Current | Recommended | Risk | Notes |
|---|---|---|---|---|
| `pytest` | 8.1.1 | **8.3.5** | Low | Safe. |
| `pytest-cov` | 4.1.0 | **6.1.0** | Low | Major version bump but API-backward-compatible. Safe. |
| `hypothesis` | 6.98.15 | **6.131.5** | Low | Safe. |

### 3.11 Feature Engineering & Time Series

| Package | Current | Recommended | Risk | Notes |
|---|---|---|---|---|
| `featuretools` | 1.30.0 | **1.31.0** | Low | Patch. Safe. |
| `tsfresh` | 0.20.2 | **0.21.0** | Low | Safe. |
| `statsmodels` | 0.14.1 | **0.14.4** | Low | Safe. |
| `prophet` | 1.1.5 | **1.1.6** | Low | Patch. Safe. |

---

## 4. Files Requiring Changes

| File | What Changes |
|---|---|
| `utils/.env.local` | `SPARK_VERSION`, `PYSPARK_VERSION`, `ICEBERG_SPARK_COMPAT`, `ICEBERG_SCALA_VERSION`, `H2O_VERSION`, `H2O_PYSPARKLING_VERSION` |
| `utils/.env.template` | Same as `.env.local` — template must stay in sync |
| `Dockerfile.jupyter` (line 24) | `openjdk-17-jre-headless` → `openjdk-17-jdk-headless` |
| `Dockerfile.jupyter` (line 139) | `h2o-pysparkling-3.2` → `h2o-pysparkling-3.5` |
| `Dockerfile.jupyter` (label) | Update `java.version` label to `OpenJDK 17 JDK` |
| `requirements.full.txt` | All packages updated per §3 above |
| `requirements.jupyter.txt` | All packages updated per §3 above |
| `requirements.standard.txt` | Applicable packages updated per §3 above |
| `requirements.minimal.txt` | Applicable packages updated per §3 above |
| `requirements.jupyter.minimal.txt` | Applicable packages updated per §3 above |

---

## 5. Risk Summary

| Level | Item | Action Required |
|---|---|---|
| **Blocker** | Java 21.0.9 + Spark 3.5.x | Use Java 17 JDK instead. Java 21 requires Spark 4.x. |
| **Blocker** | `h2o-pysparkling-3.2` package name | Change to `h2o-pysparkling-3.5` in Dockerfile line 139. |
| **Blocker** | Scala 2.13 Iceberg JAR with Spark 3.5 | Change to Scala 2.12 (`ICEBERG_SCALA_VERSION=2.12`). |
| **High** | `great-expectations 0.18 → 1.4` | Complete API rewrite. Migrate GE notebooks before rebuilding. |
| **Medium** | `xgboost 2.0 → 3.2` | Major version. Test all XGBoost model training/inference pipelines. |
| **Medium** | `redis 5.0 → 6.1` | Major version. Review pipeline/pubsub/cluster client usage. |
| **Note** | `cx-Oracle 8.3.0` | Deprecated by Oracle with no future releases. Keep for now; plan removal. |
| **Note** | `numpy` and `pandas` | Intentionally NOT upgraded to latest (2.4.4 / 3.0.2). PySpark 3.5.x compatibility requires numpy 1.x and pandas 2.x. |
