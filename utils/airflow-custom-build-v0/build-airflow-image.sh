#!/bin/bash
# Build a custom Airflow image (v0, Jupyter-synced): Keycloak OAuth + the Spark/data-science stack.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
UTILS_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
# Shared base env (Harbor + version lock with the Jupyter driver / Spark executor),
# then the Airflow overlay which adds Airflow-only vars and overrides the base where needed.
ENV_FILE="${UTILS_DIR}/.env.local"
AIRFLOW_ENV_FILE="${UTILS_DIR}/.env.airflow-v0"

BUILD_DATE=""
BASE_IMAGE=""
CUSTOM_IMAGE=""
REQUIREMENTS_FILE=""

# Dispatch flags (populated by parse_args)
MODE="full"
SKIP_SMOKE="false"
LAST_TAG_FILE="${SCRIPT_DIR}/.last-build-tag"

LOG_FILE="${SCRIPT_DIR}/build-$(date +%Y%m%d-%H%M%S).log"
STEP_START_TIME=""
TOTAL_START_TIME="$(date +%s)"

# Write a timestamped message to stdout and the log file.
log() {
    local msg="${*}"
    local ts="[$(date +%H:%M:%S)]"
    echo "${ts} ${msg}" | tee -a "$LOG_FILE"
}

# Print a banner marking the start of a build step.
log_step() {
    local icon="${1}"
    local name="${2}"
    local ts="$(date '+%Y-%m-%d %H:%M:%S')"
    STEP_START_TIME="$(date +%s)"
    echo "" | tee -a "$LOG_FILE"
    echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━" | tee -a "$LOG_FILE"
    echo "${icon}  STEP: ${name}" | tee -a "$LOG_FILE"
    echo "    Started: ${ts}" | tee -a "$LOG_FILE"
    echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━" | tee -a "$LOG_FILE"
}

# Print step completion with elapsed time.
log_step_done() {
    local name="${1}"
    local elapsed=$(( $(date +%s) - STEP_START_TIME ))
    echo "✅ DONE: ${name} (${elapsed}s)" | tee -a "$LOG_FILE"
    echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━" | tee -a "$LOG_FILE"
}

# Print a 'label: value' info line.
print_info() {
    local label="${1}"
    local value="${2}"
    log "  ${label}: ${value}"
}

# Print an error message and exit non-zero.
print_error() {
    local message="${1}"
    local elapsed=$(( $(date +%s) - TOTAL_START_TIME ))
    echo "" | tee -a "$LOG_FILE"
    echo "❌ ERROR: ${message}" | tee -a "$LOG_FILE" >&2
    echo "   Total elapsed: ${elapsed}s" | tee -a "$LOG_FILE"
    echo "   Log file: ${LOG_FILE}" | tee -a "$LOG_FILE"
    exit 1
}

# Source the shared utils/.env.local, then layer the Airflow overlay on top (overlay wins).
load_environment() {
    log_step "⚙️ " "LOAD ENVIRONMENT"
    log "Reading base:    ${ENV_FILE}"
    log "Reading overlay: ${AIRFLOW_ENV_FILE}"

    [[ -f "$ENV_FILE" ]] || print_error "Environment file not found: ${ENV_FILE}"
    [[ -f "$AIRFLOW_ENV_FILE" ]] || \
        print_error "Airflow overlay env not found: ${AIRFLOW_ENV_FILE} (cp ${UTILS_DIR}/.env.airflow-v0.template ${AIRFLOW_ENV_FILE})"

    set -a
    source "$ENV_FILE"
    source "$AIRFLOW_ENV_FILE"
    set +a

    log "✅ ${ENV_LOADED_MESSAGE:-Loaded environment from} ${ENV_FILE} + ${AIRFLOW_ENV_FILE}"
    log_step_done "LOAD ENVIRONMENT"
}

# Check that every variable consumed by this build is present in the env.
validate_required_vars() {
    log_step "🔍" "VALIDATE CONFIGURATION"

    local required_vars=(
        "HARBOR_URL"
        "HARBOR_PROJECT"
        "HARBOR_USER"
        "HARBOR_ADMIN_PASSWORD"
        "BUILD_STAGE"
        "JAVA_VERSION"
        "SPARK_VERSION"
        "HADOOP_VERSION"
        "PYSPARK_VERSION"
        "ICEBERG_VERSION"
        "ICEBERG_SPARK_COMPAT"
        "ICEBERG_SCALA_VERSION"
        "HADOOP_AWS_VERSION"
        "AWS_SDK_BUNDLE_VERSION"
        "GRAPHFRAMES_VERSION"
        "GRAPHFRAMES_SPARK_COMPAT"
        "GRAPHFRAMES_SCALA_VERSION"
        "TRINO_JDBC_VERSION"
        "H2O_VERSION"
        "H2O_PYSPARKLING_VERSION"
        "H2O_PYSPARKLING_SPARK_COMPAT"
        "SETUPTOOLS_VERSION"
        "ORACLE_CLIENT_VERSION"
        "TARGET_PLATFORM"
        "AIRFLOW_IMAGE_NAME"
        "AIRFLOW_BASE_TAG"
        "AIRFLOW_TAG_PREFIX"
        "AIRFLOW_DOCKERFILE_NAME"
    )

    local missing=0
    local var
    for var in "${required_vars[@]}"; do
        if [[ -z "${!var:-}" ]]; then
            log "  ❌ Missing: ${var}"
            missing=1
        else
            log "  ✅ ${var}=${!var}"
        fi
    done

    [[ "$missing" -eq 1 ]] && print_error "${MISSING_VAR_MESSAGE:-Required environment variable not set}"
    log_step_done "VALIDATE CONFIGURATION"
}

# Compute the derived globals for this build run.
set_configuration() {
    BUILD_DATE="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
    CUSTOM_TAG="${CUSTOM_TAG:-${AIRFLOW_BASE_TAG}-${AIRFLOW_TAG_PREFIX}-${BUILD_STAGE}-$(date +%Y%m%d-%H%M%S)}"
    BASE_IMAGE="${HARBOR_URL}/${HARBOR_PROJECT}/${AIRFLOW_IMAGE_NAME}:${AIRFLOW_BASE_TAG}"
    CUSTOM_IMAGE="${HARBOR_URL}/${HARBOR_PROJECT}/${AIRFLOW_IMAGE_NAME}:${CUSTOM_TAG}"
    REQUIREMENTS_FILE="${REQUIREMENTS_FILE_PREFIX}.${BUILD_STAGE}.${REQUIREMENTS_FILE_SUFFIX}"
}

# Pretty-print the resolved configuration for this run.
display_configuration() {
    log_step "📋" "BUILD CONFIGURATION"
    print_info "Base image"            "$BASE_IMAGE"
    print_info "Custom image"          "$CUSTOM_IMAGE"
    print_info "Build stage"           "$BUILD_STAGE"
    print_info "Requirements"          "$REQUIREMENTS_FILE"
    print_info "Harbor URL"            "$HARBOR_URL"
    print_info "Harbor Project"        "$HARBOR_PROJECT"
    print_info "OAuth"                 "Authlib (via Airflow/FAB) — Keycloak OIDC"
    print_info "Dependency policy"     "Spark/DS stack in py3.11 venv (jupyter EXACT pins, synced); OAuth on base py3.12; venv pip check gate"
    print_info "Java JDK"              "OpenJDK ${JAVA_VERSION} (openjdk-${JAVA_VERSION}-jdk-headless)"
    print_info "Spark"                 "${SPARK_VERSION} (hadoop${HADOOP_VERSION})"
    print_info "PySpark"               "$PYSPARK_VERSION"
    print_info "Iceberg"               "${ICEBERG_VERSION} (spark-${ICEBERG_SPARK_COMPAT}_${ICEBERG_SCALA_VERSION})"
    print_info "hadoop-aws"            "${HADOOP_AWS_VERSION}"
    print_info "aws-java-sdk-bundle"   "${AWS_SDK_BUNDLE_VERSION}"
    print_info "GraphFrames"           "${GRAPHFRAMES_VERSION} (io.graphframes:graphframes-spark${GRAPHFRAMES_SPARK_COMPAT}_${GRAPHFRAMES_SCALA_VERSION} + graphx)"
    print_info "Trino JDBC"            "${TRINO_JDBC_VERSION}"
    print_info "h2o"                   "$H2O_VERSION"
    print_info "h2o-pysparkling"       "h2o-pysparkling-${H2O_PYSPARKLING_SPARK_COMPAT}==${H2O_PYSPARKLING_VERSION}"
    print_info "setuptools"            "$SETUPTOOLS_VERSION"
    print_info "Oracle Instant Client" "$ORACLE_CLIENT_VERSION"
    print_info "Target platform"       "$TARGET_PLATFORM"
    print_info "Log file"              "$LOG_FILE"
    log_step_done "BUILD CONFIGURATION"
}

# Confirm the requirements file for the current stage exists on disk.
validate_requirements_file() {
    log_step "📄" "VALIDATE REQUIREMENTS FILE"
    log "Checking: ${SCRIPT_DIR}/${REQUIREMENTS_FILE}"

    if [[ ! -f "$SCRIPT_DIR/$REQUIREMENTS_FILE" ]]; then
        log "  Available stages: ${AVAILABLE_BUILD_STAGES}"
        print_error "${REQUIREMENTS_NOT_FOUND_MESSAGE:-Requirements file not found}: ${REQUIREMENTS_FILE}"
    fi

    local count
    count=$(grep -c '.' "$SCRIPT_DIR/$REQUIREMENTS_FILE" || true)
    log "  ✅ Found (${count} lines)"
    log_step_done "VALIDATE REQUIREMENTS FILE"
}

# Authenticate the docker daemon against Harbor (non-fatal under --dry-run, which never pushes).
login_to_registry() {
    log_step "🔑" "REGISTRY LOGIN"
    log "Authenticating to: ${HARBOR_URL} as ${HARBOR_USER}"

    local login_output
    if login_output=$(echo "$HARBOR_ADMIN_PASSWORD" | docker login "$HARBOR_URL" \
        -u "$HARBOR_USER" --password-stdin 2>&1); then
        log "  ✅ ${login_output}"
    elif [[ "$MODE" == "dry-run" ]]; then
        log "  ⚠️  ${login_output}"
        log "  ⚠️  Harbor login failed — continuing because --dry-run does not push (base must be cached locally)."
    else
        log "  ❌ ${login_output}"
        print_error "${LOGIN_FAILED_MESSAGE:-Failed to login to Harbor registry}"
    fi

    log_step_done "REGISTRY LOGIN"
}

# Pull the base image via the docker daemon so BuildKit resolves it locally; soft-fails to cache.
pull_base_image() {
    if [[ "${PULL_BASE_IMAGE}" == "true" ]]; then
        log_step "📥" "PULL BASE IMAGE"
        log "Pulling: ${BASE_IMAGE}"

        if docker pull --platform "${TARGET_PLATFORM:-linux/amd64}" "$BASE_IMAGE" 2>&1 | tee -a "$LOG_FILE"; then
            log_step_done "PULL BASE IMAGE"
        else
            log "  ⚠️  ${PULL_WARNING_MESSAGE:-Could not pull base image} — continuing with local cache"
            log_step_done "PULL BASE IMAGE (from cache)"
        fi
    fi
}

# Build the Airflow image with all version + OAuth build-args wired in.
build_docker_image() {
    log_step "🔨" "DOCKER BUILD (${BUILD_STAGE} stage)"
    log "Image:      ${CUSTOM_IMAGE}"
    log "Dockerfile: ${AIRFLOW_DOCKERFILE_NAME}"
    log ""

    cd "$SCRIPT_DIR"

    if docker build \
        --progress=plain \
        --platform "${TARGET_PLATFORM:-linux/amd64}" \
        --provenance=false \
        --sbom=false \
        -f "${AIRFLOW_DOCKERFILE_NAME}" \
        --tag "$CUSTOM_IMAGE" \
        --build-arg BASE_IMAGE="$BASE_IMAGE" \
        --build-arg REQUIREMENTS_FILE="$REQUIREMENTS_FILE" \
        --build-arg JAVA_VERSION="${JAVA_VERSION}" \
        --build-arg SPARK_VERSION="${SPARK_VERSION}" \
        --build-arg HADOOP_VERSION="${HADOOP_VERSION}" \
        --build-arg PYSPARK_VERSION="${PYSPARK_VERSION}" \
        --build-arg ICEBERG_VERSION="${ICEBERG_VERSION}" \
        --build-arg ICEBERG_SPARK_COMPAT="${ICEBERG_SPARK_COMPAT}" \
        --build-arg ICEBERG_SCALA_VERSION="${ICEBERG_SCALA_VERSION}" \
        --build-arg HADOOP_AWS_VERSION="${HADOOP_AWS_VERSION}" \
        --build-arg AWS_SDK_BUNDLE_VERSION="${AWS_SDK_BUNDLE_VERSION}" \
        --build-arg GRAPHFRAMES_VERSION="${GRAPHFRAMES_VERSION}" \
        --build-arg GRAPHFRAMES_SPARK_COMPAT="${GRAPHFRAMES_SPARK_COMPAT}" \
        --build-arg GRAPHFRAMES_SCALA_VERSION="${GRAPHFRAMES_SCALA_VERSION}" \
        --build-arg TRINO_JDBC_VERSION="${TRINO_JDBC_VERSION}" \
        --build-arg H2O_VERSION="${H2O_VERSION}" \
        --build-arg H2O_PYSPARKLING_VERSION="${H2O_PYSPARKLING_VERSION}" \
        --build-arg H2O_PYSPARKLING_SPARK_COMPAT="${H2O_PYSPARKLING_SPARK_COMPAT}" \
        --build-arg SETUPTOOLS_VERSION="${SETUPTOOLS_VERSION}" \
        --build-arg ORACLE_CLIENT_VERSION="${ORACLE_CLIENT_VERSION}" \
        --build-arg AIRFLOW_BASE_TAG="${AIRFLOW_BASE_TAG}" \
        --label "build-date=${BUILD_DATE}" \
        --label "base-image=${BASE_IMAGE}" \
        --label "build-stage=${BUILD_STAGE}" \
        --label "mlops-enabled=${MLOPS_ENABLED_LABEL}" \
        --label "oauth-enabled=true" \
        --label "version=${CUSTOM_TAG}" \
        --label "role=airflow" \
        . 2>&1 | tee -a "$LOG_FILE"; then
        log_step_done "DOCKER BUILD"
    else
        print_error "${BUILD_FAILED_MESSAGE:-Failed to build custom Docker image}"
    fi
}

# Push the freshly built image to Harbor.
push_to_registry() {
    log_step "📤" "PUSH TO HARBOR"
    log "Pushing: ${CUSTOM_IMAGE}"
    log ""

    if docker push "$CUSTOM_IMAGE" 2>&1 | tee -a "$LOG_FILE"; then
        log_step_done "PUSH TO HARBOR"
    else
        print_error "${PUSH_FAILED_MESSAGE:-Failed to push image to Harbor registry}"
    fi
}

# Print the post-build summary with image name, size, and elapsed time.
display_summary() {
    local image_size
    image_size=$(docker images "$CUSTOM_IMAGE" --format "{{.Repository}}:{{.Tag}} - {{.Size}}")
    local total_elapsed=$(( $(date +%s) - TOTAL_START_TIME ))
    local total_min=$(( total_elapsed / 60 ))
    local total_sec=$(( total_elapsed % 60 ))

    log_step "🎉" "BUILD COMPLETE"
    print_info "Image"         "$CUSTOM_IMAGE"
    print_info "Size"          "$image_size"
    print_info "Total time"    "${total_min}m ${total_sec}s"
    print_info "Log file"      "$LOG_FILE"
    echo "" | tee -a "$LOG_FILE"
    log "Next steps:"
    log "  1. Point apps/airflow/values/airflow-values.yaml images.airflow.tag at: ${CUSTOM_TAG}"
    log "  2. Make sure the Jupyter driver and Spark executor were built from the same utils/.env.local."
    log "  3. To add/update packages, edit requirements.${BUILD_STAGE}.txt and rebuild."
    log_step_done "BUILD COMPLETE"
}

# Initialise the run log file with header metadata.
init_log_file() {
    mkdir -p "$(dirname "$LOG_FILE")"
    echo "Build log started: $(date)" > "$LOG_FILE"
    echo "Script: ${BASH_SOURCE[0]}" >> "$LOG_FILE"
    echo "" >> "$LOG_FILE"
}

# Show CLI usage.
print_help() {
    cat <<EOF
Usage: $(basename "$0") [--dry-run | --promote] [--skip-smoke] [-h|--help]

  (no flags)     Build, smoke-test, and push to Harbor (default).
  --dry-run      Build and smoke-test locally only. Does NOT push.
                 Saves the built tag to ${LAST_TAG_FILE} for --promote.
  --promote      Push the last successfully dry-run image to Harbor.
                 No rebuild. Reads tag from ${LAST_TAG_FILE}.
  --skip-smoke   Skip the runtime smoke test (not recommended).
  -h, --help     Show this help.

Legacy:
  LOCAL_BUILD_ONLY=true (env var) still works and skips the push step,
  but does not run the smoke test or save a tag.
EOF
}

# Parse CLI flags into MODE / SKIP_SMOKE globals.
parse_args() {
    while [[ $# -gt 0 ]]; do
        case "$1" in
            --dry-run)    MODE="dry-run"; shift ;;
            --promote)    MODE="promote"; shift ;;
            --skip-smoke) SKIP_SMOKE="true"; shift ;;
            -h|--help)    print_help; exit 0 ;;
            *)            echo "Unknown argument: $1" >&2; print_help; exit 2 ;;
        esac
    done
}

# Verify the built image: Spark/JARs/Python clients on the venv, Keycloak OAuth libs on base py3.12.
smoke_test() {
    if [[ "$SKIP_SMOKE" == "true" ]]; then
        log "⏭️  Smoke test skipped (--skip-smoke)"
        return 0
    fi

    log_step "🧪" "RUNTIME SMOKE TEST"
    log "Verifying Spark/JAR/Python stack on the py3.11 venv + Keycloak OAuth on Airflow's py3.12..."

    local smoke_script
    smoke_script=$(cat <<'PYEOF'
import sys
print(f"Python (venv): {sys.version.split()[0]}")
from pyspark.sql import SparkSession
spark = SparkSession.builder.master("local[1]").appName("smoke").getOrCreate()
print(f"Spark: {spark.version}")
jvm = spark._jvm
checks = [
    ("Iceberg",     "org.apache.iceberg.spark.SparkCatalog"),
    ("Hadoop-AWS",  "org.apache.hadoop.fs.s3a.S3AFileSystem"),
    ("AWS-SDK",     "com.amazonaws.services.s3.AmazonS3"),
    ("GraphFrames", "org.graphframes.GraphFrame"),
    ("Trino-JDBC",  "io.trino.jdbc.TrinoDriver"),
]
for name, cls in checks:
    jvm.java.lang.Class.forName(cls)
    print(f"  loadable: {name:<12} -> {cls}")
spark.stop()
import h2o, trino
print(f"  importable: h2o {h2o.__version__}, trino {trino.__version__}")
print("SPARK STACK OK")
PYEOF
)

    if ! docker run --rm --entrypoint /opt/mlops-venv/bin/python "$CUSTOM_IMAGE" -c "$smoke_script" 2>&1 | tee -a "$LOG_FILE"; then
        print_error "Spark/Python smoke test (venv) failed — image NOT promoted to Harbor"
    fi

    log "Verifying Keycloak OAuth client libs on Airflow's py3.12..."
    if docker run --rm --entrypoint python "$CUSTOM_IMAGE" \
        -c "import sys; print(f'Python (airflow): {sys.version.split()[0]}'); import authlib; from flask_appbuilder.security.manager import AUTH_OAUTH; from airflow.providers.fab.auth_manager.fab_auth_manager import FabAuthManager; print(f'OAUTH OK (FAB auth manager + Authlib {authlib.__version__})')" \
        2>&1 | tee -a "$LOG_FILE"; then
        log_step_done "RUNTIME SMOKE TEST"
    else
        print_error "OAuth smoke test failed — image NOT promoted to Harbor"
    fi
}

# Persist the freshly built tag so --promote can find it later.
save_built_tag() {
    echo "$CUSTOM_IMAGE" > "$LAST_TAG_FILE"
    log "💾 Saved built tag → ${LAST_TAG_FILE}"
}

# Push the tag persisted by the last --dry-run, no rebuild.
promote_existing_tag() {
    log_step "🚢" "PROMOTE LAST DRY-RUN TAG"

    [[ -f "$LAST_TAG_FILE" ]] || \
        print_error "No previous dry-run tag at ${LAST_TAG_FILE}. Run --dry-run first."

    local image
    image="$(cat "$LAST_TAG_FILE")"
    [[ -n "$image" ]] || print_error "Empty tag file: ${LAST_TAG_FILE}"

    if ! docker image inspect "$image" >/dev/null 2>&1; then
        print_error "Image ${image} not present locally. Re-run --dry-run first."
    fi

    log "Pushing: ${image}"
    login_to_registry
    if docker push "$image" 2>&1 | tee -a "$LOG_FILE"; then
        log_step_done "PROMOTE LAST DRY-RUN TAG"
        log "✅ ${image} promoted to Harbor"
    else
        print_error "Failed to promote ${image}"
    fi
}

# Orchestrate the full build pipeline.
main() {
    # Parse flags first so --help / bad args exit before touching the log file.
    parse_args "$@"
    init_log_file
    load_environment
    validate_required_vars

    if [[ "$MODE" == "promote" ]]; then
        promote_existing_tag
        return
    fi

    set_configuration
    display_configuration
    validate_requirements_file
    login_to_registry
    pull_base_image
    build_docker_image
    smoke_test

    if [[ "$MODE" == "dry-run" ]]; then
        save_built_tag
        echo "" | tee -a "$LOG_FILE"
        log "✅ Dry-run complete. Image built and verified locally — NOT pushed."
        log "   Promote to Harbor with: $(basename "$0") --promote"
    elif [[ "${LOCAL_BUILD_ONLY:-false}" == "true" ]]; then
        echo "" | tee -a "$LOG_FILE"
        log "⚠️  LOCAL_BUILD_ONLY=true — skipping push to Harbor registry"
    else
        push_to_registry
    fi

    display_summary
}

main "$@"
