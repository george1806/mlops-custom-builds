# Spark Executor Image — Build Pipeline

Custom Apache Spark image used as the **executor** in our offline MLOps cluster. Version-locked to the custom Jupyter driver (`utils/jupyter-custom-build`) on every dimension that matters at runtime: Spark binary, PySpark pip package, JAR set (Iceberg, hadoop-aws, aws-java-sdk-bundle, GraphFrames), H2O / PySparkling, and the python data-stack (numpy / pandas / sklearn / mlflow / etc.).

## What it produces

| Output  | Tag                                                                                           |
| ------- | --------------------------------------------------------------------------------------------- |
| Image   | `vtzkwl-bigdata-harbor01.vodacomtz.corp/mlops/spark-executor:${SPARK_VERSION}-${BUILD_STAGE}` |
| Example | `mlops/spark-executor:3.5.8-standard`                                                         |

Tag is **fixed** — no timestamp suffix. Each rebuild rotates the underlying digest under the same tag, so downstream `spark.kubernetes.container.image` configs never need updating.

## Files

| File                            | Purpose                                                                    |
| ------------------------------- | -------------------------------------------------------------------------- |
| `Dockerfile.spark-executor`     | Build recipe — adds 4 JARs + python stack on top of the apache/spark base. |
| `build-spark-executor-image.sh` | Orchestrator — loads env, validates, pulls base, builds, pushes.           |
| `requirements.minimal.txt`      | Conservative core data stack.                                              |
| `requirements.standard.txt`     | Default — adds gradient boosting + mlflow + graph ML.                      |
| `requirements.full.txt`         | Full ML/DL stack — TensorFlow + PyTorch + Prophet + featuretools.          |
| `verify_packages.py`            | In-build python import check (critical hard-fail / optional soft-warn).    |

Shared with Jupyter:

| File                                        | Purpose                                                     |
| ------------------------------------------- | ----------------------------------------------------------- |
| `utils/.env.local`                          | Single source of truth for all version pins + Harbor creds. |
| `utils/pullAndPush/pull-public-and-push.sh` | Mirrors the apache/spark base from Docker Hub into Harbor.  |

## Pre-requisites

| Requirement                                               | Notes                                                                                                                           |
| --------------------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------- |
| Build host with internet egress                           | Build downloads JARs from Maven Central + wheels from PyPI. The runtime cluster is air-gapped — the image ships self-contained. |
| Docker daemon trusts the Harbor cert                      | Verified by the existing jupyter build working.                                                                                 |
| Harbor credentials in `utils/.env.local`                  | `HARBOR_URL`, `HARBOR_USER`, `HARBOR_ADMIN_PASSWORD`, `HARBOR_PROJECT`.                                                         |
| Pull-puller credentials in `utils/pullAndPush/.env.local` | `HARBOR_B_HOST/USER/PASS` (target Harbor).                                                                                      |
| Spark base image present in Harbor                        | Run `pull-public-and-push.sh` once before the first build.                                                                      |

## Configuration

### Shared with Jupyter (do not duplicate or shadow)

Read by **both** builds from `utils/.env.local`:

| Variable                                                                         | Drives                                                                                                                                                                           |
| -------------------------------------------------------------------------------- | -------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `BUILD_STAGE`                                                                    | Picks `requirements.${BUILD_STAGE}.txt` from this directory. **The sync key** — flipping this to `full` and rebuilding both images keeps driver/executor surface area identical. |
| `SPARK_VERSION` / `PYSPARK_VERSION`                                              | Spark binary on base + pyspark pip pkg. Must match exactly.                                                                                                                      |
| `ICEBERG_VERSION` / `ICEBERG_SPARK_COMPAT` / `ICEBERG_SCALA_VERSION`             | Iceberg JAR.                                                                                                                                                                     |
| `HADOOP_AWS_VERSION` / `AWS_SDK_BUNDLE_VERSION`                                  | S3 connectivity JARs. Both must match Spark's bundled Hadoop.                                                                                                                    |
| `GRAPHFRAMES_VERSION` / `GRAPHFRAMES_SPARK_COMPAT` / `GRAPHFRAMES_SCALA_VERSION` | GraphFrames JAR.                                                                                                                                                                 |
| `H2O_VERSION` / `H2O_PYSPARKLING_VERSION` / `H2O_PYSPARKLING_SPARK_COMPAT`       | H2O + Sparkling Water pip pkgs.                                                                                                                                                  |
| `SETUPTOOLS_VERSION`                                                             | Pinned setuptools needed by pysparkling + cx_Oracle.                                                                                                                             |
| `TARGET_PLATFORM`                                                                | `linux/amd64` to match the Kubernetes cluster.                                                                                                                                   |

### Spark-only (added in `utils/.env.local` under the `Spark Executor Image Build` section)

| Variable                | Default                                                        |
| ----------------------- | -------------------------------------------------------------- |
| `SPARK_IMAGE_NAME`      | `spark-executor` — Harbor repo name.                           |
| `SPARK_DOCKERFILE_NAME` | `Dockerfile.spark-executor`                                    |
| `SPARK_BASE_IMAGE_NAME` | `spark-base` — name of the mirrored apache/spark in Harbor.    |
| `SPARK_BASE_IMAGE_TAG`  | `3.5.8-scala2.12-java17-python3-ubuntu` — fully-qualified tag. |

### Per-run overrides (env vars, not in `.env.local`)

| Variable                              | Effect                                                          |
| ------------------------------------- | --------------------------------------------------------------- |
| `SPARK_CUSTOM_TAG`                    | Overrides the default `${SPARK_VERSION}-${BUILD_STAGE}` tag.    |
| `LOCAL_BUILD_ONLY=true`               | Builds locally but skips the push to Harbor.                    |
| `BUILD_STAGE=minimal\|standard\|full` | Per-run override; persists in `.env.local` if you set it there. |

## Execution

### One-time bootstrap

```bash
# 1. Mirror the apache/spark base into Harbor (creates mlops/spark-base:<tag>).
cp utils/pullAndPush/.env.local.template utils/pullAndPush/.env.local
# Edit utils/pullAndPush/.env.local — set HARBOR_B_HOST/USER/PASS
./utils/pullAndPush/pull-public-and-push.sh
```

### Routine rebuild

```bash
./utils/spark-executor-build/build-spark-executor-image.sh
```

That's it. The script handles env loading, validation, Harbor login, base-image pull, build, and push. Each run produces a build log at `utils/spark-executor-build/build-<timestamp>.log`.

### Local-only build (skip push)

```bash
LOCAL_BUILD_ONLY=true ./utils/spark-executor-build/build-spark-executor-image.sh
```

### One-off custom tag

```bash
SPARK_CUSTOM_TAG=experimental-hotfix ./utils/spark-executor-build/build-spark-executor-image.sh
```

### Switch stage

```bash
BUILD_STAGE=full ./utils/spark-executor-build/build-spark-executor-image.sh
```

## Extending

### Add a python pip package

1. Decide which stage(s) it belongs to. Keep `minimal` lean.
2. Add the pinned version to the matching `requirements.<stage>.txt`.
3. **Mirror the version on the Jupyter side** — driver and executor must share pins for any lib that crosses the network in a UDF, broadcast, or PySparkling task. Edit `utils/jupyter-custom-build/requirements.<stage>.txt` to match.
4. (Optional) Add an entry to `verify_packages.py` — under `CRITICAL` if the build should hard-fail when it's missing, else `OPTIONAL`.
5. Rebuild executor (and Jupyter, to keep them in sync).

### Bump a JAR version (Iceberg / hadoop-aws / aws-java-sdk-bundle / GraphFrames)

1. Update the matching `*_VERSION` in `utils/.env.local`.
2. Verify version compatibility — see the inline notes above each `--build-arg` in `utils/jupyter-custom-build/Dockerfile.jupyter`. The constraints are the same on both images.
3. Rebuild Jupyter and Spark together.

### Bump a system-linked python pkg (pyspark / h2o / h2o-pysparkling / setuptools)

These are NOT in `requirements.*.txt` — they're injected via `--build-arg` from `utils/.env.local`. Update the env var, rebuild both.

### Add a new `BUILD_STAGE`

1. Create `requirements.<new_stage>.txt` in **both** `utils/spark-executor-build/` and `utils/jupyter-custom-build/`.
2. Add the new stage name to `AVAILABLE_BUILD_STAGES` in `utils/.env.local` (informational, used in error messages).
3. Set `BUILD_STAGE=<new_stage>` and rebuild.

### Bump the apache/spark base image

1. Choose the new tag from <https://hub.docker.com/r/apache/spark/tags>. Match the Java version used in Jupyter (`JAVA_VERSION` in `utils/.env.local`) and the Scala version pinned for Iceberg / GraphFrames.
2. Update `utils/pullAndPush/public-images.list` with the new source/dest mapping.
3. Run `./utils/pullAndPush/pull-public-and-push.sh` to mirror the new tag into Harbor.
4. Update `SPARK_BASE_IMAGE_TAG` in `utils/.env.local`.
5. Rebuild executor.

### Switch the base entirely (e.g. align Python with Jupyter — option 2)

This is the escalation path if cloudpickle / pickle errors surface at runtime. Outline:

1. Mirror a base image that ships Python 3.11 (e.g. install python3.11 over apache/spark base, or move to a non-apache base and install Spark manually).
2. Update `Dockerfile.spark-executor` to set `ENV PYSPARK_PYTHON=/usr/bin/python3.11` and re-pip against `python3.11`.
3. Verify the air-gapped constraint — any APT repo or pip index used must be available on internal mirrors.

## Verification (runs in-build before push)

| Check                                     | Effect                           |
| ----------------------------------------- | -------------------------------- |
| `verify_packages.py` CRITICAL imports     | Hard fail — image is not pushed. |
| `verify_packages.py` OPTIONAL imports     | Soft warn — build continues.     |
| JARs present in `$SPARK_HOME/jars/`       | Hard fail.                       |
| JARs mirrored into pyspark's pip jars dir | Hard fail.                       |
| `java -version`, `spark-submit --version` | Smoke check.                     |

## Known limitations

| Item                                            | Status                                                         | Action                                                                                                                                            |
| ----------------------------------------------- | -------------------------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------- |
| Python ABI drift driver↔executor (3.11 vs 3.10) | Accepted — see memory `project_spark_executor_python_drift.md` | Watch for cloudpickle errors; escalate to base-image change if seen.                                                                              |
| `BUILD_STAGE=full` not yet tested               | Untested                                                       | First `full` run will likely surface fictional version pins copied from jupyter (e.g. `torch==2.11.0`). Adjust pins to latest real PyPI versions. |
| Runtime cluster is air-gapped                   | Constraint                                                     | All container images / wheels / JARs must be mirrored to internal Harbor & PyPI before runtime use.                                               |
| Build-host needs internet                       | Required                                                       | Maven Central + PyPI + Docker Hub during build.                                                                                                   |

## Troubleshooting

### BuildKit TLS error fetching base from Harbor

```
ERROR: failed to authorize: ... tls: failed to verify certificate:
x509: "vtzkwl-bigdata-harbor01.vodacomtz.corp" certificate is not standards compliant
```

BuildKit's auth path is stricter than the docker daemon's. The build script already handles this by always running `docker pull` (daemon path, which trusts the cert) before invoking `docker build`. If the error returns: confirm `pull_base_image` actually ran (visible in the step log) before the build step.

### `pip` cannot find a pinned package version

```
ERROR: Could not find a version that satisfies the requirement <pkg>==<ver>
```

The pin doesn't exist on PyPI for the python ABI of the base image (`cp310`). Look at the `from versions:` list in the error and pick the latest real version. Update the matching `requirements.<stage>.txt`. Mirror the change on the Jupyter side if the lib is shared.

### `cloudpickle` / `pickle` errors at runtime on executor

```
SystemError: code object passed to ... has invalid opcode
pickle.UnpicklingError: ...
```

Most likely the Python ABI drift biting (driver 3.11 → executor 3.10). Document the failing UDF / job, then escalate to the option-2 plan in `project_spark_executor_python_drift.md`.

### Build host runs out of disk

Each build leaves cached layers in the docker image store, plus a build log per run in this directory. Clean stale logs and prune docker:

```bash
rm utils/spark-executor-build/build-*.log
docker image prune -f
```
