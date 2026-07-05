#!/usr/bin/env bash
# =============================================================================
# verify-image.sh
# Validate a built MLOps image (jupyter / spark-executor / airflow) against what
# was actually packaged — Harbor presence, python libs, connector JARs, and a
# real runtime load test. Works on any of the three images (auto-detects the
# python interpreter and the pyspark jars dir inside the container).
#
# Usage:
#   ./verify-image.sh <image-ref> [check ...]
#
#   check: harbor | libs | jars | load | all   (default: all)
#          run one, several, or all.
#
# Options:
#   -p, --python <bin>   python binary inside the image (default: auto-detect)
#       --platform <p>   docker platform (default: linux/amd64)
#       --no-pull        skip 'docker pull' (use the locally cached image)
#   -h, --help           show this help
#
# Examples:
#   ./verify-image.sh vtzkwl-…/mlops/spark-executor-v1.2:3.5.8-standard
#   ./verify-image.sh vtzkwl-…/mlops/jupyter:cv-standard-20260626-114305 jars load
#   ./verify-image.sh --no-pull vtzkwl-…/mlops/airflow:3.0.2-oauth-v0-standard-… libs
# =============================================================================
set -uo pipefail

# ── colour + logging helpers ────────────────────────────────────────────────
RED='\033[0;31m'; GREEN='\033[0;32m'; YELLOW='\033[1;33m'; CYAN='\033[0;36m'; BOLD='\033[1m'; RESET='\033[0m'
info()    { echo -e "${CYAN}[INFO]${RESET}  $*"; }
ok()      { echo -e "${GREEN}[OK]${RESET}    $*"; }
warn()    { echo -e "${YELLOW}[WARN]${RESET}  $*"; }
err()     { echo -e "${RED}[FAIL]${RESET}  $*" >&2; }
die()     { err "$*"; exit 1; }
hr()      { echo -e "${BOLD}── $* ───────────────────────────────────────${RESET}"; }

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# ── defaults ────────────────────────────────────────────────────────────────
IMG=""
PYBIN=""
PLATFORM="linux/amd64"
PULL=true
declare -a CHECKS=()
FAILED=0

# Connector JARs we expect, with the marker class proving each loads on the JVM.
# Format per line: "<jar-glob>|<marker-class>"
CONNECTORS='iceberg-spark-runtime-*.jar|org.apache.iceberg.spark.SparkCatalog
hadoop-aws-*.jar|org.apache.hadoop.fs.s3a.S3AFileSystem
aws-java-sdk-bundle-*.jar|com.amazonaws.services.s3.AmazonS3
graphframes-spark*.jar|org.graphframes.GraphFrame
trino-jdbc-*.jar|io.trino.jdbc.TrinoDriver'

# Core python libs imported in the load test — present across all three images.
# (Stage-specific libs like xgboost/mlflow/trino still show in the 'libs' check.)
KEY_LIBS='pyspark:pyspark
graphframes:graphframes-py
h2o:h2o
numpy:numpy
pandas:pandas
sklearn:scikit-learn'

# ── usage ───────────────────────────────────────────────────────────────────
usage() { sed -n '2,30p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; exit "${1:-0}"; }

# ── load Harbor creds from utils/.env.local (for the 'harbor' API check) ─────
load_env() {
    local env_file="${SCRIPT_DIR}/../.env.local"
    [[ -f "$env_file" ]] && { set -a; # shellcheck source=/dev/null
        source "$env_file"; set +a; }
}

# ── docker run wrapper: run a bash command string inside the image ───────────
run_sh() { docker run --rm --platform "$PLATFORM" --entrypoint bash "$IMG" -lc "$1"; }

# ── docker run wrapper: pipe a python script (stdin) into the image's python ─
# Forwards CLASSES/LIBS into the container when set by the caller (dynamic scope).
run_py() {
    docker run --rm -i --platform "$PLATFORM" \
        -e PYSPARK_PYTHON="$PYBIN" -e PYSPARK_DRIVER_PYTHON="$PYBIN" \
        ${CLASSES:+-e CLASSES="$CLASSES"} ${LIBS:+-e LIBS="$LIBS"} \
        --entrypoint "$PYBIN" "$IMG" -
}

# ── make sure the image is present locally (pull unless --no-pull) ───────────
ensure_image() {
    if [[ "$PULL" == true ]]; then
        info "Pulling ${BOLD}${IMG}${RESET} (${PLATFORM}) …"
        docker pull --platform "$PLATFORM" "$IMG" >/dev/null 2>&1 || die "docker pull failed for $IMG"
    fi
    docker image inspect "$IMG" >/dev/null 2>&1 || die "image not present locally: $IMG (drop --no-pull?)"
    ok "image available: $(docker image inspect "$IMG" --format '{{index .RepoDigests 0}}' 2>/dev/null || echo "$IMG")"
}

# ── find the python interpreter that owns pyspark inside the image ───────────
detect_python() {
    [[ -n "$PYBIN" ]] && { info "python (override): $PYBIN"; return; }
    PYBIN="$(run_sh 'for p in python /opt/mlops-venv/bin/python python3.11 python3; do "$p" -c "import pyspark" >/dev/null 2>&1 && { echo "$p"; break; }; done' 2>/dev/null)"
    [[ -n "$PYBIN" ]] || die "could not find a python with pyspark in the image (pass --python)"
    info "python (detected): $PYBIN"
}

# ── CHECK: tag + digest exist in Harbor (API, no container needed) ───────────
check_harbor() {
    hr "harbor"
    [[ -n "${HARBOR_URL:-}" && -n "${HARBOR_USER:-}" && -n "${HARBOR_ADMIN_PASSWORD:-}" ]] \
        || { warn "Harbor creds not in utils/.env.local — skipping API check"; return; }
    local path tag project repo repo_enc
    path="${IMG#*/}"; tag="${path##*:}"; path="${path%:*}"
    project="${path%%/*}"; repo="${path#*/}"; repo_enc="${repo//\//%2F}"
    local json rc parsed
    json="$(curl -sk --max-time 12 -u "${HARBOR_USER}:${HARBOR_ADMIN_PASSWORD}" \
        "https://${HARBOR_URL}/api/v2.0/projects/${project}/repositories/${repo_enc}/artifacts?q=tags%3D${tag}&page_size=1")"
    rc=$?
    if [[ $rc -ne 0 || -z "$json" ]]; then
        warn "Harbor unreachable (curl exit $rc) — skipping API check (on the corp network/VPN?)"; return
    fi
    # Emit a status token so we can tell 'missing tag' from an API/error payload.
    parsed="$(echo "$json" | python3 -c "
import sys,json
try: d=json.load(sys.stdin)
except Exception: print('APIERR'); sys.exit()
if isinstance(d,dict): print('APIERR'); sys.exit()
if not d: print('NOTFOUND'); sys.exit()
a=d[0]
print('digest', a['digest']); print('size', round(a['size']/1e9,2)); print('pushed', a['push_time'])
" 2>/dev/null)"
    case "$parsed" in
        ""|APIERR) warn "Harbor returned an unexpected payload — skipping API check"; return ;;
        NOTFOUND)  err "tag '${tag}' NOT found in Harbor (${project}/${repo})"; FAILED=1; return ;;
    esac
    while read -r k v; do
        case "$k" in
            digest) ok   "Harbor digest: $v" ;;
            size)   info "Harbor size : ${v} GB" ;;
            pushed) info "pushed      : ${v}" ;;
        esac
    done <<< "$parsed"
    ok "tag '${tag}' present in Harbor"
}

# ── CHECK: every packaged python lib + version (full pip list) ───────────────
check_libs() {
    hr "libs (pip list)"
    run_sh "$PYBIN -m pip list 2>/dev/null" || { err "pip list failed"; FAILED=1; return; }
}

# ── CHECK: connector JARs present (+ versions) on both classpaths ─────────────
check_jars() {
    hr "jars"
    local spark_list pyspark_dir pyspark_list
    spark_list="$(run_sh 'ls -1 /opt/spark/jars/*.jar 2>/dev/null | xargs -n1 basename')"
    pyspark_dir="$(run_sh "$PYBIN -c 'import pyspark,os;print(os.path.join(os.path.dirname(pyspark.__file__),\"jars\"))'")"
    pyspark_list="$(run_sh "ls -1 '${pyspark_dir}'/*.jar 2>/dev/null | xargs -n1 basename")"

    info "total JARs in /opt/spark/jars : $(echo "$spark_list" | grep -c .)"
    info "pyspark jars dir             : ${pyspark_dir}"
    echo

    # Print the expected connector set with parsed versions, checking both dirs.
    printf "  %-34s %-12s %-7s %-7s\n" "CONNECTOR" "VERSION" "SPARK" "PYSPARK"
    while IFS='|' read -r glob _class; do
        [[ -z "$glob" ]] && continue
        local match ver in_spark in_pyspark
        match="$(echo "$spark_list" | grep -E "$(glob_to_re "$glob")" | head -1)"
        if [[ -n "$match" ]]; then
            ver="$(echo "$match" | sed -E 's/^.*-([0-9][^-]*)\.jar$/\1/')"
            in_spark="✅"
        else ver="-"; in_spark="❌"; FAILED=1; fi
        echo "$pyspark_list" | grep -qE "$(glob_to_re "$glob")" && in_pyspark="✅" || { in_pyspark="❌"; FAILED=1; }
        printf "  %-34s %-12s %-7s %-7s\n" "${glob%-*.jar}" "$ver" "$in_spark" "$in_pyspark"
    done <<< "$CONNECTORS"

    # Show the actual graphframes/datasketches jars (graphx module + Spark's datasketches).
    echo
    info "graphframes / datasketches jars in /opt/spark/jars:"
    echo "$spark_list" | grep -iE 'graphframes|datasketches' | sed 's/^/    /' || true

    # Flag any duplicate (multi-version) connector jar — a classpath hazard.
    echo
    local dups
    dups="$(echo "$spark_list" | sed -E 's/-[0-9][^-]*\.jar$//' | sort | uniq -d | grep -iE 'graphframes|datasketches|iceberg|hadoop-aws|trino|aws-java-sdk' || true)"
    if [[ -n "$dups" ]]; then warn "multiple versions of: $(echo "$dups" | tr '\n' ' ')"; else ok "no duplicate connector-jar versions"; fi
}

# ── helper: translate a shell glob to a grep -E anchor ───────────────────────
glob_to_re() { echo "^$(printf '%s' "$1" | sed 's/\./\\./g; s/\*/.*/g')$"; }

# ── CHECK: real runtime load — SparkSession + JAR classes + python imports ───
check_load() {
    hr "load (runtime)"
    local classes libs
    classes="$(echo "$CONNECTORS" | cut -d'|' -f2 | paste -sd, -)"
    libs="$(echo "$KEY_LIBS" | paste -sd, -)"
    CLASSES="$classes" LIBS="$libs" run_py <<'PY'
import os, importlib, importlib.metadata as md
rc = 0
# python libs + versions
for pair in os.environ["LIBS"].split(","):
    imp, dist = pair.split(":")
    try:
        importlib.import_module(imp)
        try: v = md.version(dist)
        except Exception: v = "?"
        print(f"  lib  OK   {imp:14} {v}")
    except Exception as e:
        print(f"  lib  FAIL {imp:14} {str(e)[:60]}"); rc = 1
# SparkSession boots a real JVM, then Class.forName each marker class
from pyspark.sql import SparkSession
s = SparkSession.builder.master("local[1]").appName("verify").getOrCreate()
s.sparkContext.setLogLevel("ERROR")
for c in os.environ["CLASSES"].split(","):
    try:
        s._jvm.java.lang.Class.forName(c); print(f"  jar  OK   {c}")
    except Exception as e:
        print(f"  jar  FAIL {c} -> {str(e)[:80]}"); rc = 1
s.stop()
raise SystemExit(rc)
PY
    if [[ $? -eq 0 ]]; then ok "runtime load test passed"; else err "runtime load test failed"; FAILED=1; fi
}

# ── dispatch one named check ─────────────────────────────────────────────────
run_check() {
    case "$1" in
        harbor) check_harbor ;;
        libs)   check_libs ;;
        jars)   check_jars ;;
        load)   check_load ;;
        *)      die "unknown check: $1 (use harbor|libs|jars|load|all)" ;;
    esac
}

# ── main ─────────────────────────────────────────────────────────────────────
main() {
    while [[ $# -gt 0 ]]; do
        case "$1" in
            -h|--help)     usage 0 ;;
            -p|--python)   PYBIN="$2"; shift 2 ;;
            --platform)    PLATFORM="$2"; shift 2 ;;
            --no-pull)     PULL=false; shift ;;
            -*)            die "unknown option: $1" ;;
            *) [[ -z "$IMG" ]] && IMG="$1" || CHECKS+=("$1"); shift ;;
        esac
    done
    [[ -n "$IMG" ]] || usage 1
    [[ ${#CHECKS[@]} -eq 0 ]] && CHECKS=(all)
    [[ " ${CHECKS[*]} " == *" all "* ]] && CHECKS=(harbor libs jars load)

    echo -e "\n${BOLD}═══ verify-image: ${IMG} ═══${RESET}"
    echo -e "${BOLD}    checks: ${CHECKS[*]}${RESET}\n"

    load_env
    # 'harbor' needs no container; everything else needs the image + a python.
    local needs_container=false
    for c in "${CHECKS[@]}"; do [[ "$c" != harbor ]] && needs_container=true; done
    if [[ "$needs_container" == true ]]; then ensure_image; detect_python; echo; fi

    for c in "${CHECKS[@]}"; do run_check "$c"; echo; done

    if [[ $FAILED -eq 0 ]]; then ok "ALL CHECKS PASSED"; else err "ONE OR MORE CHECKS FAILED"; fi
    exit $FAILED
}

main "$@"
