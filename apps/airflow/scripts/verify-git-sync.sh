#!/bin/bash
# =============================================================================
# Git-Sync Verification Script
# =============================================================================
# Quick verification script to check if git-sync is working correctly
# =============================================================================

set -euo pipefail

# Load environment
APP_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ENV_FILE="${APP_DIR}/.env.local"

if [[ -f "$ENV_FILE" ]]; then
  set -a
  source "$ENV_FILE"
  set +a
fi

NAMESPACE="${AIRFLOW_NAMESPACE:-airflow}"
RELEASE="${AIRFLOW_RELEASE:-airflow}"

# Colors
GREEN='\033[0;32m'
RED='\033[0;31m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m'

APP_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ENV_FILE="${APP_DIR}/.env.local"

[[ -f "$ENV_FILE" ]] && { set -a; source "$ENV_FILE"; set +a; }

NAMESPACE="${AIRFLOW_NAMESPACE:-airflow}"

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

check_component() {
  local component="$1"
  local deployment="$2"

  echo ""
  print_header "Checking $component"

  # Check if deployment exists
  if ! kubectl -n "$NAMESPACE" get deployment "$deployment" &>/dev/null; then
    print_warning "Deployment $deployment not found"
    return 1
  fi

  # Check if pods are running
  local pods=$(kubectl -n "$NAMESPACE" get pods -l component="$component" -o name 2>/dev/null | wc -l)
  if [[ $pods -eq 0 ]]; then
    print_error "No running pods found for $component"
    return 1
  fi
  print_success "Found $pods running pod(s)"

  # Get first pod
  local pod=$(kubectl -n "$NAMESPACE" get pods -l component="$component" -o name 2>/dev/null | head -1)

  # Check git-sync container exists
  if ! kubectl -n "$NAMESPACE" get "$pod" -o jsonpath='{.spec.containers[*].name}' | grep -q git-sync; then
    print_error "git-sync container not found in $pod"
    return 1
  fi
  print_success "git-sync container exists"

  # Check git-sync is running
  local git_sync_status=$(kubectl -n "$NAMESPACE" get "$pod" -o jsonpath='{.status.containerStatuses[?(@.name=="git-sync")].ready}' 2>/dev/null)
  if [[ "$git_sync_status" != "true" ]]; then
    print_error "git-sync container is not ready"
    kubectl -n "$NAMESPACE" logs "$pod" -c git-sync --tail=10
    return 1
  fi
  print_success "git-sync container is ready"

  # Check volume mount
  if ! kubectl -n "$NAMESPACE" exec "$pod" -- ls /git/dags &>/dev/null; then
    print_error "git-sync volume not mounted at /git/dags"
    return 1
  fi
  print_success "git-sync volume mounted at /git/dags"

  # Check DAGs directory in Airflow container
  if ! kubectl -n "$NAMESPACE" exec "$pod" -- ls /opt/airflow/dags &>/dev/null; then
    print_error "DAGs directory not accessible at /opt/airflow/dags"
    return 1
  fi
  print_success "DAGs directory accessible at /opt/airflow/dags"

  # Count DAG files
  local dag_count=$(kubectl -n "$NAMESPACE" exec "$pod" -- sh -c "find /opt/airflow/dags -name '*.py' 2>/dev/null | wc -l" 2>/dev/null || echo 0)
  if [[ $dag_count -gt 0 ]]; then
    print_success "Found $dag_count DAG file(s)"
  else
    print_warning "No DAG files found (repo might be empty or still syncing)"
  fi

  # Show recent git-sync logs
  print_info "Recent git-sync logs:"
  kubectl -n "$NAMESPACE" logs "$pod" -c git-sync --tail=5 2>/dev/null | sed 's/^/  /'

  return 0
}

check_secrets() {
  print_header "Checking Secrets"

  local ssh_secret="${GIT_SYNC_SSH_SECRET_NAME:-${RELEASE}-git-ssh-key}"
  local https_secret="${GIT_SYNC_CREDS_SECRET_NAME:-${RELEASE}-git-credentials}"

  if kubectl -n "$NAMESPACE" get secret "$ssh_secret" &>/dev/null; then
    print_success "SSH key secret exists: $ssh_secret"
  elif kubectl -n "$NAMESPACE" get secret "$https_secret" &>/dev/null; then
    print_success "HTTPS credentials secret exists: $https_secret"
  else
    print_error "No authentication secrets found"
    print_info "Expected: $ssh_secret or $https_secret"
    return 1
  fi
}

show_summary() {
  print_header "Summary"

  local total_dags=0
  local components=("scheduler" "worker" "dag-processor" "webserver")

  for comp in "${components[@]}"; do
    local pod=$(kubectl -n "$NAMESPACE" get pods -l component="$comp" -o name 2>/dev/null | head -1)
    if [[ -n "$pod" ]]; then
      local count=$(kubectl -n "$NAMESPACE" exec "$pod" -- sh -c "find /opt/airflow/dags -name '*.py' 2>/dev/null | wc -l" 2>/dev/null || echo 0)
      echo "  $comp: $count DAG file(s)"
      total_dags=$count
    fi
  done

  echo ""
  if [[ $total_dags -gt 0 ]]; then
    print_success "Git-sync is working! Total DAG files: $total_dags"
  else
    print_warning "Git-sync is running but no DAG files found yet"
    print_info "This is normal if:"
    print_info "  - Repository is empty"
    print_info "  - First sync is still in progress"
    print_info "  - Wrong GIT_SYNC_SUBPATH configured"
  fi

  echo ""
  print_info "Useful commands:"
  echo "  # View git-sync logs:"
  echo "  kubectl -n $NAMESPACE logs -l component=scheduler -c git-sync -f"
  echo ""
  echo "  # List DAG files:"
  echo "  kubectl -n $NAMESPACE exec deploy/${RELEASE}-scheduler -- ls -la /opt/airflow/dags/"
  echo ""
  echo "  # Check git-sync status:"
  echo "  kubectl -n $NAMESPACE exec deploy/${RELEASE}-scheduler -c git-sync -- ls -la /git/"
}

main() {
  print_header "Git-Sync Verification Tool"
  echo ""

  check_secrets

  local components=(
    "scheduler:${RELEASE}-scheduler"
    "worker:${RELEASE}-worker"
    "dag-processor:${RELEASE}-dag-processor"
    "api-server:${RELEASE}-api-server"
  )

  local failed=0
  for comp_deploy in "${components[@]}"; do
    IFS=':' read -r comp deploy <<< "$comp_deploy"
    if ! check_component "$comp" "$deploy"; then
      failed=$((failed + 1))
    fi
  done

  echo ""
  show_summary

  echo ""
  if [[ $failed -eq 0 ]]; then
    print_success "All checks passed! 🎉"
    exit 0
  else
    print_error "$failed component(s) failed verification"
    exit 1
  fi
}

main "$@"
