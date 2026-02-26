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

# ============================================================================
# Function: print_header
# Description: Print formatted header message
# Arguments: $1 - Icon, $2 - Message
# ============================================================================
print_header() {
    local icon="${1}"
    local message="${2}"
    echo "${icon} ${message}"
}

# ============================================================================
# Function: print_info
# Description: Print formatted info message
# Arguments: $1 - Label, $2 - Value
# ============================================================================
print_info() {
    local label="${1}"
    local value="${2}"
    echo "  ${label}: ${value}"
}

# ============================================================================
# Function: print_error
# Description: Print error message and exit
# Arguments: $1 - Error message
# ============================================================================
print_error() {
    local message="${1}"
    echo "${ERROR_ICON} ${message}" >&2
    exit 1
}

# ============================================================================
# Function: load_environment
# Description: Load and validate environment variables from .env.local
# Returns: 0 on success, exits on failure
# ============================================================================
load_environment() {
    # Use plain echo before environment is loaded
    echo "⏳ Loading environment configuration..."

    if [[ ! -f "$ENV_FILE" ]]; then
        echo "❌ Environment file not found: ${ENV_FILE}" >&2
        exit 1
    fi

    set -a
    source "$ENV_FILE"
    set +a

    # Now we can use configured messages
    echo "✅ ${ENV_LOADED_MESSAGE} ${ENV_FILE}"
}

# ============================================================================
# Function: validate_required_vars
# Description: Validate all required environment variables are set
# Returns: 0 on success, exits on failure
# ============================================================================
validate_required_vars() {
    local required_vars=(
        "HARBOR_URL"
        "HARBOR_PROJECT"
        "HARBOR_USER"
        "HARBOR_ADMIN_PASSWORD"
        "JUPYTER_VERSION"
        "BUILD_STAGE"
    )

    for var in "${required_vars[@]}"; do
        if [[ -z "${!var:-}" ]]; then
            print_error "${MISSING_VAR_MESSAGE}: ${var}"
        fi
    done
}

# ============================================================================
# Function: set_configuration
# Description: Set build configuration variables
# Returns: 0 on success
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
# Description: Display build configuration parameters
# Returns: 0 on success
# ============================================================================
display_configuration() {
    print_header "${CONFIG_ICON}" "${CONFIG_MESSAGE}"
    print_info "Base image" "$BASE_IMAGE"
    print_info "Custom image" "$CUSTOM_IMAGE"
    print_info "Build stage" "$BUILD_STAGE"
    print_info "Requirements" "$REQUIREMENTS_FILE"
    print_info "Harbor URL" "$HARBOR_URL"
    print_info "Harbor Project" "$HARBOR_PROJECT"
}

# ============================================================================
# Function: validate_requirements_file
# Description: Validate that requirements file exists for build stage
# Returns: 0 on success, exits on failure
# ============================================================================
validate_requirements_file() {
    if [[ ! -f "$SCRIPT_DIR/$REQUIREMENTS_FILE" ]]; then
        echo "${ERROR_ICON} ${REQUIREMENTS_NOT_FOUND_MESSAGE}: ${REQUIREMENTS_FILE}" >&2
        echo "${AVAILABLE_STAGES_MESSAGE}: ${AVAILABLE_BUILD_STAGES}" >&2
        exit 1
    fi
}

# ============================================================================
# Function: login_to_registry
# Description: Authenticate to Harbor container registry
# Returns: 0 on success, exits on failure
# ============================================================================
login_to_registry() {
    print_header "${LOGIN_ICON}" "${LOGIN_MESSAGE}"

    if ! echo "$HARBOR_ADMIN_PASSWORD" | docker login "$HARBOR_URL" \
        -u "$HARBOR_USER" --password-stdin > /dev/null 2>&1; then
        print_error "${LOGIN_FAILED_MESSAGE}"
    fi
}

# ============================================================================
# Function: pull_base_image
# Description: Pull base Jupyter image from Harbor registry
# Returns: 0 on success, continues on failure
# ============================================================================
pull_base_image() {
    if [[ "${PULL_BASE_IMAGE}" == "true" ]]; then
        print_header "${PULL_ICON}" "${PULL_MESSAGE}"

        if ! docker pull "$BASE_IMAGE"; then
            echo "${WARNING_ICON} ${PULL_WARNING_MESSAGE}"
        fi
    fi
}

# ============================================================================
# Function: build_docker_image
# Description: Build custom Docker image with specified requirements
# Returns: 0 on success, exits on failure
# ============================================================================
build_docker_image() {
    print_header "${BUILD_ICON}" "${BUILD_MESSAGE} (${BUILD_STAGE} stage)..."

    cd "$SCRIPT_DIR"

    if ! docker build \
        -f "${DOCKERFILE_NAME}" \
        --tag "$CUSTOM_IMAGE" \
        --build-arg BASE_IMAGE="$BASE_IMAGE" \
        --build-arg REQUIREMENTS_FILE="$REQUIREMENTS_FILE" \
        --label "build-date=${BUILD_DATE}" \
        --label "base-image=${BASE_IMAGE}" \
        --label "build-stage=${BUILD_STAGE}" \
        --label "mlops-enabled=${MLOPS_ENABLED_LABEL}" \
        --label "version=${CUSTOM_TAG}" \
        .; then
        print_error "${BUILD_FAILED_MESSAGE}"
    fi

    print_header "${SUCCESS_ICON}" "${BUILD_SUCCESS_MESSAGE}"
}

# ============================================================================
# Function: push_to_registry
# Description: Push custom image to Harbor registry
# Returns: 0 on success, exits on failure
# ============================================================================
push_to_registry() {
    print_header "${PUSH_ICON}" "${PUSH_MESSAGE}"

    if ! docker push "$CUSTOM_IMAGE"; then
        print_error "${PUSH_FAILED_MESSAGE}"
    fi
}

# ============================================================================
# Function: display_summary
# Description: Display build summary and next steps
# Returns: 0 on success
# ============================================================================
display_summary() {
    local image_size
    image_size=$(docker images "$CUSTOM_IMAGE" --format "{{.Repository}}:{{.Tag}} - {{.Size}}")

    echo ""
    print_header "${COMPLETE_ICON}" "${COMPLETE_MESSAGE}"
    print_info "Image location" "$CUSTOM_IMAGE"
    echo ""
    echo "${SIZE_ICON} ${SIZE_MESSAGE}:"
    echo "$image_size"
    echo ""
    echo "${NEXT_STEPS_TITLE}:"
    echo "1. ${NEXT_STEP_1}"
    echo "2. ${NEXT_STEP_2}: ${CUSTOM_IMAGE}"
    echo "3. ${NEXT_STEP_3}"
    echo ""
    echo "${EXAMPLE_USAGE_TITLE}:"
    echo "  image='${CUSTOM_IMAGE}'"
    echo ""
}

# ============================================================================
# Function: main
# Description: Main execution flow
# Returns: 0 on success, exits on failure
# ============================================================================
main() {
    # Load and validate environment first (needed for all variables)
    load_environment
    validate_required_vars

    # Print startup message (after environment is loaded)
    print_header "${STARTUP_ICON}" "${STARTUP_MESSAGE}"
    echo ""

    # Set and display configuration
    set_configuration
    display_configuration
    validate_requirements_file

    # Execute build pipeline
    login_to_registry
    pull_base_image
    build_docker_image

    # Push only when not running a local-only test build
    if [[ "${LOCAL_BUILD_ONLY:-false}" != "true" ]]; then
        push_to_registry
    else
        echo ""
        echo "⚠️  LOCAL_BUILD_ONLY=true — skipping push to Harbor registry"
    fi

    # Display results
    display_summary
}

# ============================================================================
# Script Execution Entry Point
# ============================================================================
main "$@"
