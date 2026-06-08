# Custom Airflow Image Builder — Keycloak OAuth + MLOps Driver Stack

Builds the custom Airflow image for our offline MLOps cluster. It extends the mirrored
Apache Airflow base with **Keycloak OAuth** authentication **and** the same Spark / data-science
driver stack carried by the custom Jupyter image. Version-locked to
`utils/jupyter-custom-build/` and `utils/spark-executor-build/` via the shared
`utils/.env.local` — Airflow, driver, and executor cannot drift on Spark, the JAR set, H2O,
or any shared python library.

## What it produces

| Output  | Tag                                                                                       |
| ------- | ----------------------------------------------------------------------------------------- |
| Image   | `${HARBOR_URL}/${HARBOR_PROJECT}/airflow:${AIRFLOW_BASE_TAG}-${AIRFLOW_TAG_PREFIX}-${BUILD_STAGE}-YYYYMMDD-HHMMSS` |
| Example | `vtzkwl-bigdata-harbor01.vodacomtz.corp/mlops/airflow:3.0.2-oauth-standard-20260531-233000` |

Tag includes a timestamp so each rebuild is uniquely addressable and the airflow base version
stays visible in the tag.

## Files

| File                       | Purpose                                                                                  |
| -------------------------- | ---------------------------------------------------------------------------------------- |
| `Dockerfile.airflow`       | Build recipe — OAuth deps, Java 17, Spark 3.5.8, 5 JARs, Oracle Instant Client, H2O, python stack. |
| `build-airflow-image.sh`   | Orchestrator — load env, validate, login, pull base, build, smoke-test, push.            |
| `webserver_config.py`      | Flask-AppBuilder OAuth config — maps Keycloak groups to Airflow roles.                    |
| `requirements.minimal.txt` | Conservative core data stack.                                                            |
| `requirements.standard.txt`| Default — adds gradient boosting + mlflow + graph ML.                                    |
| `requirements.full.txt`    | Full ML/DL stack.                                                                        |
| `verify_packages.py`       | In-build python import check (CRITICAL hard-fail / OPTIONAL soft-warn).                   |

Shared with the Jupyter / Spark builds:

| File               | Purpose                                                     |
| ------------------ | ----------------------------------------------------------- |
| `utils/.env.local` | Single source of truth for all version pins + Harbor creds. |

## Relationship to `apps/airflow/img-prep/`

This is the `utils/`-structured successor to `apps/airflow/img-prep/build-custom-image.sh`.
It preserves the OAuth behaviour (same `webserver_config.py`, now backed by the modern,
maintained **Authlib** that Flask-AppBuilder uses — the deprecated flask-oauthlib was dropped)
but adopts the Jupyter build's pipeline:
env-driven config, staged requirements, `--dry-run`/`--promote`, a per-run log, and a runtime
smoke test that gates the push. It additionally pulls in the **full Spark driver stack** so the
Airflow image carries the same packages as the Jupyter image at the same versions.

## Two interpreters: base py3.12 + a py3.11 venv

The image is built **FROM the vetted Harbor base `mlops/airflow:3.0.2`**, which is **Python 3.12**.
But PySpark 3.5.x, `setuptools==59.8.0`, and h2o-pysparkling require **Python ≤ 3.11**. So:

| Interpreter | Holds |
| --- | --- |
| Base `python` (3.12) | Airflow core + the Keycloak OAuth lib (Authlib). |
| `/opt/mlops-venv` (3.11) | The full Spark + data-science stack (pyspark, h2o, pysparkling, numpy/pandas/…). |

`python3.11` is apt-installed from Debian bookworm (the base is bookworm-based) — **not** deadsnakes
(Ubuntu-only). `PYSPARK_PYTHON` / `PYSPARK_DRIVER_PYTHON` point at the venv, so Spark jobs launched
from a DAG run on 3.11 and match the cluster. The venv also **isolates the DS stack from Airflow's
own dependencies**, so Airflow core can never be perturbed. In DAGs, call `/opt/mlops-venv/bin/python`
(or `spark-submit`) for Spark/ML work; Airflow operators run on the base 3.12.

> No new base needs mirroring — `mlops/airflow:3.0.2` is already in Harbor.

## Versions: NOT synced to Jupyter (this variant)

`requirements.*.txt` here list the **same package set** as
`utils/jupyter-custom-build/requirements.*.txt`, **unpinned**. pip resolves current compatible
versions into the venv — this variant **does not** match Jupyter's exact pins. The resulting
divergence from Jupyter's versions is catalogued in `docs/dependency-divergences.md`.
(The byte-for-byte synced sibling is `utils/airflow-custom-build-v0`.)

`pyspark` / `h2o` / `h2o-pysparkling` / `setuptools` / every JAR are injected from
`utils/.env.local` build-args (the Spark stack is internally coupled to the JARs, so it stays
pinned). A **`pip check` gate** on the venv fails the build if the stack has any internal
dependency conflict.

## Prerequisites

| Requirement                               | Notes                                                                                                                                       |
| ----------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------- |
| Build host with internet egress           | JARs from Maven Central, Spark tarball from Apache archive, Oracle client from Oracle, wheels from PyPI. The runtime cluster is air-gapped. |
| Docker daemon trusts the Harbor cert      | Verified by the existing jupyter build working.                                                                                            |
| Harbor credentials in `utils/.env.local`  | `HARBOR_URL`, `HARBOR_USER`, `HARBOR_ADMIN_PASSWORD`, `HARBOR_PROJECT`.                                                                     |
| Airflow base image present in Harbor      | `${AIRFLOW_IMAGE_NAME}:${AIRFLOW_BASE_TAG}` — mirror it with `utils/pullAndPush/` first if absent.                                          |

## Build commands

### Default — build + smoke-test + push to Harbor

```bash
./utils/airflow-custom-build/build-airflow-image.sh
```

Logs in to Harbor, optionally pulls the base, runs `docker build` (which executes
`verify_packages.py` + the system-component JAR checks), then runs the **runtime smoke test**
in a fresh container off the just-built image. Only if everything passes does it push.

### Dry-run — build + smoke-test locally, **no push**

```bash
./utils/airflow-custom-build/build-airflow-image.sh --dry-run
```

Saves the built tag to `.last-build-tag` so you can promote it later without rebuilding.

### Promote — push the last dry-run tag

```bash
./utils/airflow-custom-build/build-airflow-image.sh --promote
```

Reads `.last-build-tag`, re-logs in to Harbor, runs `docker push` against that exact tag. No rebuild.

### Other flags

| Flag           | Effect                                                                                   |
| -------------- | ---------------------------------------------------------------------------------------- |
| `--skip-smoke` | Skip the runtime smoke test. Use only if you've already validated the image another way. |
| `-h`, `--help` | Usage.                                                                                   |

### Per-run overrides (env vars at invocation)

| Variable           | Effect                                                                                     |
| ------------------ | ------------------------------------------------------------------------------------------ |
| `CUSTOM_TAG`       | Overrides the default `${AIRFLOW_BASE_TAG}-${AIRFLOW_TAG_PREFIX}-${BUILD_STAGE}-${ts}` tag. |
| `BUILD_STAGE`      | `minimal` / `standard` / `full` — picks the requirements file.                             |
| `LOCAL_BUILD_ONLY` | `true` skips the push; does **not** run the smoke test or save a tag. Prefer `--dry-run`.  |

## What the smoke test proves

Two containers run off the freshly built image:

1. On the **py3.11 venv** (`--entrypoint /opt/mlops-venv/bin/python`): starts a real
   `SparkSession.builder.master("local[1]")` (JVM boots), calls `Class.forName(...)` for every
   JAR's marker class (Iceberg, hadoop-aws, aws-sdk-bundle, GraphFrames, Trino JDBC), and imports
   `h2o` + `trino`.
2. On **Airflow's py3.12** (`--entrypoint python`): imports `authlib` + `oauthlib` and
   `FAB AUTH_OAUTH` — proves the Keycloak OAuth stack is intact for `webserver_config.py`.

Non-zero exit on either → the push is gated off, no broken image reaches Harbor.

## What's in the image

| Component                 | Version / source                                                                 |
| ------------------------- | -------------------------------------------------------------------------------- |
| Base                      | `${HARBOR_URL}/${HARBOR_PROJECT}/airflow:${AIRFLOW_BASE_TAG}` (default 3.0.2).   |
| OAuth                     | `authlib` (unpinned) — Flask-AppBuilder's `AUTH_OAUTH` backend for Keycloak OIDC. |
| `webserver_config.py`     | Keycloak OIDC → Airflow role mapping (admin/op/user/viewer).                      |
| Java                      | OpenJDK 17 JDK headless.                                                         |
| Apache Spark + PySpark    | 3.5.8 (hadoop3 bundle) + pyspark 3.5.8.                                           |
| JARs                      | Iceberg, hadoop-aws + aws-java-sdk-bundle, GraphFrames, Trino JDBC.               |
| Oracle Instant Client     | 21.21 + SQL\*Plus.                                                               |
| H2O + PySparkling         | 3.46.0.6 + 3.46.0.6.post1.                                                       |
| Python stack              | From `requirements.${BUILD_STAGE}.txt`, installed into `/opt/mlops-venv` (py3.11), unpinned. |

Every JAR is installed into **both** `$SPARK_HOME/jars/` and pyspark's pip jars dir, so both
`spark-submit` and in-process `SparkSession.builder.getOrCreate()` see the same classpath.

The Airflow base image's `ENTRYPOINT`/`CMD` are intentionally **inherited unchanged** — the
Dockerfile sets `SPARK_HOME`, `ORACLE_HOME`, `LD_LIBRARY_PATH`, and `PYSPARK_PYTHON` via `ENV`
so every Airflow process picks them up. `/usr/local/bin/init-runtime.sh` is provided for optional
manual sourcing (h2o cache clear + env exports).

## Configuration — two layered env files

The build sources two env files, in order, so the Airflow build can control its own packages
without disturbing the Jupyter/Spark version lock:

1. **`utils/.env.local`** (shared, template `utils/.env.template`) — Harbor creds + the
   version-locked system stack (Java, Spark, JARs, H2O, Oracle, setuptools) shared with the
   Jupyter driver and Spark executor.
2. **`utils/.env.airflow`** (Airflow overlay, template `utils/.env.airflow.template`) — sourced
   **after** the shared file, so it adds Airflow-only vars and **overrides** the shared file
   wherever Airflow must diverge.

```bash
cp utils/.env.airflow.template utils/.env.airflow   # first-time setup
```

Airflow-only vars (live in the overlay):

| Variable                    | Effect                                                            |
| --------------------------- | ----------------------------------------------------------------- |
| `AIRFLOW_IMAGE_NAME`        | Harbor repo name (`airflow`).                                     |
| `AIRFLOW_BASE_TAG`          | Base image tag to extend (`3.0.2`, already in Harbor; Python 3.12). |
| `AIRFLOW_TAG_PREFIX`        | Tag prefix (`oauth`).                                             |
| `AIRFLOW_DOCKERFILE_NAME`   | `Dockerfile.airflow`.                                             |

OAuth needs no version vars: `authlib` is installed unpinned in the Dockerfile and Airflow 3.0.2
already ships a current Authlib + oauthlib 3.x.

To diverge from the shared lock for the Airflow image only (e.g. a different `BUILD_STAGE`, or a
different `SETUPTOOLS_VERSION`), just set that var in `utils/.env.airflow` — it overrides the
shared value. The divergent **Python** pins (sqlalchemy, pandas, …) live in `requirements.*.txt`;
see `docs/dependency-divergences.md`.

## Using the image

After a successful build, point the Airflow Helm values at the new tag:

```yaml
# apps/airflow/values/airflow-values.yaml
images:
  airflow:
    repository: vtzkwl-bigdata-harbor01.vodacomtz.corp/mlops/airflow
    tag: "3.0.2-oauth-standard-20260531-233000"
    pullPolicy: Always
```

Then redeploy per `apps/airflow/docs/COMPLETE-DEPLOYMENT-GUIDE.md` (Phase 3).
