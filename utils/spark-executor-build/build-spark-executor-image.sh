#!/bin/bash
# Build a Spark executor image version-locked to the custom Jupyter driver,
# driven by the shared utils/.env.local. BUILD_STAGE syncs both builds.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
UTILS_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
ENV_FILE="${UTILS_DIR}/.env.local"

BUILD_DATE=""
BASE_IMAGE=""
CUSTOM_IMAGE=""
REQUIREMENTS_FILE=""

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

# Source the shared utils/.env.local.
load_environment() {
    log_step "⚙️ " "LOAD ENVIRONMENT"
    log "Reading: ${ENV_FILE}"

    [[ -f "$ENV_FILE" ]] || print_error "Environment file not found: ${ENV_FILE}"

    set -a
    source "$ENV_FILE"
    set +a

    log "✅ ${ENV_LOADED_MESSAGE:-Loaded environment from} ${ENV_FILE}"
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
        "H2O_VERSION"
        "H2O_PYSPARKLING_VERSION"
        "H2O_PYSPARKLING_SPARK_COMPAT"
        "SETUPTOOLS_VERSION"
        "TARGET_PLATFORM"
        "SPARK_IMAGE_NAME"
        "SPARK_DOCKERFILE_NAME"
        "SPARK_BASE_IMAGE_NAME"
        "SPARK_BASE_IMAGE_TAG"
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
    SPARK_CUSTOM_TAG="${SPARK_CUSTOM_TAG:-${SPARK_VERSION}-${BUILD_STAGE}}"
    BASE_IMAGE="${HARBOR_URL}/${HARBOR_PROJECT}/${SPARK_BASE_IMAGE_NAME}:${SPARK_BASE_IMAGE_TAG}"
    CUSTOM_IMAGE="${HARBOR_URL}/${HARBOR_PROJECT}/${SPARK_IMAGE_NAME}:${SPARK_CUSTOM_TAG}"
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
    print_info "Spark"                 "${SPARK_VERSION}"
    print_info "PySpark"               "$PYSPARK_VERSION"
    print_info "Iceberg"               "${ICEBERG_VERSION} (spark-${ICEBERG_SPARK_COMPAT}_${ICEBERG_SCALA_VERSION})"
    print_info "hadoop-aws"            "${HADOOP_AWS_VERSION}"
    print_info "aws-java-sdk-bundle"   "${AWS_SDK_BUNDLE_VERSION}"
    print_info "GraphFrames"           "${GRAPHFRAMES_VERSION} (spark${GRAPHFRAMES_SPARK_COMPAT}-s_${GRAPHFRAMES_SCALA_VERSION})"
    print_info "h2o"                   "$H2O_VERSION"
    print_info "h2o-pysparkling"       "h2o-pysparkling-${H2O_PYSPARKLING_SPARK_COMPAT}==${H2O_PYSPARKLING_VERSION}"
    print_info "setuptools"            "$SETUPTOOLS_VERSION"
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

# Authenticate the local docker daemon against Harbor.
login_to_registry() {
    log_step "🔑" "REGISTRY LOGIN"
    log "Authenticating to: ${HARBOR_URL} as ${HARBOR_USER}"

    local login_output
    if login_output=$(echo "$HARBOR_ADMIN_PASSWORD" | docker login "$HARBOR_URL" \
        -u "$HARBOR_USER" --password-stdin 2>&1); then
        log "  ✅ ${login_output}"
    else
        log "  ❌ ${login_output}"
        print_error "${LOGIN_FAILED_MESSAGE:-Failed to login to Harbor registry}"
    fi

    log_step_done "REGISTRY LOGIN"
}

# Always pull the base image from Harbor via the docker daemon path so
# BuildKit's FROM resolver finds it locally and skips the registry round-trip.
pull_base_image() {
    log_step "📥" "PULL BASE IMAGE"
    log "Pulling: ${BASE_IMAGE}"

    if docker pull --platform "${TARGET_PLATFORM:-linux/amd64}" "$BASE_IMAGE" 2>&1 | tee -a "$LOG_FILE"; then
        log_step_done "PULL BASE IMAGE"
    else
        print_error "${PULL_FAILED_MESSAGE:-Failed to pull base image from Harbor}"
    fi
}

# Build the executor image with all version build-args wired in.
build_docker_image() {
    log_step "🔨" "DOCKER BUILD (${BUILD_STAGE} stage)"
    log "Image:      ${CUSTOM_IMAGE}"
    log "Dockerfile: ${SPARK_DOCKERFILE_NAME}"
    log ""

    cd "$SCRIPT_DIR"

    if docker build \
        --progress=plain \
        --platform "${TARGET_PLATFORM:-linux/amd64}" \
        -f "${SPARK_DOCKERFILE_NAME}" \
        --tag "$CUSTOM_IMAGE" \
        --build-arg BASE_IMAGE="$BASE_IMAGE" \
        --build-arg REQUIREMENTS_FILE="$REQUIREMENTS_FILE" \
        --build-arg SPARK_VERSION="${SPARK_VERSION}" \
        --build-arg PYSPARK_VERSION="${PYSPARK_VERSION}" \
        --build-arg ICEBERG_VERSION="${ICEBERG_VERSION}" \
        --build-arg ICEBERG_SPARK_COMPAT="${ICEBERG_SPARK_COMPAT}" \
        --build-arg ICEBERG_SCALA_VERSION="${ICEBERG_SCALA_VERSION}" \
        --build-arg HADOOP_AWS_VERSION="${HADOOP_AWS_VERSION}" \
        --build-arg AWS_SDK_BUNDLE_VERSION="${AWS_SDK_BUNDLE_VERSION}" \
        --build-arg GRAPHFRAMES_VERSION="${GRAPHFRAMES_VERSION}" \
        --build-arg GRAPHFRAMES_SPARK_COMPAT="${GRAPHFRAMES_SPARK_COMPAT}" \
        --build-arg GRAPHFRAMES_SCALA_VERSION="${GRAPHFRAMES_SCALA_VERSION}" \
        --build-arg H2O_VERSION="${H2O_VERSION}" \
        --build-arg H2O_PYSPARKLING_VERSION="${H2O_PYSPARKLING_VERSION}" \
        --build-arg H2O_PYSPARKLING_SPARK_COMPAT="${H2O_PYSPARKLING_SPARK_COMPAT}" \
        --build-arg SETUPTOOLS_VERSION="${SETUPTOOLS_VERSION}" \
        --label "build-date=${BUILD_DATE}" \
        --label "base-image=${BASE_IMAGE}" \
        --label "build-stage=${BUILD_STAGE}" \
        --label "mlops-enabled=${MLOPS_ENABLED_LABEL}" \
        --label "version=${SPARK_CUSTOM_TAG}" \
        --label "role=spark-executor" \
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
    log "  1. Set spark.kubernetes.container.image (or .executor.container.image) to: ${CUSTOM_IMAGE}"
    log "  2. Make sure the driver image (Jupyter) was built from the same utils/.env.local."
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

# Push to Harbor unless LOCAL_BUILD_ONLY=true.
maybe_push() {
    if [[ "${LOCAL_BUILD_ONLY:-false}" != "true" ]]; then
        push_to_registry
    else
        echo "" | tee -a "$LOG_FILE"
        log "⚠️  LOCAL_BUILD_ONLY=true — skipping push to Harbor registry"
    fi
}

# Orchestrate the full build pipeline.
main() {
    init_log_file
    load_environment
    validate_required_vars
    set_configuration
    display_configuration
    validate_requirements_file
    login_to_registry
    pull_base_image
    build_docker_image
    maybe_push
    display_summary
}

main "$@"
