# remote-checks

Post-build validation for the MLOps images (jupyter / spark-executor / airflow-v0).
Confirm what an image **actually** ships — in Harbor or locally — without redeploying.

## `verify-image.sh`

Function-based checker. Auto-detects the in-image python interpreter and the pyspark
jars dir, so the same command works for all three images.

```bash
./verify-image.sh <image-ref> [check ...]
```

`check` (run one, several, or all — default `all`):

| Check | What it does |
| --- | --- |
| `harbor` | Confirms the tag + digest exist in Harbor (API). Warns & skips if Harbor is unreachable (off-VPN). |
| `libs`   | Full `pip list` — every packaged python lib + version. |
| `jars`   | Connector JARs (Iceberg, hadoop-aws, aws-sdk, GraphFrames, Trino) present + versions on **both** classpaths (`$SPARK_HOME/jars` and pyspark pip jars); flags duplicate-version JARs. |
| `load`   | Real runtime test — boots a `SparkSession`, `Class.forName`s each JAR's marker class, imports the core libs. |

Options: `-p/--python <bin>` (override interpreter), `--platform <p>` (default `linux/amd64`),
`--no-pull` (use the local cache), `-h/--help`.

Exit code is non-zero if any selected check fails.

### Examples

```bash
IMG=vtzkwl-bigdata-harbor01.vodacomtz.corp/mlops/spark-executor-v1.2:3.5.8-standard

./verify-image.sh "$IMG"                 # all checks (pulls from Harbor first)
./verify-image.sh --no-pull "$IMG" jars load   # local image, just jars + runtime load
./verify-image.sh "$IMG" load            # one check
```

### Notes

- Harbor creds are read from `utils/.env.local` (for the `harbor` check).
- Harbor's cert is self-signed and images are `linux/amd64` — the script handles both
  (`curl -k`, `docker --platform linux/amd64`).
- The `harbor` check needs the corp network/VPN; the rest run fully offline against the
  local image.
