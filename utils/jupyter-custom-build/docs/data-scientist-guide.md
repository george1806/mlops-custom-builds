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

Five connector JARs (Iceberg, Hadoop S3A, AWS SDK, GraphFrames, Trino JDBC) are baked in — on the
Spark classpath **and** in PySpark's jars dir — so a `SparkSession` needs **no** `--jars`,
`--packages`, or `spark.jars.packages`. Full list (versions, filenames, key classes, locations) →
`packaged-versions.md`.

## Notes

- This image is the Spark **driver**: a `SparkSession` here pairs with the matching
  `mlops/spark-executor` image — both run Python 3.11 with identical pins, so UDFs/cloudpickle line up.
- Versions are pinned and shared across Jupyter, Airflow, and the Spark executor — see
  `packaged-versions.md` for the full list.
