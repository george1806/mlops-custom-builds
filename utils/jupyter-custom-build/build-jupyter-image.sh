#!/bin/bash
set -euo pipefail

# ============================================================================
# Custom Jupyter Image Build Script for Offline MLOps Environment
# ============================================================================
# Description: Builds custom Jupyter images with additional packages
# Approach: Functional-based with configurable parameters from .env.local
# ============================================================================

# ============================================================================
# Global Variables
# ============================================================================
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
UTILS_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
ENV_FILE="${UTILS_DIR}/.env.local"

# Build metadata
BUILD_DATE=""
BASE_IMAGE=""
CUSTOM_IMAGE=""
REQUIREMENTS_FILE=""

# Dispatch flags (populated by parse_args)
MODE="full"
SKIP_SMOKE="false"
LAST_TAG_FILE="${SCRIPT_DIR}/.last-build-tag"

# Logging
LOG_FILE="${SCRIPT_DIR}/build-$(date +%Y%m%d-%H%M%S).log"
STEP_START_TIME=""
TOTAL_START_TIME="$(date +%s)"

# ============================================================================
# Function: log
# Description: Write timestamped message to stdout and log file
# ============================================================================
log() {
    local msg="${*}"
    local ts="[$(date +%H:%M:%S)]"
    echo "${ts} ${msg}" | tee -a "$LOG_FILE"
}

# ============================================================================
# Function: log_step
# Description: Print a prominent timestamped banner for each pipeline stage
# Arguments: $1 - Icon, $2 - Step name
# ============================================================================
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

# ============================================================================
# Function: log_step_done
# Description: Print step completion with elapsed time
# Arguments: $1 - Step name
# ============================================================================
log_step_done() {
    local name="${1}"
    local elapsed=$(( $(date +%s) - STEP_START_TIME ))
    echo "✅ DONE: ${name} (${elapsed}s)" | tee -a "$LOG_FILE"
    echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━" | tee -a "$LOG_FILE"
}

# ============================================================================
# Function: print_info
# Description: Print formatted info message
# ============================================================================
print_info() {
    local label="${1}"
    local value="${2}"
    log "  ${label}: ${value}"
}

# ============================================================================
# Function: print_error
# Description: Print error message and exit
# ============================================================================
print_error() {
    local message="${1}"
    local elapsed=$(( $(date +%s) - TOTAL_START_TIME ))
    echo "" | tee -a "$LOG_FILE"
    echo "❌ ERROR: ${message}" | tee -a "$LOG_FILE" >&2
    echo "   Total elapsed: ${elapsed}s" | tee -a "$LOG_FILE"
    echo "   Log file: ${LOG_FILE}" | tee -a "$LOG_FILE"
    exit 1
}

# ============================================================================
# Function: load_environment
# ============================================================================
load_environment() {
    log_step "⚙️ " "LOAD ENVIRONMENT"
    log "Reading: ${ENV_FILE}"

    if [[ ! -f "$ENV_FILE" ]]; then
        print_error "Environment file not found: ${ENV_FILE}"
    fi

    set -a
    source "$ENV_FILE"
    set +a

    log "✅ ${ENV_LOADED_MESSAGE} ${ENV_FILE}"
    log_step_done "LOAD ENVIRONMENT"
}

# ============================================================================
# Function: validate_required_vars
# ============================================================================
validate_required_vars() {
    log_step "🔍" "VALIDATE CONFIGURATION"

    local required_vars=(
        "HARBOR_URL"
        "HARBOR_PROJECT"
        "HARBOR_USER"
        "HARBOR_ADMIN_PASSWORD"
        "JUPYTER_VERSION"
        "BUILD_STAGE"
        "JAVA_VERSION"
        "SPARK_VERSION"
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
    )

    local missing=0
    for var in "${required_vars[@]}"; do
        if [[ -z "${!var:-}" ]]; then
            log "  ❌ Missing: ${var}"
            missing=1
        else
            log "  ✅ ${var}=${!var}"
        fi
    done

    [[ "$missing" -eq 1 ]] && print_error "${MISSING_VAR_MESSAGE}"
    log_step_done "VALIDATE CONFIGURATION"
}

# ============================================================================
# Function: set_configuration
# ============================================================================
set_configuration() {
    BUILD_DATE="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
    CUSTOM_TAG="${CUSTOM_TAG:-${TAG_PREFIX}-${BUILD_STAGE}-$(date +%Y%m%d-%H%M%S)}"
    BASE_IMAGE="${HARBOR_URL}/${HARBOR_PROJECT}/${IMAGE_NAME}:${JUPYTER_VERSION}"
    CUSTOM_IMAGE="${HARBOR_URL}/${HARBOR_PROJECT}/${IMAGE_NAME}:${CUSTOM_TAG}"
    REQUIREMENTS_FILE="${REQUIREMENTS_FILE_PREFIX}.${BUILD_STAGE}.${REQUIREMENTS_FILE_SUFFIX}"
}

# ============================================================================
# Function: display_configuration
# ============================================================================
display_configuration() {
    log_step "📋" "BUILD CONFIGURATION"
    print_info "Base image"            "$BASE_IMAGE"
    print_info "Custom image"          "$CUSTOM_IMAGE"
    print_info "Build stage"           "$BUILD_STAGE"
    print_info "Requirements"          "$REQUIREMENTS_FILE"
    print_info "Harbor URL"            "$HARBOR_URL"
    print_info "Harbor Project"        "$HARBOR_PROJECT"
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

# ============================================================================
# Function: validate_requirements_file
# ============================================================================
validate_requirements_file() {
    log_step "📄" "VALIDATE REQUIREMENTS FILE"
    log "Checking: ${SCRIPT_DIR}/${REQUIREMENTS_FILE}"

    if [[ ! -f "$SCRIPT_DIR/$REQUIREMENTS_FILE" ]]; then
        log "  Available stages: ${AVAILABLE_BUILD_STAGES}"
        print_error "${REQUIREMENTS_NOT_FOUND_MESSAGE}: ${REQUIREMENTS_FILE}"
    fi

    local count
    count=$(grep -c '.' "$SCRIPT_DIR/$REQUIREMENTS_FILE" || true)
    log "  ✅ Found (${count} lines)"
    log_step_done "VALIDATE REQUIREMENTS FILE"
}

# ============================================================================
# Function: login_to_registry
# ============================================================================
login_to_registry() {
    log_step "🔑" "REGISTRY LOGIN"
    log "Authenticating to: ${HARBOR_URL} as ${HARBOR_USER}"

    local login_output
    if login_output=$(echo "$HARBOR_ADMIN_PASSWORD" | docker login "$HARBOR_URL" \
        -u "$HARBOR_USER" --password-stdin 2>&1); then
        log "  ✅ ${login_output}"
    else
        log "  ❌ ${login_output}"
        print_error "${LOGIN_FAILED_MESSAGE}"
    fi

    log_step_done "REGISTRY LOGIN"
}

# ============================================================================
# Function: pull_base_image
# ============================================================================
pull_base_image() {
    if [[ "${PULL_BASE_IMAGE}" == "true" ]]; then
        log_step "📥" "PULL BASE IMAGE"
        log "Pulling: ${BASE_IMAGE}"

        if docker pull --platform "${TARGET_PLATFORM:-linux/amd64}" "$BASE_IMAGE" 2>&1 | tee -a "$LOG_FILE"; then
            log_step_done "PULL BASE IMAGE"
        else
            log "  ⚠️  ${PULL_WARNING_MESSAGE} — continuing with local cache"
            log_step_done "PULL BASE IMAGE (from cache)"
        fi
    fi
}

# ============================================================================
# Function: build_docker_image
# ============================================================================
build_docker_image() {
    log_step "🔨" "DOCKER BUILD (${BUILD_STAGE} stage)"
    log "Image:      ${CUSTOM_IMAGE}"
    log "Dockerfile: ${DOCKERFILE_NAME}"
    log ""

    cd "$SCRIPT_DIR"

    # --progress=plain streams every build step with timestamps
    if docker build \
        --progress=plain \
        --platform "${TARGET_PLATFORM:-linux/amd64}" \
        -f "${DOCKERFILE_NAME}" \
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
        --label "build-date=${BUILD_DATE}" \
        --label "base-image=${BASE_IMAGE}" \
        --label "build-stage=${BUILD_STAGE}" \
        --label "mlops-enabled=${MLOPS_ENABLED_LABEL}" \
        --label "version=${CUSTOM_TAG}" \
        . 2>&1 | tee -a "$LOG_FILE"; then
        log_step_done "DOCKER BUILD"
    else
        print_error "${BUILD_FAILED_MESSAGE}"
    fi
}

# ============================================================================
# Function: push_to_registry
# ============================================================================
push_to_registry() {
    log_step "📤" "PUSH TO HARBOR"
    log "Pushing: ${CUSTOM_IMAGE}"
    log ""

    if docker push "$CUSTOM_IMAGE" 2>&1 | tee -a "$LOG_FILE"; then
        log_step_done "PUSH TO HARBOR"
    else
        print_error "${PUSH_FAILED_MESSAGE}"
    fi
}

# ============================================================================
# Function: display_summary
# ============================================================================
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
    log "${NEXT_STEPS_TITLE}:"
    log "  1. ${NEXT_STEP_1}"
    log "  2. ${NEXT_STEP_2}: ${CUSTOM_IMAGE}"
    log "  3. ${NEXT_STEP_3}"
    echo "" | tee -a "$LOG_FILE"
    log "${EXAMPLE_USAGE_TITLE}:"
    log "  image='${CUSTOM_IMAGE}'"
    log_step_done "BUILD COMPLETE"
}

# ============================================================================
# Function: print_help
# Description: Show CLI usage.
# ============================================================================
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

# ============================================================================
# Function: parse_args
# Description: Parse CLI flags and set MODE / SKIP_SMOKE globals.
# ============================================================================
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

# ============================================================================
# Function: smoke_test
# Description: Run a small container off the freshly built image to confirm
# that the JVM starts, every JAR's marker class is loadable on the runtime
# classpath, and the key Python clients import.
# ============================================================================
smoke_test() {
    if [[ "$SKIP_SMOKE" == "true" ]]; then
        log "⏭️  Smoke test skipped (--skip-smoke)"
        return 0
    fi

    log_step "🧪" "RUNTIME SMOKE TEST"
    log "Running container off ${CUSTOM_IMAGE} to verify JVM/JAR/Python..."

    local smoke_script
    smoke_script=$(cat <<'PYEOF'
import sys
print(f"Python: {sys.version.split()[0]}")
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
import h2o
print(f"  importable: h2o {h2o.__version__}")
import trino
print(f"  importable: trino-python-client {trino.__version__}")
print("SMOKE OK")
PYEOF
)

    if docker run --rm --entrypoint python "$CUSTOM_IMAGE" -c "$smoke_script" 2>&1 | tee -a "$LOG_FILE"; then
        log_step_done "RUNTIME SMOKE TEST"
    else
        print_error "Smoke test failed — image NOT promoted to Harbor"
    fi
}

# ============================================================================
# Function: save_built_tag
# Description: Persist the freshly built tag so --promote can find it later.
# ============================================================================
save_built_tag() {
    echo "$CUSTOM_IMAGE" > "$LAST_TAG_FILE"
    log "💾 Saved built tag → ${LAST_TAG_FILE}"
}

# ============================================================================
# Function: promote_existing_tag
# Description: Push the tag persisted by the last --dry-run, no rebuild.
# ============================================================================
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

# ============================================================================
# Function: main
# ============================================================================
main() {
    # Parse flags first so --help / bad args exit before touching the log file.
    parse_args "$@"

    # Initialise log file
    mkdir -p "$(dirname "$LOG_FILE")"
    echo "Build log started: $(date)" > "$LOG_FILE"
    echo "Script: ${BASH_SOURCE[0]}" >> "$LOG_FILE"
    echo "" >> "$LOG_FILE"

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

# ============================================================================
# Script Execution Entry Point
# ============================================================================
main "$@"
