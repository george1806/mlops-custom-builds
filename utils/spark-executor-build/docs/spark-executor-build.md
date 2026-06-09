# Spark Executor Image — Build Pipeline

> See also `packaged-versions.md` for the packaged libraries + pinned versions (last build reference).

Custom Apache Spark image used as the **executor** in our offline MLOps cluster. Version-locked to the custom Jupyter driver (`utils/jupyter-custom-build`) on every dimension that matters at runtime: Spark binary, PySpark pip package, JAR set (Iceberg, hadoop-aws, aws-java-sdk-bundle, GraphFrames, Trino JDBC), H2O / PySparkling, and the python data-stack (numpy / pandas / sklearn / mlflow / etc.).

## What it produces

| Output  | Tag                                                                                                       |
| ------- | --------------------------------------------------------------------------------------------------------- |
| Image   | `${HARBOR_URL}/${HARBOR_PROJECT}/${SPARK_IMAGE_NAME}:${SPARK_VERSION}-${BUILD_STAGE}`                     |
| Example | `vtzkwl-bigdata-harbor01.vodacomtz.corp/mlops/spark-executor-v1.1:3.5.8-standard`                         |

Tag is **fixed** — no timestamp suffix. Each rebuild rotates the underlying digest under the same tag, so downstream `spark.kubernetes.container.image` configs never need updating.

## Files

| File                            | Purpose                                                                    |
| ------------------------------- | -------------------------------------------------------------------------- |
| `Dockerfile.spark-executor`     | Build recipe — installs python3.11 + 5 JARs + python stack on top of the apache/spark base. |
| `build-spark-executor-image.sh` | Orchestrator — loads env, validates, pulls base, builds, smoke-tests, pushes. |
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
| `TRINO_JDBC_VERSION`                                                             | Trino JDBC driver JAR. Pin to the Trino server version (driver and server should match). Driver class: `io.trino.jdbc.TrinoDriver`.                                              |
| `H2O_VERSION` / `H2O_PYSPARKLING_VERSION` / `H2O_PYSPARKLING_SPARK_COMPAT`       | H2O + Sparkling Water pip pkgs.                                                                                                                                                  |
| `SETUPTOOLS_VERSION`                                                             | Pinned setuptools needed by pysparkling + cx_Oracle.                                                                                                                             |
| `TARGET_PLATFORM`                                                                | `linux/amd64` to match the Kubernetes cluster.                                                                                                                                   |

### Spark-only (added in `utils/.env.local` under the `Spark Executor Image Build` section)

| Variable                | Default                                                        |
| ----------------------- | -------------------------------------------------------------- |
| `SPARK_IMAGE_NAME`      | `spark-executor-v1.1` — Harbor repo name.                      |
| `SPARK_DOCKERFILE_NAME` | `Dockerfile.spark-executor`                                    |
| `SPARK_BASE_IMAGE_NAME` | `spark-base` — name of the mirrored apache/spark in Harbor.    |
| `SPARK_BASE_IMAGE_TAG`  | `3.5.8-scala2.12-java17-python3-ubuntu` — fully-qualified tag. |

### Per-run overrides (env vars, not in `.env.local`)

| Variable                              | Effect                                                                                |
| ------------------------------------- | ------------------------------------------------------------------------------------- |
| `SPARK_CUSTOM_TAG`                    | Overrides the default `${SPARK_VERSION}-${BUILD_STAGE}` tag.                          |
| `LOCAL_BUILD_ONLY=true`               | Skips the push; does **not** run the smoke test or save a tag. Prefer `--dry-run`.    |
| `BUILD_STAGE=minimal\|standard\|full` | Per-run override; persists in `.env.local` if you set it there.                       |

## Execution

### One-time bootstrap

```bash
# 1. Mirror the apache/spark base into Harbor (creates mlops/spark-base:<tag>).
cp utils/pullAndPush/.env.local.template utils/pullAndPush/.env.local
# Edit utils/pullAndPush/.env.local — set HARBOR_B_HOST/USER/PASS
./utils/pullAndPush/pull-public-and-push.sh
```

### Routine rebuild (build + smoke-test + push)

```bash
./utils/spark-executor-build/build-spark-executor-image.sh
```

The script handles env loading, validation, Harbor login, base-image pull, build, runtime
smoke test, and push. Each run produces a build log at `utils/spark-executor-build/build-<timestamp>.log`.

### Dry-run (build + smoke-test, **no push**)

```bash
./utils/spark-executor-build/build-spark-executor-image.sh --dry-run
```

Saves the built tag to `.last-build-tag` so you can promote it later without rebuilding.

### Promote (push the last dry-run tag, no rebuild)

```bash
./utils/spark-executor-build/build-spark-executor-image.sh --promote
```

Reads `.last-build-tag`, re-logs in to Harbor, runs `docker push` against that exact tag.
Errors out if `--dry-run` hasn't been run yet or the image is no longer local.

### Other flags

| Flag             | Effect                                                                                                |
| ---------------- | ----------------------------------------------------------------------------------------------------- |
| `--skip-smoke`   | Skip the runtime smoke test. Use only if you've already validated the image another way.              |
| `-h`, `--help`   | Usage.                                                                                                |

### Legacy env var (still honoured)

```bash
LOCAL_BUILD_ONLY=true ./utils/spark-executor-build/build-spark-executor-image.sh
```

Skips the push but does **not** run the smoke test and does **not** save a tag. Prefer `--dry-run`.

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

### Bump a JAR version (Iceberg / hadoop-aws / aws-java-sdk-bundle / GraphFrames / Trino JDBC)

1. Update the matching `*_VERSION` in `utils/.env.local`.
2. Verify version compatibility — see the inline notes above each `--build-arg` in `utils/jupyter-custom-build/Dockerfile.jupyter`. The constraints are the same on both images. For Trino JDBC, the driver version should match the Trino server release.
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

### Python ABI alignment (already done)

The executor Dockerfile installs **python3.11 alongside** the base image's python3.10 via
the `deadsnakes` PPA, then pins `PYSPARK_PYTHON=/usr/bin/python3.11` and
`PYSPARK_DRIVER_PYTHON=/usr/bin/python3.11`. This matches the Jupyter driver's 3.11,
eliminating the cloudpickle / pickle ABI drift risk.

Notes for future bumps:

- Do **not** repoint `/usr/bin/python3` — it breaks Ubuntu's apt / cloud-init helpers. Both pythons coexist.
- The pip install in the Dockerfile uses `--ignore-installed` on the requirements lines (works around apt-managed packages without RECORD metadata) but **not** on `setuptools` (must downgrade cleanly to avoid mixed-version setuptools breaking the pyspark sdist build).
- If you ever need to move off `python3.11`: update the deadsnakes install block, all four `pip` invocations, both `PYSPARK_*_PYTHON` env vars, and the smoke test's `--entrypoint python3.11`.
- Air-gapped constraint: the deadsnakes PPA must be reachable from the build host (it is — build host has internet egress). Runtime cluster never touches it.

## Verification

In-build (during `docker build`):

| Check                                                | Effect                            |
| ---------------------------------------------------- | --------------------------------- |
| `verify_packages.py` CRITICAL imports                | Hard fail — image is not pushed.  |
| `verify_packages.py` OPTIONAL imports                | Soft warn — build continues.      |
| JARs present in `$SPARK_HOME/jars/` (5 patterns)     | Hard fail.                        |
| JARs mirrored into pyspark's pip jars dir (5 patterns) | Hard fail.                      |
| `java -version`, `spark-submit --version`            | Hard fail (same `&&` chain as the JAR checks). |

Post-build (runs in a fresh container off the just-built image, gates the push):

| Check                                                                      | Effect                                  |
| -------------------------------------------------------------------------- | --------------------------------------- |
| `SparkSession.builder.master("local[1]").getOrCreate()` boots a real JVM   | Hard fail — push gated off.             |
| `jvm.java.lang.Class.forName(...)` for every JAR's marker class            | Hard fail — proves classpath loadability, not just file presence. |
| `import h2o`                                                               | Hard fail.                              |

JAR marker classes verified by the smoke test:

| JAR                  | Class                                       |
| -------------------- | ------------------------------------------- |
| Iceberg              | `org.apache.iceberg.spark.SparkCatalog`     |
| hadoop-aws           | `org.apache.hadoop.fs.s3a.S3AFileSystem`    |
| aws-java-sdk-bundle  | `com.amazonaws.services.s3.AmazonS3`        |
| GraphFrames          | `org.graphframes.GraphFrame`                |
| Trino JDBC           | `io.trino.jdbc.TrinoDriver`                 |

Typical smoke test wall-clock: ~60–75 s. Bypass with `--skip-smoke` (not recommended).

## Known limitations

| Item                                            | Status                                                                                          | Action                                                                                                                                            |
| ----------------------------------------------- | ----------------------------------------------------------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------- |
| Python ABI alignment driver ↔ executor          | **Resolved** — executor installs python3.11 via deadsnakes; `PYSPARK_PYTHON=/usr/bin/python3.11`. | No action. If you ever drop the deadsnakes step, the cloudpickle drift risk returns.                                                              |
| `BUILD_STAGE=full` not yet tested               | Untested                                                                                        | First `full` run will likely surface fictional version pins copied from jupyter (e.g. `torch==2.11.0`). Adjust pins to latest real PyPI versions. |
| Runtime cluster is air-gapped                   | Constraint                                                                                      | All container images / wheels / JARs must be mirrored to internal Harbor & PyPI before runtime use.                                               |
| Build-host needs internet                       | Required                                                                                        | Maven Central + PyPI + Docker Hub + deadsnakes PPA during build.                                                                                  |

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

These previously indicated the driver-3.11 ↔ executor-3.10 ABI drift. That's resolved — both
sides now run python3.11. If you see these again, first confirm `PYSPARK_PYTHON` on the
executor still resolves to `/usr/bin/python3.11`:

```bash
docker run --rm "$(cat utils/spark-executor-build/.last-build-tag)" \
    bash -c 'echo $PYSPARK_PYTHON && python3.11 --version'
```

If that's intact, look elsewhere (e.g. mismatched cloudpickle versions, a UDF using cpython internals).

### Smoke test fails with `Class.forName` for a JAR

The JAR exists on disk (in-build system check passed) but the JVM can't load the class. Usually:

- Wrong artifact downloaded (HTML error page from Maven Central — rare, `wget --tries=3` normally catches it).
- Version mismatch (e.g. Trino JDBC built against a newer Java than `JAVA_VERSION` in the base).

Inspect the in-build wget line for that JAR in the build log; re-run with `--dry-run` to reproduce.

### Build host runs out of disk

Each build leaves cached layers in the docker image store, plus a build log per run in this directory. Clean stale logs and prune docker:

```bash
rm utils/spark-executor-build/build-*.log
docker image prune -f
```
