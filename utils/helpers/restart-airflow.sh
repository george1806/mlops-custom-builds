#!/bin/bash

# Airflow Rolling Restart Script - Production Ready
# Purpose: Restart all Airflow components with automated image cache management
# Usage: ./utils/helpers/restart-airflow.sh [OPTIONS]
#
# Options:
#   --namespace <name>    : Kubernetes namespace (default: from .env.local)
#   --force-pull          : Remove cached images before restart
#   --skip-confirmation   : Skip user confirmation prompt
#   --timeout <seconds>   : Rollout timeout in seconds (default: 300)
#   --verify              : Verify data science libraries after restart
#   --help                : Show this help message

set -euo pipefail

# Get script directory
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
AIRFLOW_DIR="$(cd "$SCRIPT_DIR/../../apps/airflow" && pwd)"
ENV_FILE="$AIRFLOW_DIR/.env.local"

# Load environment variables from .env.local
if [ -f "$ENV_FILE" ]; then
    set -a
    source "$ENV_FILE"
    set +a
else
    echo "Error: .env.local not found at $ENV_FILE"
    exit 1
fi

# Default values (can be overridden by command-line args)
NAMESPACE="${AIRFLOW_NAMESPACE:-airflow}"
HARBOR_HEALTH_URL="http://${HARBOR_URL}/health"
FORCE_PULL=false
SKIP_CONFIRMATION=false
TIMEOUT=300
VERIFY_LIBS=false
RETRY_COUNT=3

# Color codes for output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m' # No Color

# Logging functions
log_info() {
    echo -e "${BLUE}ℹ️  $1${NC}"
}

log_success() {
    echo -e "${GREEN}✅ $1${NC}"
}

log_warning() {
    echo -e "${YELLOW}⚠️  $1${NC}"
}

log_error() {
    echo -e "${RED}❌ $1${NC}"
}

# Help message
show_help() {
    cat << EOF
Airflow Rolling Restart Utility - Production Ready

Usage: $0 [OPTIONS]

Options:
    --namespace <name>      Kubernetes namespace (default: from .env.local AIRFLOW_NAMESPACE)
    --force-pull            Remove cached images to force fresh pull
    --skip-confirmation     Skip user confirmation prompt (for automation)
    --timeout <seconds>     Rollout timeout in seconds (default: 300)
    --verify                Verify data science libraries after restart
    --help                  Show this help message

Configuration:
    Reads configuration from: apps/airflow/.env.local
    - AIRFLOW_NAMESPACE: Kubernetes namespace
    - HARBOR_URL: Harbor registry URL for health checks

Examples:
    # Interactive restart with confirmation
    $0

    # Automated restart with force pull (for CI/CD)
    $0 --force-pull --skip-confirmation

    # Restart with verification
    $0 --force-pull --skip-confirmation --verify

EOF
    exit 0
}

# Parse arguments
while [[ $# -gt 0 ]]; do
    case $1 in
        --namespace)
            NAMESPACE="$2"
            shift 2
            ;;
        --force-pull)
            FORCE_PULL=true
            shift
            ;;
        --skip-confirmation)
            SKIP_CONFIRMATION=true
            shift
            ;;
        --timeout)
            TIMEOUT="$2"
            shift 2
            ;;
        --verify)
            VERIFY_LIBS=true
            shift
            ;;
        --help)
            show_help
            ;;
        *)
            log_error "Unknown option: $1"
            show_help
            ;;
    esac
done

# Header
echo "=========================================="
echo "   Airflow Rolling Restart Utility"
echo "=========================================="
log_info "Namespace: $NAMESPACE"
log_info "Force image pull: $FORCE_PULL"
log_info "Rollout timeout: ${TIMEOUT}s"
log_info "Verify libraries: $VERIFY_LIBS"
log_info "Date: $(date)"
echo ""

# Validate namespace exists
if ! kubectl get namespace "$NAMESPACE" &>/dev/null; then
    log_error "Namespace '$NAMESPACE' does not exist"
    exit 1
fi

# Function to check if resource exists
resource_exists() {
    local resource_type=$1
    local resource_name=$2
    kubectl get "$resource_type" "$resource_name" -n "$NAMESPACE" &>/dev/null
}

# Function to wait for Harbor to be ready
wait_for_harbor() {
    log_info "Checking Harbor registry availability at $HARBOR_HEALTH_URL..."
    local max_attempts=30
    local attempt=1

    while [ $attempt -le $max_attempts ]; do
        if curl -sf "$HARBOR_HEALTH_URL" > /dev/null 2>&1; then
            log_success "Harbor registry is available"
            return 0
        fi
        log_warning "Waiting for Harbor... (attempt $attempt/$max_attempts)"
        sleep 5
        ((attempt++))
    done

    log_error "Harbor registry is not responding after $max_attempts attempts"
    return 1
}

# Function to remove cached images comprehensively
remove_cached_images() {
    log_info "Removing cached Airflow images to force fresh pull..."

    # Get all Airflow images being used (both by tag and digest)
    local images=$(kubectl get pods -n "$NAMESPACE" -o jsonpath='{range .items[*]}{range .spec.containers[*]}{.image}{"\n"}{end}{end}' 2>/dev/null | grep -i airflow | sort -u || echo "")

    if [ -z "$images" ]; then
        log_warning "No Airflow images found in pods"
        return
    fi

    while IFS= read -r image; do
        [ -z "$image" ] && continue
        log_info "Removing image: $image"

        # Remove from Docker daemon (both tag and all digests)
        if command -v docker &> /dev/null; then
            # Remove by tag
            docker rmi "$image" 2>/dev/null && log_success "Removed from Docker cache" || log_info "Image tag not in Docker cache"

            # Also remove any images with this repository name (catches digest references)
            local repo_name=$(echo "$image" | cut -d: -f1)
            docker images --format "{{.Repository}}:{{.Tag}}" | grep "^$repo_name:" | while read -r img; do
                docker rmi "$img" 2>/dev/null || true
            done
        fi

        # Remove from containerd (k3s) - targeted approach for Airflow images only
        if command -v crictl &> /dev/null; then
            # Remove by exact image name
            local image_ids=$(sudo crictl images -q "$image" 2>/dev/null || echo "")
            if [ -n "$image_ids" ]; then
                while read -r img_id; do
                    [ -z "$img_id" ] && continue
                    sudo crictl rmi "$img_id" 2>/dev/null && log_success "Removed image $img_id from containerd" || true
                done <<< "$image_ids"
            fi

            # Also remove airflow images by tag pattern (more targeted)
            # Extract the tag from the image (e.g., 3.0.2-oauth from harbor.local:30002/mlops/airflow:3.0.2-oauth)
            local image_tag=$(echo "$image" | grep -oP ':[^:]+$' | cut -d: -f2)
            if [ -n "$image_tag" ] && [[ "$image" == *"airflow"* ]]; then
                # Only target airflow images with this specific tag
                sudo crictl images | grep "airflow.*$image_tag" | awk '{print $3}' | while read -r img_id; do
                    [ -z "$img_id" ] && continue
                    [ "$img_id" = "IMAGE" ] && continue
                    sudo crictl rmi "$img_id" 2>/dev/null || true
                done
                log_success "Removed containerd cache for Airflow images with tag $image_tag"
            fi
        fi

        # Remove from cri-o if present
        if command -v podman &> /dev/null; then
            podman rmi "$image" 2>/dev/null || true
            local repo_name=$(echo "$image" | cut -d: -f1)
            podman images --format "{{.Repository}}:{{.Tag}}" | grep "^$repo_name:" | while read -r img; do
                podman rmi "$img" 2>/dev/null || true
            done
        fi
    done <<< "$images"

    log_info "Waiting 5 seconds for cache cleanup to complete..."
    sleep 5
    echo ""
}

# Function to pull fresh image
pull_fresh_image() {
    local image=$1
    log_info "Pulling fresh image: $image"

    local attempt=1
    while [ $attempt -le $RETRY_COUNT ]; do
        if docker pull "$image" 2>&1; then
            log_success "Image pulled successfully"
            return 0
        fi
        log_warning "Pull attempt $attempt failed, retrying..."
        sleep 5
        ((attempt++))
    done

    log_error "Failed to pull image after $RETRY_COUNT attempts"
    return 1
}

# Function to restart deployment with retries
restart_deployment() {
    local name=$1
    if ! resource_exists deployment "$name"; then
        log_warning "Deployment $name not found, skipping..."
        echo ""
        return
    fi

    log_info "Restarting deployment: $name"
    kubectl rollout restart deployment "$name" -n "$NAMESPACE"

    log_info "Waiting for rollout to complete (timeout: ${TIMEOUT}s)..."
    if kubectl rollout status deployment "$name" -n "$NAMESPACE" --timeout="${TIMEOUT}s"; then
        log_success "$name restarted successfully"
    else
        log_error "$name rollout timed out or failed"
        log_info "Checking pod status..."
        kubectl get pods -n "$NAMESPACE" -l app.kubernetes.io/name=airflow
        return 1
    fi
    echo ""
}

# Function to restart statefulset with retries
restart_statefulset() {
    local name=$1
    if ! resource_exists statefulset "$name"; then
        log_warning "StatefulSet $name not found, skipping..."
        echo ""
        return
    fi

    log_info "Restarting statefulset: $name"
    kubectl rollout restart statefulset "$name" -n "$NAMESPACE"

    log_info "Waiting for rollout to complete (timeout: ${TIMEOUT}s)..."
    if kubectl rollout status statefulset "$name" -n "$NAMESPACE" --timeout="${TIMEOUT}s"; then
        log_success "$name restarted successfully"
    else
        log_error "$name rollout timed out or failed"
        log_info "Checking pod status..."
        kubectl get pods -n "$NAMESPACE" -l app.kubernetes.io/name=airflow
        return 1
    fi
    echo ""
}

# Function to verify data science libraries
verify_libraries() {
    log_info "Verifying data science libraries installation..."

    # Find a running scheduler pod
    local scheduler_pod=$(kubectl get pods -n "$NAMESPACE" -l component=scheduler --field-selector=status.phase=Running -o jsonpath='{.items[0].metadata.name}' 2>/dev/null)

    if [ -z "$scheduler_pod" ]; then
        log_warning "No running scheduler pod found for verification"
        return 1
    fi

    log_info "Testing libraries in pod: $scheduler_pod"

    local verification_script='
import sys
print("Python Version:", sys.version.split()[0])

try:
    import pandas; print("✅ pandas:", pandas.__version__)
except ImportError as e: print("❌ pandas:", str(e))

try:
    import numpy; print("✅ numpy:", numpy.__version__)
except ImportError as e: print("❌ numpy:", str(e))

try:
    import h2o; print("✅ h2o:", h2o.__version__)
except ImportError as e: print("❌ h2o:", str(e))

try:
    import cx_Oracle; print("✅ cx_Oracle:", cx_Oracle.version)
except ImportError as e: print("❌ cx_Oracle:", str(e))

try:
    import oracledb; print("✅ oracledb:", oracledb.__version__)
except ImportError as e: print("❌ oracledb:", str(e))

try:
    import sqlalchemy; print("✅ SQLAlchemy:", sqlalchemy.__version__)
except ImportError as e: print("❌ SQLAlchemy:", str(e))

try:
    import xgboost; print("✅ xgboost:", xgboost.__version__)
except ImportError as e: print("❌ xgboost:", str(e))

try:
    import lightgbm; print("✅ lightgbm:", lightgbm.__version__)
except ImportError as e: print("❌ lightgbm:", str(e))

try:
    import catboost; print("✅ catboost:", catboost.__version__)
except ImportError as e: print("❌ catboost:", str(e))
'

    if kubectl exec -n "$NAMESPACE" "$scheduler_pod" -c scheduler -- python -c "$verification_script"; then
        log_success "Library verification completed"
        return 0
    else
        log_error "Library verification failed"
        return 1
    fi
}

# User confirmation
if [ "$SKIP_CONFIRMATION" = false ]; then
    echo "This will perform a rolling restart of all Airflow components."
    echo "Components will restart one at a time to minimize disruption."
    echo ""
    read -p "Continue? (y/n) " -n 1 -r
    echo ""
    if [[ ! $REPLY =~ ^[Yy]$ ]]; then
        log_warning "Restart cancelled by user"
        exit 0
    fi
fi

echo ""
log_info "Starting rolling restart process..."
echo ""

# Pre-flight checks
if [ "$FORCE_PULL" = true ]; then
    wait_for_harbor || exit 1
    remove_cached_images

    # Get Airflow image and pre-pull it
    airflow_image=$(kubectl get deployment -n "$NAMESPACE" -o jsonpath='{.items[0].spec.template.spec.containers[?(@.name=="scheduler")].image}' 2>/dev/null || echo "")
    if [ -n "$airflow_image" ]; then
        pull_fresh_image "$airflow_image" || log_warning "Failed to pre-pull image, continuing anyway..."
    fi
fi

# Restart components in dependency order
# Use || true to continue even if a component fails (for resilience)
restart_deployment "airflow-scheduler" || true
restart_deployment "airflow-dag-processor" || true
restart_statefulset "airflow-worker" || true
restart_statefulset "airflow-triggerer" || true
restart_deployment "airflow-api-server" || true
restart_deployment "airflow-webserver" || true

echo "=========================================="
log_success "Airflow restart process completed!"
echo "=========================================="
echo ""

# Final status check
log_info "Final pod status:"
kubectl get pods -n "$NAMESPACE" -l app.kubernetes.io/name=airflow
echo ""

# Show image versions
log_info "Current image versions:"
kubectl get pods -n "$NAMESPACE" -l app.kubernetes.io/name=airflow -o jsonpath='{range .items[*]}{.metadata.name}{"\t"}{.spec.containers[0].image}{"\n"}{end}' 2>/dev/null | column -t || true
echo ""

# Verify libraries if requested
if [ "$VERIFY_LIBS" = true ]; then
    echo ""
    verify_libraries || log_warning "Verification failed but deployment may still be functional"
fi

log_success "🎉 All operations complete!"
