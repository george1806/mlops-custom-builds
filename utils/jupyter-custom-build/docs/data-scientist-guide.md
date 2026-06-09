# Jupyter for Data Scientists — Usage Guide

The notebook image ships the full data-science stack on its **default Python 3.11** — so `import`
just works. No special setup, no interpreter flags.

## The basics

- Open JupyterLab, start a Python 3 notebook — that kernel already has the stack.
- `import pandas`, `sklearn`, `h2o`, `pyspark`, `oracledb`, `trino`, … all resolve to the pinned
  versions (see `packaged-versions.md`).
- Check what's available: `!pip list` in a cell.
- Need a package that isn't there? Request it on the platform side (it's added to the image, kept
  in sync with Airflow/executor) — avoid `!pip install` in a notebook; it won't persist.

## Examples

```python
# Data + ML — just import
import pandas as pd
from sklearn.ensemble import RandomForestClassifier
df = pd.read_parquet("s3://bucket/data.parquet")
```

```python
# Spark — connectors (Iceberg, S3A, GraphFrames, Trino JDBC) are preloaded; no --packages
from pyspark.sql import SparkSession
spark = SparkSession.builder.appName("nb").getOrCreate()
spark.range(1000).count()
```

```python
# h2o
import h2o; h2o.init()
```

```python
# Oracle / Trino
import oracledb, trino
con = oracledb.connect(user="…", password="…", dsn="host:1521/svc")
tc  = trino.dbapi.connect(host="trino", port=8080, user="me", catalog="hive")
```

## Preloaded Spark connectors (JARs)

Five connector JARs are baked in — on the Spark classpath **and** inside PySpark's own jars dir —
so a `SparkSession` works with **no** `--jars`, `--packages`, or `spark.jars.packages`.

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
  python -c "import pyspark, os; print(os.path.dirname(pyspark.__file__) + '/jars')"
  ```

## Notes

- This image is the Spark **driver**: a `SparkSession` here pairs with the matching
  `mlops/spark-executor` image — both run Python 3.11 with identical pins, so UDFs/cloudpickle line up.
- Versions are pinned and shared across Jupyter, Airflow, and the Spark executor — see
  `packaged-versions.md` for the full list.
