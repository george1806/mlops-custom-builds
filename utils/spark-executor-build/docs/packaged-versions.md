# Spark executor image — packaged versions reference

Quick reference of what's baked into the Spark executor image and at which version. This image is
**not used interactively** — it's the executor pod image Spark launches; the data-science set is a
deliberate **subset** of Jupyter's (compute libs only — no notebook/viz/DB tooling).

| | |
| --- | --- |
| **Image** | `mlops/spark-executor-v1.2:3.5.8-standard` |
| **Build stage** | `standard` |
| **Requirements file** | `requirements.standard.txt` (subset of Jupyter's; pins match for shared libs) |
| **Env file** | `utils/.env.local` |
| **Python** | base **3.10** (untouched) + system **3.11** at `/usr/bin/python3.11` holding the stack; `PYSPARK_PYTHON=/usr/bin/python3.11` |

## Python packages (from `requirements.standard.txt`)

| Package | Version | Purpose |
| --- | --- | --- |
| numpy | 1.26.4 | N-dimensional arrays, linear algebra |
| pandas | 2.2.3 | DataFrames (for pandas UDFs / `mapInPandas`) |
| scipy | 1.13.1 | Scientific computing — stats, optimize, sparse |
| scikit-learn | 1.6.1 | Classical ML on executors |
| xgboost | 3.2.0 | Gradient-boosted trees |
| lightgbm | 4.6.0 | Fast gradient boosting (large data) |
| catboost | 1.2.10 | Gradient boosting (categorical-friendly) |
| mlflow | 3.11.1 | Experiment tracking client |
| minio | 7.2.20 | S3 / MinIO object-storage client |
| statsmodels | 0.14.4 | Statistical models / time series |
| networkx | 3.4.2 | Graph analysis (pure Python) — *lags Jupyter's 3.6.1; reconcile if it matters* |
| graphframes-py | 0.12.1 | Python API for the GraphFrames Spark JAR (import name `graphframes`) |

## System / version-linked components (build-args from `utils/.env.local`)

| Component | Version | Purpose |
| --- | --- | --- |
| Apache Spark | 3.5.8 | **From the base image** (`spark-base`), not downloaded |
| PySpark | 3.5.8 | Spark Python API — pip-installed, must match Spark + the driver |
| h2o | 3.46.0.6 | H2O ML platform (AutoML) |
| h2o-pysparkling-3.5 | 3.46.0.6.post1 | H2O ↔ Spark integration (Sparkling Water) |
| setuptools | 59.8.0 | Build backend (pinned for pyspark sdist build) |
| Java | OpenJDK 17 | JVM for Spark + h2o (from base) |

> `pyspark`, `h2o`, `h2o-pysparkling` are installed via `--build-arg`; Spark itself comes from the
> base image. Versions come from `utils/.env.local`, shared with Jupyter and Airflow so the driver
> and executor run the **same Python (3.11) and same pins** — required for cloudpickle / pandas-UDF
> compatibility.

## Spark connector JARs

Five connector JARs are added to the image — on the Spark classpath **and** mirrored into PySpark's
own jars dir — so `spark-submit` and an in-process `SparkSession` both work with no `--jars` /
`--packages`. Versions come from `utils/.env.local` (identical to the Jupyter driver).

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
  python3.11 -c "import pyspark, os; print(os.path.dirname(pyspark.__file__) + '/jars')"
  ```
