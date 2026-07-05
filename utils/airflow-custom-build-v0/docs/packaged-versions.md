# Airflow image (v0) — packaged versions reference

Quick reference of what's baked into the custom Airflow image and at which version. The
data-science stack is **byte-synced to the Jupyter driver** (same pins).

| | |
| --- | --- |
| **Image** | `mlops/airflow:3.0.2-oauth-v0-standard-<timestamp>` |
| **Build stage** | `standard` |
| **Requirements file** | `requirements.standard.txt` (byte-identical to Jupyter's) |
| **Env files** | `utils/.env.local` + overlay `utils/.env.airflow-v0` |
| **Python** | Airflow core on **3.12** (base); the DS stack in an isolated **3.11 venv** at `/opt/mlops-venv` (`$MLOPS_PYTHON`) |

See `data-scientist-guide.md` for how to use the venv from DAGs (`@ds_task`).

## Python packages — DS venv (from `requirements.standard.txt`)

| Package | Version | Purpose |
| --- | --- | --- |
| numpy | 1.26.4 | N-dimensional arrays, linear algebra (pinned <2.0 for PySpark 3.5.x) |
| pandas | 2.2.3 | DataFrames / tabular data |
| scipy | 1.13.1 | Scientific computing — stats, optimize, sparse |
| scikit-learn | 1.6.1 | Classical ML — models, preprocessing, metrics |
| matplotlib | 3.10.8 | Plotting |
| seaborn | 0.13.2 | Statistical plots on matplotlib |
| plotly | 6.7.0 | Interactive charts |
| xgboost | 3.2.0 | Gradient-boosted trees |
| lightgbm | 4.6.0 | Fast gradient boosting (large data) |
| catboost | 1.2.10 | Gradient boosting (categorical-friendly) |
| mlflow | 3.11.1 | Experiment tracking + model registry |
| oracledb | 3.4.2 | Oracle DB driver (pure-Python, successor to cx_Oracle) |
| cx-Oracle | 8.3.0 | Legacy Oracle driver (deprecated; kept for back-compat) |
| trino | 0.337.0 | Trino SQL client (DB-API) |
| minio | 7.2.20 | S3 / MinIO object-storage client |
| jupyter-dash | 0.4.2 | Dash apps (parity with Jupyter; rarely used in DAGs) |
| jupyterlab-git | 0.51.0 | Git UI (parity with Jupyter; not used at runtime) |
| pytest | 8.3.5 | Testing framework |
| pytest-cov | 6.1.0 | Coverage plugin for pytest |
| hypothesis | 6.131.5 | Property-based testing |
| kubernetes | 31.0.0 | Kubernetes Python client |
| statsmodels | 0.14.4 | Statistical models / time series |
| networkx | 3.6.1 | Graph analysis (pure Python) |
| graphframes-py | 0.12.1 | Python API for the GraphFrames Spark JAR (import name `graphframes`) |

## System / version-linked components — DS venv (build-args from `utils/.env.local`)

| Component | Version | Purpose |
| --- | --- | --- |
| Apache Spark | 3.5.8 (hadoop3) | Spark engine + `spark-submit` (driver runs on the venv) |
| PySpark | 3.5.8 | Spark Python API — must match Spark and the executor |
| h2o | 3.46.0.6 | H2O ML platform (AutoML) |
| h2o-pysparkling-3.5 | 3.46.0.6.post1 | H2O ↔ Spark integration (Sparkling Water) |
| setuptools | 59.8.0 | Build backend (pinned for pyspark / cx_Oracle sdist builds) |
| Java | OpenJDK 17 | JVM for Spark + h2o |
| Oracle Instant Client | 21.21 | Native libraries for oracledb / cx_Oracle |

## Spark connector JARs

Five connector JARs are added — on the Spark classpath **and** mirrored into PySpark's own jars
dir — so an in-process `SparkSession` and `spark-submit` both work with no `--jars` / `--packages`.

| Connector | Version | JAR file | Enables | Key class |
| --- | --- | --- | --- | --- |
| Apache Iceberg | 1.10.1 | `iceberg-spark-runtime-3.5_2.12-1.10.1.jar` | Iceberg tables — ACID, time-travel, schema evolution | `org.apache.iceberg.spark.SparkCatalog` |
| Hadoop AWS (S3A) | 3.3.4 | `hadoop-aws-3.3.4.jar` | read/write `s3a://` paths | `org.apache.hadoop.fs.s3a.S3AFileSystem` |
| AWS Java SDK bundle | 1.12.262 | `aws-java-sdk-bundle-1.12.262.jar` | AWS SDK that S3A depends on | `com.amazonaws.services.s3.AmazonS3` |
| GraphFrames | 0.12.1 (spark3_2.12) | `graphframes-spark3_2.12-0.12.1.jar` + `graphframes-graphx-spark3_2.12-0.12.1.jar` | DataFrame graph processing (pairs with `graphframes-py`) | `org.graphframes.GraphFrame` |
| Trino JDBC | 474 | `trino-jdbc-474.jar` | Spark ↔ Trino over JDBC | `io.trino.jdbc.TrinoDriver` |

**Locations** (both kept in sync):
- `/opt/spark/jars/` — used by `spark-submit`.
- PySpark's own jars dir — used by an in-process `SparkSession`. Find it with:
  ```bash
  $MLOPS_PYTHON -c "import pyspark, os; print(os.path.dirname(pyspark.__file__) + '/jars')"
  ```

## Airflow-side (on the base Python 3.12, for Keycloak OAuth)

| Component | Version | Purpose |
| --- | --- | --- |
| apache-airflow-providers-fab | Airflow 3.0.2 constraint | FAB auth manager (Keycloak login via `webserver_config.py`) |
| authlib | 1.3.1 | OIDC/OAuth client backing FAB's `AUTH_OAUTH` |

> The DS stack (incl. `pyspark`/`h2o`/`pysparkling` via `--build-arg`) installs into the **3.11 venv**,
> not Airflow's 3.12 — so Airflow core is never perturbed. Versions come from `utils/.env.local`,
> shared with Jupyter and the Spark executor. The FAB provider + Authlib are installed on the base
> 3.12 against Airflow's official constraints (so they match what Airflow 3.0.2 was tested with).
