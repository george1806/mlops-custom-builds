# Custom Jupyter Image — Stack Reference

**Last updated:** 2026-04-15
**Base image:** `harbor/mlops/jupyter:1.9.1`
**Maintained by:** MLOps Team

---

## Overview

This image extends the official Jupyter Docker Stack with a production-grade MLOps stack
designed for **air-gapped / offline Kubernetes deployments**. All dependencies — Python
packages, Java JDK, Apache Spark, Apache Iceberg, H2O, and Oracle Instant Client — are
baked into the image at build time. No internet access is required at runtime.

Three build stages are available. Each stage is a complete, self-contained image; they are
not layered on top of each other at runtime.

| Stage      | Image Size | Build Time | Purpose                                         |
| ---------- | ---------- | ---------- | ----------------------------------------------- |
| `minimal`  | ~2–3 GB    | ~2–3 min   | Core data science + Oracle + Trino              |
| `standard` | ~4–5 GB    | ~5–8 min   | Full ML stack + MLflow + Spark/H2O              |
| `full`     | ~8–10 GB   | ~15–20 min | Complete ML/DL including TensorFlow and PyTorch |

> The **standard** stage is the default and recommended for most ML pipeline workloads.
> Use **full** only when deep learning frameworks (TensorFlow, PyTorch) are needed.

---

## System Layer

These components are installed at the OS/JVM/binary level and apply to **all stages**.
Their versions are controlled exclusively by `utils/.env.local` — no hardcoding in the
Dockerfile.

| Component                 | Version             | Notes                                                                                     |
| ------------------------- | ------------------- | ----------------------------------------------------------------------------------------- |
| **Java JDK**              | OpenJDK 17 (64-bit) | Full JDK, not JRE. Spark 3.5.x supports Java 8/11/17 only — Java 21 requires Spark 4.x.   |
| **Apache Spark**          | 3.5.8 (Hadoop 3)    | LTS series. Latest patch: released 2026-01-15.                                            |
| **PySpark**               | 3.5.8               | Must exactly match the Spark binary version.                                              |
| **Apache Iceberg**        | 1.10.1              | JAR: `iceberg-spark-runtime-3.5_2.12`. Scala 2.12 — required for Spark 3.5.x.             |
| **hadoop-aws**            | 3.3.4               | S3A connector. Version must exactly match Spark's bundled Hadoop (3.3.4 for Spark 3.5.8). |
| **aws-java-sdk-bundle**   | 1.12.262            | AWS SDK. Hard dep of hadoop-aws 3.3.4 — version locked to its POM declaration.            |
| **GraphFrames**           | 0.12.1              | Graph processing. JARs: `graphframes-spark3_2.12-0.12.1` + `graphframes-graphx-spark3_2.12-0.12.1` (Maven Central, `io.graphframes`). datasketches not added (Spark-4.1-only approx path); Spark's bundled datasketches kept. |
| **H2O**                   | 3.46.0.6            | Standalone AutoML. Version is locked by PySparkling (see below).                          |
| **H2O PySparkling**       | 3.46.0.6.post1      | Package: `h2o-pysparkling-3.5`. Must align with Spark major.minor.                        |
| **Oracle Instant Client** | 21c (21.21)         | Provides `libclntsh.so` for both `cx-Oracle` and `oracledb`.                              |
| **Oracle SQL\*Plus**      | 21c                 | Optional; installed alongside Instant Client.                                             |

### Version lock constraints

- **hadoop-aws ↔ Hadoop bundle:** `hadoop-aws` version must exactly match the Hadoop version bundled with Spark. Spark 3.5.8 bundles Hadoop 3.3.4. Using any other `hadoop-aws` version causes `NoSuchMethodError` or class conflicts at runtime.
- **hadoop-aws ↔ aws-java-sdk-bundle:** `hadoop-aws-3.3.4` declares a hard Maven dependency on exactly `aws-java-sdk-bundle-1.12.262`. Any other SDK bundle version will fail at class loading with `ClassNotFoundException` on `com.amazonaws.*` classes.
- **GraphFrames ↔ Spark + Scala:** From 0.9+ GraphFrames is on Maven Central under `io.graphframes`, artifact `graphframes-spark${GRAPHFRAMES_SPARK_COMPAT}_${GRAPHFRAMES_SCALA_VERSION}` (COMPAT is the Spark major, `3`). 0.12.x splits graphx into its own module JAR, so both are installed. Its datasketches dep is only used by approximate triangle-count (Spark 4.1+), which is inactive on Spark 3.5.x — so no datasketches JAR is added and Spark's own bundled datasketches (`3.3.0`/`2.1.0`) is left untouched. On a Spark major upgrade (e.g. to 4.x), switch to the `spark4` artifact family and revisit whether datasketches must be aligned.

- **PySparkling ↔ H2O:** `h2o-pysparkling-3.5==3.46.0.6.post1` declares a hard pip
  dependency on exactly `h2o==3.46.0.6`. Setting `H2O_VERSION` to any other value causes
  a pip conflict at build time.
- **PySparkling ↔ Spark:** The pip package name (`h2o-pysparkling-3.5`) encodes the Spark
  major.minor. If Spark is upgraded to 3.6 or 4.x, `H2O_PYSPARKLING_SPARK_COMPAT` in
  `.env.local` must be updated to match — and the corresponding package must exist on PyPI.
- **Iceberg ↔ Scala:** Spark 3.5.x ships Scala 2.12. Using the wrong Scala variant of the
  Iceberg JAR (e.g. `_2.13`) will cause `ClassNotFoundException` at Spark session startup.

---

## Python Package Stack by Stage

### Shared: All Stages Include These

These packages are present in `minimal`, `standard`, and `full`.

**Core Science** _(PySpark-constrained — see pinning note below)_

| Package        | Version |
| -------------- | ------- |
| `numpy`        | 1.26.4  |
| `pandas`       | 2.2.3   |
| `scikit-learn` | 1.6.1   |

**Visualization**

| Package      | Version |
| ------------ | ------- |
| `matplotlib` | 3.10.8  |
| `seaborn`    | 0.13.2  |

**Database Connectors**

| Package     | Version | Notes                                                                                      |
| ----------- | ------- | ------------------------------------------------------------------------------------------ |
| `oracledb`  | 3.4.2   | Official Oracle driver — actively developed                                                |
| `cx-Oracle` | 8.3.0   | Deprecated by Oracle (2023). Kept for backward compatibility. Migrate usage to `oracledb`. |

**Notebook & Testing**

| Package          | Version |
| ---------------- | ------- |
| `ipywidgets`     | 8.1.5   |
| `papermill`      | 2.6.0   |
| `jupyterlab-git` | 0.51.0  |
| `pytest`         | 8.3.5   |
| `pytest-cov`     | 6.1.0   |

**Utilities**

| Package         | Version |
| --------------- | ------- |
| `minio`         | 7.2.20  |
| `python-dotenv` | 1.1.0   |
| `pyyaml`        | 6.0.2   |
| `tqdm`          | 4.67.1  |
| `joblib`        | 1.4.2   |
| `click`         | 8.1.8   |

---

### Minimal Stage — `requirements.minimal.txt`

Packages listed above **plus**:

**Extended Data Science**

| Package    | Version |
| ---------- | ------- |
| `scipy`    | 1.13.1  |
| `openpyxl` | 3.1.5   |
| `xlrd`     | 2.0.2   |

**Additional Database Connectors**

| Package           | Version |
| ----------------- | ------- |
| `psycopg2-binary` | 2.9.11  |
| `sqlalchemy`      | 2.0.49  |
| `trino`           | 0.337.0 |

**API & Web**

| Package    | Version |
| ---------- | ------- |
| `requests` | 2.32.3  |
| `httpx`    | 0.28.1  |

---

### Standard Stage — `requirements.standard.txt`

Everything in Minimal **plus**:

**Gradient Boosting**

| Package    | Version |
| ---------- | ------- |
| `xgboost`  | 3.2.0   |
| `lightgbm` | 4.6.0   |
| `catboost` | 1.2.10  |

**MLOps**

| Package  | Version |
| -------- | ------- |
| `mlflow` | 3.11.1  |

**Visualization**

| Package  | Version |
| -------- | ------- |
| `plotly` | 6.7.0   |

**Time Series**

| Package       | Version |
| ------------- | ------- |
| `statsmodels` | 0.14.4  |

**Graph Machine Learning**

| Package          | Version | Notes                                                                                                                                         |
| ---------------- | ------- | --------------------------------------------------------------------------------------------------------------------------------------------- |
| `networkx`       | 3.6.1   | Pure Python graph analysis. No numpy/pandas constraints — safe with all PySpark pins.                                                         |
| `graphframes-py` | 0.12.1  | Python API for the GraphFrames JAR. pip name: `graphframes-py`; import name: `graphframes`. From 0.12.x the JAR and PyPI pin track the same release. |

**Infrastructure**

| Package        | Version |
| -------------- | ------- |
| `kubernetes`   | 31.0.0  |
| `hypothesis`   | 6.131.5 |
| `jupyter-dash` | 0.4.2   |

---

### Full Stage — `requirements.full.txt`

Everything in Standard **plus**:

**Deep Learning**

| Package       | Version | Notes                                       |
| ------------- | ------- | ------------------------------------------- |
| `tensorflow`  | 2.21.0  | Latest TF 2.x; compatible with numpy 1.26.4 |
| `torch`       | 2.11.0  | PyTorch 2.x LTS                             |
| `torchvision` | 0.26.0  | Must match torch version exactly            |

**Extended MLOps**

| Package              | Version | Notes                                |
| -------------------- | ------- | ------------------------------------ |
| `wandb`              | 0.26.0  | Weights & Biases experiment tracking |
| `dvc`                | 3.67.1  | Data version control                 |
| `great-expectations` | 1.16.0  | See upgrade note below               |

**High-Performance Data Processing**

| Package    | Version |
| ---------- | ------- |
| `polars`   | 1.39.3  |
| `pyarrow`  | 20.0.0  |
| `openpyxl` | 3.1.5   |
| `xlrd`     | 2.0.2   |

**Extended Database Connectors**

| Package           | Version |
| ----------------- | ------- |
| `psycopg2-binary` | 2.9.11  |
| `pymongo`         | 4.16.0  |
| `sqlalchemy`      | 2.0.49  |
| `redis`           | 7.4.0   |
| `trino`           | 0.337.0 |

**API & Web**

| Package    | Version  |
| ---------- | -------- |
| `requests` | 2.32.3   |
| `httpx`    | 0.28.1   |
| `fastapi`  | 0.115.12 |
| `uvicorn`  | 0.34.0   |

**Feature Engineering & Time Series**

| Package        | Version |
| -------------- | ------- |
| `featuretools` | 1.31.0  |
| `tsfresh`      | 0.21.0  |
| `prophet`      | 1.1.6   |
| `scipy`        | 1.13.1  |
| `bokeh`        | 3.9.0   |

---

## Critical Constraints

### numpy and pandas are intentionally NOT at their absolute latest

```
numpy  pinned to 1.26.4   (latest available: 2.4.4)
pandas pinned to 2.2.3    (latest available: 3.0.2)
```

**Why:** PySpark 3.5.x was not validated against numpy 2.x (breaking C-API changes) or
pandas 3.x (Copy-on-Write became the default in 3.0, which breaks PySpark's pandas bridge
and `toPandas()`). Upgrading these without also upgrading PySpark will cause silent
data-correctness issues or runtime crashes in Spark jobs.

**When to revisit:** When the project migrates to PySpark 4.x, these ceilings can be
lifted and both packages can be upgraded to their then-latest versions.

### scipy is conservatively pinned

```
scipy pinned to 1.13.1
```

scipy 1.13.1 is the last minor version verified compatible with numpy 1.26.4 in this
stack. Upgrading scipy before upgrading numpy risks a transitive numpy 2.x pull.

### cx-Oracle is deprecated

Oracle officially ended development on `cx-Oracle` in 2023. No new versions will be
published. `cx-Oracle==8.3.0` is included solely for backward compatibility with existing
notebooks and pipelines that import it. All new code should use `oracledb` instead, which
is the official successor and supports the same connection patterns.

### great-expectations 0.18 → 1.x is a breaking change (full stage)

The `great-expectations` API was completely redesigned in 1.0. If you have existing
validation suites or checkpoints written against the 0.18 API, they will not run against
1.16.0 without migration. Review the
[GE 1.0 migration guide](https://docs.greatexpectations.io/docs/migration_guide) before
building the full stage if GE pipelines exist.

### xgboost 3.x contains API changes (standard + full stages)

XGBoost crossed a major version boundary (2.x → 3.x). The core training API is stable,
but some advanced parameters in `XGBClassifier`, `XGBRegressor`, and `xgboost.train()`
were renamed or removed. Test existing XGBoost model training code before promoting a new
image to production.

---

## For Builders

### Changing component versions

All version-pinned components are defined in one place — `utils/.env.local`. Nothing is
hardcoded in the Dockerfile or build script. To upgrade a component:

```bash
# Example: upgrade Spark to a new 3.5.x patch
SPARK_VERSION=3.5.9
PYSPARK_VERSION=3.5.9

# Example: upgrade H2O PySparkling (both values must move together)
H2O_VERSION=3.46.0.7
H2O_PYSPARKLING_VERSION=3.46.0.7.post1
```

Then rebuild:

```bash
cd utils/jupyter-custom-build
./build-jupyter-image.sh
```

### Key build-arg variables (`.env.local` → Dockerfile)

| Variable                       | Drives                                                                    |
| ------------------------------ | ------------------------------------------------------------------------- |
| `JAVA_VERSION`                 | `openjdk-${JAVA_VERSION}-jdk-headless` install + `JAVA_HOME` path         |
| `SPARK_VERSION`                | Spark binary download URL                                                 |
| `HADOOP_VERSION`               | Spark bundle variant (`spark-X.Y.Z-bin-hadoopN.tgz`)                      |
| `PYSPARK_VERSION`              | `pip install pyspark==`                                                   |
| `ICEBERG_VERSION`              | Iceberg JAR filename + Maven download URL                                 |
| `ICEBERG_SPARK_COMPAT`         | Iceberg JAR Spark compat segment (e.g. `3.5`)                             |
| `ICEBERG_SCALA_VERSION`        | Iceberg JAR Scala segment (e.g. `2.12`)                                   |
| `HADOOP_AWS_VERSION`           | hadoop-aws JAR version — must match Spark's bundled Hadoop exactly        |
| `AWS_SDK_BUNDLE_VERSION`       | aws-java-sdk-bundle JAR — must match hadoop-aws POM hard dep              |
| `GRAPHFRAMES_VERSION`          | GraphFrames upstream release version (e.g. `0.12.1`)                      |
| `GRAPHFRAMES_SPARK_COMPAT`     | GraphFrames artifact Spark major segment (`3`)                            |
| `GRAPHFRAMES_SCALA_VERSION`    | GraphFrames Scala segment — must match `ICEBERG_SCALA_VERSION`            |
| `H2O_VERSION`                  | `pip install h2o==`                                                       |
| `H2O_PYSPARKLING_SPARK_COMPAT` | PySparkling package name: `h2o-pysparkling-${COMPAT}`                     |
| `H2O_PYSPARKLING_VERSION`      | PySparkling pip version                                                   |
| `SETUPTOOLS_VERSION`           | setuptools pin required by PySparkling and cx-Oracle builds               |
| `ORACLE_CLIENT_VERSION`        | Oracle Instant Client download path and directory name                    |

### Adding a package

Add it to the appropriate requirements file with an explicit version pin, then rebuild.
Do **not** add `pyspark`, `h2o`, or `h2o-pysparkling-*` to any requirements file — these
are installed via build-args to keep their versions tightly coupled to the system layer.

### Promoting to a new Spark major.minor

A Spark major.minor upgrade requires coordinated changes across several variables:

1. `SPARK_VERSION` and `PYSPARK_VERSION` — new release
2. `H2O_PYSPARKLING_SPARK_COMPAT` — must match new Spark major.minor
3. `H2O_VERSION` and `H2O_PYSPARKLING_VERSION` — latest PySparkling for that Spark version
4. `ICEBERG_SPARK_COMPAT` — new Spark version segment
5. `ICEBERG_SCALA_VERSION` — Spark 3.x uses `2.12`; Spark 4.x uses `2.13`
6. `JAVA_VERSION` — Java 17 covers Spark 3.5.x; Spark 4.x enables Java 21

---

## For Users

### Importing Spark in notebooks

```python
from pyspark.sql import SparkSession

spark = SparkSession.builder \
    .appName("my-job") \
    .config("spark.sql.extensions", "org.apache.iceberg.spark.extensions.IcebergSparkSessionExtensions") \
    .config("spark.sql.catalog.local", "org.apache.iceberg.spark.SparkCatalog") \
    .getOrCreate()
```

### Importing H2O (standalone)

```python
import h2o
h2o.init()   # starts a local H2O cluster using the embedded JVM
```

### Importing H2O PySparkling (Spark-backed H2O)

```python
from pysparkling import H2OContext
hc = H2OContext.getOrCreate()
```

### Graph Machine Learning

NetworkX (pure Python, no Spark required):

```python
import networkx as nx
G = nx.karate_club_graph()
print(nx.pagerank(G))
```

GraphFrames (Spark-backed, requires an active SparkSession):

```python
from graphframes import GraphFrame
from pyspark.sql import SparkSession

spark = SparkSession.builder.appName("graph-job").getOrCreate()

vertices = spark.createDataFrame([("a", "Alice"), ("b", "Bob")], ["id", "name"])
edges    = spark.createDataFrame([("a", "b", "follows")], ["src", "dst", "rel"])
g = GraphFrame(vertices, edges)
g.pageRank(resetProbability=0.15, maxIter=10).vertices.show()
```

> The GraphFrames JARs (`graphframes-spark3_2.12-0.12.1.jar` + its graphx module JAR) are
> pre-loaded in both `$SPARK_HOME/jars/` and the pyspark pip jars directory, so no `--packages`
> flag is needed.

### Connecting to Oracle

Prefer `oracledb` for all new code:

```python
import oracledb
conn = oracledb.connect(user="user", password="pass", dsn="host:port/service")
```

Legacy `cx-Oracle` connections continue to work but will not receive updates:

```python
import cx_Oracle
conn = cx_Oracle.connect("user/pass@host:port/service")
```

### Running Trino queries

```python
from trino.dbapi import connect
conn = connect(host="trino-host", port=8080, user="user", catalog="hive", schema="default")
cur = conn.cursor()
cur.execute("SELECT * FROM my_table LIMIT 10")
rows = cur.fetchall()
```

---

## Verification

The Dockerfile runs `verify_packages.py` as the final build step. It validates every
critical import inside the image before the push to Harbor. If any critical package
fails to import, the build exits non-zero and the image is not pushed.

Critical packages (hard fail on import error):
`cx_Oracle`, `oracledb`, `h2o`, `trino`, `pyspark`, `numpy`, `pandas`, `scikit-learn`,
`matplotlib`, `seaborn`, `minio`, `pytest`, `jupyterlab_git`, `black`, `isort`

Optional packages (warning only — absent in minimal stage, present in standard/full):
`scipy`, `plotly`, `xgboost`, `lightgbm`, `catboost`, `mlflow`, `statsmodels`,
`hypothesis`, `kubernetes`, `jupyter_dash`, `networkx`, `graphframes-py`

JAR-only components verified via shell `ls` checks (no Python import):
`hadoop-aws`, `aws-java-sdk-bundle`, and `graphframes` JAR presence in both `$SPARK_HOME/jars/`
and the pyspark pip jars directory.

---

## Related Files

| File                                       | Purpose                                              |
| ------------------------------------------ | ---------------------------------------------------- |
| `utils/.env.local`                         | All component versions and build configuration       |
| `utils/.env.template`                      | Template for new environments — copy to `.env.local` |
| `Dockerfile.jupyter`                       | Full image definition — no hardcoded versions        |
| `build-jupyter-image.sh`                   | Build and push pipeline                              |
| `verify_packages.py`                       | In-image package verification script                 |
| `docs/spark-3.5.8-compatibility-report.md` | Full compatibility research and upgrade rationale    |
| `README.md`                                | Build instructions, Airflow usage, troubleshooting   |
