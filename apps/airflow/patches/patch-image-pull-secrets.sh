#!/bin/bash
# Patch Airflow deployments to add Harbor imagePullSecrets
# Use this script to add/fix imagePullSecrets on existing deployments
set -euo pipefail

APP_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ENV_FILE="${APP_DIR}/.env.local"

# Colors for output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m'

print_header() {
  echo -e "${BLUE}=======================================================================${NC}"
  echo -e "${BLUE}$1${NC}"
  echo -e "${BLUE}=======================================================================${NC}"
}

print_success() {
  echo -e "${GREEN}✅ $1${NC}"
}

print_error() {
  echo -e "${RED}❌ $1${NC}"
}

print_warning() {
  echo -e "${YELLOW}⚠️  $1${NC}"
}

print_info() {
  echo -e "${BLUE}ℹ️  $1${NC}"
}

load_env() {
  if [[ ! -f "$ENV_FILE" ]]; then
    print_error "Missing .env.local file"
    exit 1
  fi

  set -a
  source "$ENV_FILE"
  set +a

  print_success "Environment loaded"
}

ensure_harbor_secret() {
  print_header "Checking Harbor ImagePullSecret"

  if kubectl -n "$AIRFLOW_NAMESPACE" get secret harbor-creds &>/dev/null; then
    print_success "harbor-creds secret exists"
    return 0
  fi

  print_warning "harbor-creds secret not found, creating it..."

  if [[ -z "${HARBOR_URL:-}" ]] || [[ -z "${HARBOR_USER:-}" ]] || [[ -z "${HARBOR_ADMIN_PASSWORD:-}" ]]; then
    print_error "Harbor credentials not configured in .env.local"
    print_info "Required: HARBOR_URL, HARBOR_USER, HARBOR_ADMIN_PASSWORD"
    exit 1
  fi

  kubectl -n "$AIRFLOW_NAMESPACE" create secret docker-registry harbor-creds \
    --docker-server="$HARBOR_URL" \
    --docker-username="$HARBOR_USER" \
    --docker-password="$HARBOR_ADMIN_PASSWORD"

  print_success "Created harbor-creds secret"
  echo ""
}

patch_deployment_image_pull_secret() {
  local deployment_name="$1"

  print_info "Patching deployment: $deployment_name"

  # Check if deployment exists
  if ! kubectl -n "$AIRFLOW_NAMESPACE" get deployment "$deployment_name" &>/dev/null; then
    print_warning "Deployment $deployment_name not found, skipping"
    return 1
  fi

  # Check if imagePullSecrets already exists
  local has_secret=$(kubectl -n "$AIRFLOW_NAMESPACE" get deployment "$deployment_name" \
    -o jsonpath='{.spec.template.spec.imagePullSecrets[*].name}' | grep -c "harbor-creds" || true)

  if [[ $has_secret -gt 0 ]]; then
    print_success "imagePullSecrets already configured for $deployment_name"
    return 0
  fi

  # Add imagePullSecrets
  if kubectl -n "$AIRFLOW_NAMESPACE" patch deployment "$deployment_name" --type=strategic -p '{
    "spec": {
      "template": {
        "spec": {
          "imagePullSecrets": [
            {"name": "harbor-creds"}
          ]
        }
      }
    }
  }'; then
    print_success "Added imagePullSecrets to $deployment_name"
    return 0
  else
    print_error "Failed to patch $deployment_name"
    return 1
  fi
}

patch_all_deployments() {
  print_header "Patching Airflow Deployments"

  local deployments=(
    "${AIRFLOW_RELEASE}-scheduler"
    "${AIRFLOW_RELEASE}-worker"
    "${AIRFLOW_RELEASE}-dag-processor"
    "${AIRFLOW_RELEASE}-api-server"
    "${AIRFLOW_RELEASE}-webserver"
    "${AIRFLOW_RELEASE}-triggerer"
  )

  local patched=0
  local skipped=0

  for deployment in "${deployments[@]}"; do
    if patch_deployment_image_pull_secret "$deployment"; then
      patched=$((patched + 1))
    else
      skipped=$((skipped + 1))
    fi
  done

  echo ""
  print_success "Patched $patched deployment(s), skipped $skipped"
  echo ""
}

print_summary() {
  print_header "Summary"

  print_success "ImagePullSecrets have been added to Airflow deployments"
  echo ""
  print_info "Deployments will automatically restart to apply changes"
  print_info "Monitor with: kubectl -n $AIRFLOW_NAMESPACE get pods -w"
  echo ""
  print_info "Verify imagePullSecrets:"
  echo "  kubectl -n $AIRFLOW_NAMESPACE get deployment ${AIRFLOW_RELEASE}-scheduler -o jsonpath='{.spec.template.spec.imagePullSecrets}'"
  echo ""
}

main() {
  print_header "Patch Airflow ImagePullSecrets"
  echo ""

  load_env
  ensure_harbor_secret
  patch_all_deployments
  print_summary
}

# Run main
main "$@"
