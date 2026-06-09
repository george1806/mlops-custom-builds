# Airflow for Data Scientists — Usage Guide

How to write DAGs on the custom MLOps Airflow image (`mlops/airflow:3.0.2-oauth-v0-…`). Read the
**Mental model** and **One rule** sections once; the rest is examples and reference.

---

## Mental model — two Python interpreters

This image runs **two separate Python interpreters on purpose**:

| Interpreter | Where | Holds | You reach it with |
| --- | --- | --- | --- |
| **Airflow's Python 3.12** | the image default | Airflow core + providers (and Airflow's *own* pandas/numpy) | `python`, `python3` (the default) |
| **The data-science venv, Python 3.11** | `/opt/mlops-venv` | the **full Jupyter-synced stack** (pandas 2.2.3, scikit-learn, h2o, pyspark, oracledb, trino, …) | `$MLOPS_PYTHON`, `mlops-python` |

**Why two?** The data-science stack is pinned to the **exact versions the Jupyter driver uses**, and
some of those (e.g. `pandas 2.2.3`, `sqlalchemy 2.0`) are **incompatible with Airflow 3.0.2 core**.
Keeping the stack in an isolated 3.11 venv means your libraries never break Airflow, and Airflow
never downgrades your libraries. (Same idea the Spark **executor** image uses — it also runs the
stack on a separate 3.11; see `docs/incompatibilities.md` for the version conflict table.)

The handles baked into the image:

```
$MLOPS_PYTHON   = /opt/mlops-venv/bin/python   # Python 3.11 + the DS stack
$MLOPS_VENV     = /opt/mlops-venv
mlops-python                                   # shell shim → the same interpreter
```

---

## The one rule

> **Run your data-science code on the venv, via `@ds_task` (or `ExternalPythonOperator`).**
> A plain `PythonOperator` / `@task` runs on **Airflow's** 3.12 interpreter, which has *different*
> package versions (e.g. pandas 2.1.4, not 2.2.3) — not the Jupyter-synced stack.

To make this effortless, use the one-line helper below so you never type an interpreter path.

### Set up the helper once (in your DAGs repo)

```python
# dags/dag_utils.py
import os
from functools import partial
from airflow.decorators import task

# Runs the task body on the py3.11 DS venv (the Jupyter-synced stack).
ds_task = partial(task.external_python, python=os.environ["MLOPS_PYTHON"])
```

Now your DAGs look completely normal:

```python
# dags/featurize_dag.py
from datetime import datetime
from airflow import DAG
from dag_utils import ds_task

with DAG("featurize", start_date=datetime(2026, 1, 1), schedule=None, catchup=False):

    @ds_task()
    def featurize():
        import pandas as pd            # -> 2.2.3 (the synced version)
        import numpy as np
        from sklearn.preprocessing import StandardScaler
        df = pd.DataFrame({"x": np.arange(10)})
        return float(StandardScaler().fit_transform(df[["x"]]).std())

    featurize()
```

Anything you `import` inside a `@ds_task` function resolves against the venv — pandas, scikit-learn,
h2o, oracledb, trino, mlflow, xgboost, etc. — at the exact Jupyter versions.

---

## Examples

### 1. Train with h2o / xgboost

```python
@ds_task()
def train():
    import h2o
    h2o.init()
    # ... h2o AutoML / model training ...
    h2o.cluster().shutdown()
```

### 2. Run a Spark job (driver and executor both Python 3.11)

The venv **is** the Spark driver (`PYSPARK_PYTHON` already points at it), so a `SparkSession` from a
`@ds_task` matches the Spark **executor** image's Python 3.11 — pandas UDFs and cloudpickle line up.

```python
@ds_task()
def spark_job():
    from pyspark.sql import SparkSession
    spark = (SparkSession.builder
             .appName("ds-job")
             # executor image must be the matching mlops/spark-executor tag:
             .config("spark.kubernetes.container.image",
                     "…/mlops/spark-executor-v1.2:3.5.8-standard")
             .getOrCreate())
    spark.range(1000).groupBy().count().show()
    spark.stop()
```

The five connectors are already on the classpath (Iceberg, hadoop-aws/S3A, AWS SDK, GraphFrames,
Trino JDBC) — no `--packages` needed.

### 3. Query Oracle / Trino, read S3

```python
@ds_task()
def pull():
    import oracledb, trino, pandas as pd
    # Oracle (Instant Client is installed in the image):
    with oracledb.connect(user="…", password="…", dsn="host:1521/svc") as c:
        df = pd.read_sql("select * from t where rownum < 100", c)
    # Trino:
    tc = trino.dbapi.connect(host="trino", port=8080, user="airflow", catalog="hive")
    ...
```

### 4. Shell / external script on the venv

```python
from airflow.operators.bash import BashOperator
BashOperator(task_id="score", bash_command="mlops-python /opt/airflow/dags/scripts/score.py")
```

### 5. Heavy / isolated work as a pod (optional, most robust)

For big jobs, run the Jupyter or executor image directly via `KubernetesPodOperator` — inside that
pod `import pandas` is the synced 2.2.3 natively, and the orchestrator stays thin.

---

## The footgun (and the fix)

```python
# ❌ WRONG — runs on Airflow's 3.12 interpreter
@task
def bad():
    import pandas as pd     # -> 2.1.4 (Airflow's pandas), NOT the synced 2.2.3
                            # and h2o / pyspark / oracledb aren't here at all -> ImportError
```
```python
# ✅ RIGHT — runs on the 3.11 DS venv
@ds_task()
def good():
    import pandas as pd     # -> 2.2.3
```

Rule of thumb: **if it imports a data-science library, it must be a `@ds_task`** (or
`ExternalPythonOperator` / `KubernetesPodOperator`). Plain `PythonOperator` is only for light
orchestration glue (triggering, branching, XCom plumbing).

---

## What's installed (and how to check)

The venv carries the **standard** Jupyter stack, pinned identically to the Jupyter driver — e.g.
`numpy 1.26.4`, `pandas 2.2.3`, `scipy 1.13.1`, `scikit-learn 1.6.1`, `matplotlib`, `seaborn`,
`plotly`, `xgboost`, `lightgbm`, `catboost`, `mlflow 3.11.1`, `statsmodels`, `networkx 3.6.1`,
`graphframes-py`, `minio`, `oracledb`, `cx_Oracle`, `trino`, `kubernetes`, plus `pyspark 3.5.8`,
`h2o 3.46.0.6`, and PySparkling.

Check versions live:

```bash
# in a running pod / container
mlops-python -c "import pandas, sklearn, h2o; print(pandas.__version__, sklearn.__version__, h2o.__version__)"
mlops-python -m pip list           # full venv inventory
```

Need a package that isn't there? It must be added on the **Jupyter** side first and re-synced
(v0's `requirements.*.txt` are byte-identical to Jupyter's) — ask the platform team; don't
`pip install` into a running task.

---

## Preloaded Spark connectors (JARs)

Five connector JARs are baked into the image — on the Spark classpath **and** inside PySpark's own
jars dir — so both an in-process `SparkSession` and `spark-submit` work with **no** `--jars`,
`--packages`, or `spark.jars.packages`.

| Connector | Version | JAR file | Enables | Key class |
| --- | --- | --- | --- | --- |
| Apache Iceberg | 1.10.1 | `iceberg-spark-runtime-3.5_2.12-1.10.1.jar` | Iceberg tables — ACID, time-travel, schema evolution | `org.apache.iceberg.spark.SparkCatalog` |
| Hadoop AWS (S3A) | 3.3.4 | `hadoop-aws-3.3.4.jar` | read/write `s3a://` paths | `org.apache.hadoop.fs.s3a.S3AFileSystem` |
| AWS Java SDK bundle | 1.12.262 | `aws-java-sdk-bundle-1.12.262.jar` | AWS SDK that S3A depends on | `com.amazonaws.services.s3.AmazonS3` |
| GraphFrames | 0.8.4-spark3.5-s_2.12 | `graphframes-0.8.4-spark3.5-s_2.12.jar` | DataFrame graph processing (pairs with the `graphframes-py` package) | `org.graphframes.GraphFrame` |
| Trino JDBC | 474 | `trino-jdbc-474.jar` | Spark ↔ Trino over JDBC | `io.trino.jdbc.TrinoDriver` |

**Locations** (both kept in sync):
- `/opt/spark/jars/` — used by `spark-submit` / cluster Spark.
- PySpark's own jars dir — used by an in-process `SparkSession`. Find it with:
  ```bash
  $MLOPS_PYTHON -c "import pyspark, os; print(os.path.dirname(pyspark.__file__) + '/jars')"
  ```

```python
spark.read.format("iceberg").load("db.table")     # Iceberg (catalog conf still set by you)
spark.read.parquet("s3a://bucket/path")            # S3A
(spark.read.format("jdbc")                          # Trino over JDBC
   .option("url", "jdbc:trino://trino:8080/hive")
   .option("driver", "io.trino.jdbc.TrinoDriver")
   .option("dbtable", "schema.t").load())
```

---

## Logging in (Keycloak)

The UI authenticates against **Keycloak** (OIDC) via the FAB auth manager. You don't configure
anything — just log in with your corporate account. Your **Keycloak group** maps to an Airflow role:

| Keycloak group | Airflow role | Can |
| --- | --- | --- |
| `airflow_admin` | Admin | everything |
| `airflow_op` | Op | view + manage/trigger DAGs |
| `airflow_user` | User | read-only + trigger |
| `airflow_viewer` | Viewer | read-only |
| (none) | Public | no access — ask to be added to a group |

If you land on a near-empty UI, you're in `Public` — request the right group from the platform team.

---

## Quick reference

| Thing | Value |
| --- | --- |
| Default `python` / `python3` | Airflow's **3.12** (orchestration only — *not* the DS stack) |
| DS interpreter | `$MLOPS_PYTHON` = `/opt/mlops-venv/bin/python` (**3.11**) or `mlops-python` |
| Run DS code in a DAG | `@ds_task()` (= `ExternalPythonOperator(python=$MLOPS_PYTHON)`) |
| Spark driver Python | `$PYSPARK_PYTHON` = the venv (matches the 3.11 executor) |
| Spark connectors | Iceberg, hadoop-aws (S3A), AWS SDK, GraphFrames, Trino JDBC — preloaded |
| Add a package | sync on the Jupyter side; rebuild — not at runtime |
| Versions reference | `docs/incompatibilities.md` (Jupyter↔Airflow), this image = **standard** stage |

**Golden rule, one more time:** data-science imports go inside `@ds_task`. Everything else is normal
Airflow.
