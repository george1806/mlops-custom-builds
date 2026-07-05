# Custom Jupyter Image Builder — MLOps Driver

> Docs: `docs/packaged-versions.md` (packaged libs + versions) · `docs/data-scientist-guide.md` (notebook usage).

Builds the custom Jupyter image that runs as the **Spark driver** in our offline MLOps cluster.
Version-locked to the Spark executor image (`utils/spark-executor-build/`) via the shared
`utils/.env.local` — driver and executor cannot drift on Spark, the JAR set, H2O, or any
shared python library.

## What it produces

| Output  | Tag                                                                                |
| ------- | ---------------------------------------------------------------------------------- |
| Image   | `${HARBOR_URL}/${HARBOR_PROJECT}/jupyter:cv-${BUILD_STAGE}-YYYYMMDD-HHMMSS`        |
| Example | `vtzkwl-bigdata-harbor01.vodacomtz.corp/mlops/jupyter:cv-standard-20260527-145838` |

Tag includes a timestamp so each rebuild is uniquely addressable.

## Files

| File                                                            | Purpose                                                                           |
| --------------------------------------------------------------- | --------------------------------------------------------------------------------- |
| `Dockerfile.jupyter`                                            | Build recipe — Java 17, Spark 3.5.8, 5 JARs, Oracle Instant Client, python stack. |
| `build-jupyter-image.sh`                                        | Orchestrator — load env, validate, login, pull base, build, smoke-test, push.     |
| `requirements.minimal.txt`                                      | Conservative core data stack.                                                     |
| `requirements.standard.txt`                                     | Default — adds gradient boosting + mlflow + graph ML.                             |
| `requirements.full.txt`                                         | Full ML/DL stack.                                                                 |
| `requirements.jupyter.minimal.txt` / `requirements.jupyter.txt` | Legacy jupyter-only stage variants (rarely used).                                 |
| `verify_packages.py`                                            | In-build python import check (CRITICAL hard-fail / OPTIONAL soft-warn).           |
| `docs/`                                                         | Reference notes (image registry, compatibility report).                           |

Shared with the Spark executor:

| File               | Purpose                                                     |
| ------------------ | ----------------------------------------------------------- |
| `utils/.env.local` | Single source of truth for all version pins + Harbor creds. |

## Prerequisites

| Requirement                              | Notes                                                                                                                                                                                |
| ---------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------ |
| Build host with internet egress          | JARs from Maven Central, Spark tarball from Apache archive, Oracle Instant Client from Oracle, wheels from PyPI. The runtime cluster is air-gapped — the image ships self-contained. |
| Docker daemon trusts the Harbor cert     | Verified by existing builds.                                                                                                                                                         |
| Harbor credentials in `utils/.env.local` | `HARBOR_URL`, `HARBOR_USER`, `HARBOR_ADMIN_PASSWORD`, `HARBOR_PROJECT`.                                                                                                              |
| Base Jupyter image present in Harbor     | Pulled by the build script when `PULL_BASE_IMAGE=true`.                                                                                                                              |

## Build commands

### Default — build + smoke-test + push to Harbor

```bash
./utils/jupyter-custom-build/build-jupyter-image.sh
```

The script logs in to Harbor, optionally pulls the base, runs `docker build` (which executes
`verify_packages.py` + the system-component JAR checks), then runs the **runtime smoke test**
in a fresh container off the just-built image. Only if everything passes does it push.

### Dry-run — build + smoke-test locally, **no push**

```bash
./utils/jupyter-custom-build/build-jupyter-image.sh --dry-run
```

Saves the built tag to `.last-build-tag` so you can promote it later without rebuilding.

### Promote — push the last dry-run tag

```bash
./utils/jupyter-custom-build/build-jupyter-image.sh --promote
```

Reads `.last-build-tag`, re-logs in to Harbor, runs `docker push` against that exact tag.
No rebuild. Errors out if `--dry-run` hasn't been run yet or the image is no longer local.

### Other flags

| Flag           | Effect                                                                                   |
| -------------- | ---------------------------------------------------------------------------------------- |
| `--skip-smoke` | Skip the runtime smoke test. Use only if you've already validated the image another way. |
| `-h`, `--help` | Usage.                                                                                   |

### Legacy env var (still honoured)

```bash
LOCAL_BUILD_ONLY=true ./build-jupyter-image.sh
```

Skips the push but does **not** run the smoke test and does **not** save a tag. Prefer `--dry-run`.

## What the smoke test proves

A short Python script runs inside `docker run --rm` against the freshly built image. It:

1. Starts a real `SparkSession.builder.master("local[1]")` — proves the JVM boots inside the image.
2. Calls `jvm.java.lang.Class.forName(...)` for every JAR's marker class — proves each JAR is on the runtime classpath:
    - `org.apache.iceberg.spark.SparkCatalog` (Iceberg)
    - `org.apache.hadoop.fs.s3a.S3AFileSystem` (hadoop-aws)
    - `com.amazonaws.services.s3.AmazonS3` (aws-sdk-bundle)
    - `org.graphframes.GraphFrame` (GraphFrames)
    - `io.trino.jdbc.TrinoDriver` (Trino JDBC)
3. Imports `h2o` and `trino` (the python client).
4. Non-zero exit → the script `print_error`s → the push is gated off, no broken image reaches Harbor.

Typical wall-clock: ~50–75 s.

## What's in the image

| Component                 | Version / source                                                                                                                     |
| ------------------------- | ------------------------------------------------------------------------------------------------------------------------------------ |
| Base                      | `${HARBOR_URL}/${HARBOR_PROJECT}/jupyter:${JUPYTER_VERSION}` (default 1.9.1, mirrored mlrun jupyter).                                |
| Java                      | OpenJDK 17 JDK headless (Spark 3.5.x supports 8/11/17; 17 is the LTS recommendation).                                                |
| Apache Spark              | 3.5.8 (hadoop3 bundle).                                                                                                              |
| PySpark                   | 3.5.8 pip package (exact match with the Spark binary).                                                                               |
| Iceberg JAR               | `iceberg-spark-runtime-3.5_2.12-1.10.1.jar` in `$SPARK_HOME/jars/`.                                                                  |
| hadoop-aws + aws-sdk JARs | 3.3.4 + 1.12.262 (versions hard-pinned by `hadoop-aws-3.3.4.pom`).                                                                   |
| GraphFrames JARs          | `graphframes-spark3_2.12-0.12.1.jar` + `graphframes-graphx-spark3_2.12-0.12.1.jar` (Maven Central, `io.graphframes`). datasketches not bundled — only its Spark-4.1 approx-triangle path uses it; Spark's own datasketches stays. |
| **Trino JDBC JAR**        | `trino-jdbc-474.jar` — Spark↔Trino JDBC connectivity. Driver class `io.trino.jdbc.TrinoDriver`. Must match the Trino server version. |
| Oracle Instant Client     | 21.21 + SQL\*Plus, with `LD_LIBRARY_PATH` and `ldconfig` wired up.                                                                   |
| H2O + PySparkling         | 3.46.0.6 + 3.46.0.6.post1 (pysparkling pins H2O exactly).                                                                            |
| `setuptools`              | Pinned to 59.8.0 — required by PySparkling's `_1`-version fix and cx_Oracle's `--no-build-isolation`.                                |
| Python stack              | From `requirements.${BUILD_STAGE}.txt` — see the file for exact pins.                                                                |
| JupyterLab QoL            | `black`, `isort`, `jupyterlab-git`, `jupyterlab-lsp`, `jupyterlab_code_formatter`, `python-lsp-server[all]`.                         |

Every JAR is installed into **both** `$SPARK_HOME/jars/` (used by `spark-submit`) and pyspark's
pip jars dir (used by in-notebook `SparkSession.builder.getOrCreate()`), so both code paths
see the same classpath.

A runtime init script at `/usr/local/bin/init-runtime.sh` runs before notebook startup:

- Clears the h2o cache (`~/.h2o`, `/tmp/h2o-*`) to prevent version conflicts.
- Exports `LD_LIBRARY_PATH` for Oracle Instant Client.
- Exports `ORACLE_HOME`, `SPARK_HOME`, `PATH`.
- Pins `PYSPARK_PYTHON=/usr/bin/python3.11` and `PYSPARK_DRIVER_PYTHON=/opt/conda/envs/mlrun/bin/python3.11` (absolute paths — bare `python3` propagates to executors and resolves to 3.10).

## Configuration

All version pins and Harbor coordinates live in `utils/.env.local`. The build script validates
every required variable is set before it does anything.

### Shared with the Spark executor build

| Variable                                                                         | Drives                                                                                                                                                       |
| -------------------------------------------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------ |
| `BUILD_STAGE`                                                                    | Picks `requirements.${BUILD_STAGE}.txt`. **The sync key** — flipping this to `full` and rebuilding both images keeps driver/executor surface area identical. |
| `SPARK_VERSION` / `PYSPARK_VERSION`                                              | Spark tarball + pyspark pip pkg. Must match exactly.                                                                                                         |
| `HADOOP_VERSION`                                                                 | Picks the `spark-${SPARK_VERSION}-bin-hadoop${HADOOP_VERSION}.tgz` flavour.                                                                                  |
| `ICEBERG_VERSION` / `ICEBERG_SPARK_COMPAT` / `ICEBERG_SCALA_VERSION`             | Iceberg JAR coordinates.                                                                                                                                     |
| `HADOOP_AWS_VERSION` / `AWS_SDK_BUNDLE_VERSION`                                  | S3 connectivity JARs — both pinned by `hadoop-aws`'s POM.                                                                                                    |
| `GRAPHFRAMES_VERSION` / `GRAPHFRAMES_SPARK_COMPAT` / `GRAPHFRAMES_SCALA_VERSION` | GraphFrames JAR coordinates.                                                                                                                                 |
| **`TRINO_JDBC_VERSION`**                                                         | Trino JDBC driver JAR. Pin to the Trino server version (driver and server should match).                                                                     |
| `H2O_VERSION` / `H2O_PYSPARKLING_VERSION` / `H2O_PYSPARKLING_SPARK_COMPAT`       | H2O + Sparkling Water pip pkgs.                                                                                                                              |
| `SETUPTOOLS_VERSION`                                                             | Pinned setuptools needed by pysparkling + cx_Oracle.                                                                                                         |
| `TARGET_PLATFORM`                                                                | `linux/amd64` to match the Kubernetes cluster.                                                                                                               |

### Jupyter-only

| Variable                | Effect                                                           |
| ----------------------- | ---------------------------------------------------------------- |
| `HARBOR_URL`            | Harbor registry hostname.                                        |
| `HARBOR_PROJECT`        | Harbor project (`mlops`).                                        |
| `HARBOR_USER`           | Service account username.                                        |
| `HARBOR_ADMIN_PASSWORD` | Service account password.                                        |
| `JUPYTER_VERSION`       | Base Jupyter image tag (`1.9.1`).                                |
| `IMAGE_NAME`            | Repo name in Harbor (`jupyter`).                                 |
| `TAG_PREFIX`            | Tag prefix (`cv` → `cv-${BUILD_STAGE}-${ts}`).                   |
| `DOCKERFILE_NAME`       | `Dockerfile.jupyter`.                                            |
| `JAVA_VERSION`          | `17` — drives `openjdk-${JAVA_VERSION}-jdk-headless` install.    |
| `ORACLE_CLIENT_VERSION` | `21_21` — format `MAJOR_MINOR`.                                  |
| `PULL_BASE_IMAGE`       | `true` to pull the base from Harbor; `false` to use local cache. |

### Per-run overrides (env vars at invocation, not in `.env.local`)

| Variable           | Effect                                                                                    |
| ------------------ | ----------------------------------------------------------------------------------------- |
| `CUSTOM_TAG`       | Overrides the default `${TAG_PREFIX}-${BUILD_STAGE}-${ts}` tag.                           |
| `LOCAL_BUILD_ONLY` | `true` skips the push; does **not** run the smoke test or save a tag. Prefer `--dry-run`. |

## Extending

### Add a python pip package

1. Pick the right stage. Keep `minimal` lean.
2. Add the pinned version to `requirements.<stage>.txt`.
3. **Mirror the pin on the Spark executor side** — driver and executor must share pins for any lib that crosses the network in a UDF, broadcast, or PySparkling task. Edit `utils/spark-executor-build/requirements.<stage>.txt`.
4. (Optional) Add an entry to `verify_packages.py` — `CRITICAL` if the build should hard-fail without it, else `OPTIONAL`.
5. Rebuild both images (`--dry-run` first, then `--promote`).

### Bump a JAR version (Iceberg / hadoop-aws / aws-sdk-bundle / GraphFrames / Trino JDBC)

1. Update the matching `*_VERSION` in `utils/.env.local`.
2. Check compatibility — see the inline notes above each `--build-arg` in `Dockerfile.jupyter` (e.g. `HADOOP_AWS_VERSION` must match Spark's bundled Hadoop; `AWS_SDK_BUNDLE_VERSION` is hard-pinned by `hadoop-aws-${HADOOP_AWS_VERSION}.pom`; `TRINO_JDBC_VERSION` should match the Trino server).
3. Rebuild driver and executor together.

### Bump a system-linked python pkg (pyspark / h2o / h2o-pysparkling / setuptools)

These are NOT in `requirements.*.txt` — they're injected via `--build-arg` from `utils/.env.local`. Update the env var, rebuild both images.

### Bump the base Jupyter image

1. Pull/mirror the new base into Harbor.
2. Update `JUPYTER_VERSION` in `utils/.env.local`.
3. Run a `--dry-run` first — the new base may shift python ABI, conda env paths, or h2o cache locations.

## Verification (runs in-build, before push)

| Check                                         | Effect                                         |
| --------------------------------------------- | ---------------------------------------------- |
| `verify_packages.py` CRITICAL imports         | Hard fail — image is not pushed.               |
| `verify_packages.py` OPTIONAL imports         | Soft warn — build continues.                   |
| JARs present in `$SPARK_HOME/jars/`           | Hard fail.                                     |
| JARs mirrored into pyspark's pip jars dir     | Hard fail (5 patterns checked).                |
| `java -version`, `spark-submit --version`     | Hard fail (same `&&` chain as the JAR checks). |
| `sqlplus -V`                                  | Soft warn — SQL\*Plus is optional.             |
| **Runtime smoke test** (post-build container) | Hard fail — push gated off.                    |

## Troubleshooting

### `mlrun 1.9.1 requires setuptools>=75.2, but you have setuptools 59.8.0`

Expected. The H2O PySparkling pin forces `setuptools==59.8.0` (also required by `cx_Oracle --no-build-isolation`). This is a pip resolver **advisory**, not a failure — the build continues.

### `Class.forName` fails in the smoke test for a JAR

The JAR exists on disk (system-component check passed) but the JVM can't load the class. Usually means:

- Wrong artifact (e.g. `hadoop-aws` versus `hadoop-client-api`).
- Version mismatch (e.g. Trino JDBC built against a newer Java than `JAVA_VERSION`).
- Corrupt download (rare — `wget --tries=3` would normally fail the build step instead).

Re-run with `--dry-run` and inspect the build log for the original download line.

### Smoke test container fails to start

```
docker: Error response from daemon: ... OCI runtime ...
```

Most likely the image was tagged but the entrypoint/CMD chain is broken. Drop into the image manually:

```bash
docker run --rm -it --entrypoint bash "$(cat utils/jupyter-custom-build/.last-build-tag)"
```

### Oracle Instant Client download fails

`wget` from `download.oracle.com` occasionally rate-limits or 403s. The Dockerfile hard-fails on the Basic client and soft-warns on SQL\*Plus. Retry the build; if it persists, download the zip manually and `COPY` it in instead of `wget`ing (see the inline comment in `Dockerfile.jupyter` around the Oracle block).

### Harbor push fails after a successful dry-run

`--promote` re-logs in to Harbor before pushing. If it still fails:

```bash
docker login "$HARBOR_URL" -u "$HARBOR_USER"   # interactive — confirm creds
```

Confirm the project exists and the user has push rights.

### Build host runs out of disk

Each build leaves cached layers + a per-run log. Clean stale logs and prune docker:

```bash
rm utils/jupyter-custom-build/build-*.log
docker image prune -f
```

## Using the image

### As an Airflow / KubernetesPodOperator notebook runner

```python
from airflow.providers.cncf.kubernetes.operators.pod import KubernetesPodOperator

KubernetesPodOperator(
    task_id="run_notebook",
    name="jupyter-mlops-task",
    namespace="airflow",
    image="vtzkwl-bigdata-harbor01.vodacomtz.corp/mlops/jupyter:cv-standard-20260527-145838",
    cmds=["papermill"],
    arguments=["/path/to/input.ipynb", "/path/to/output.ipynb"],
    get_logs=True,
)
```

### As a Spark driver reading from Trino over JDBC

```python
from pyspark.sql import SparkSession

spark = SparkSession.builder.getOrCreate()
df = spark.read.jdbc(
    url="jdbc:trino://<coordinator>:443/<catalog>",
    table="<schema>.<table>",
    properties={
        "driver": "io.trino.jdbc.TrinoDriver",
        "user":   "<user>",
        "SSL":    "true",
    },
)
```

The matching Trino JDBC JAR is also present on the executor image, so JDBC partition reads work in distributed jobs.
