#!/bin/bash
# Git-Sync Removal: Remove git-sync sidecars and cleanup resources
set -euo pipefail 2>/dev/null || set -eo pipefail


APP_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ENV_FILE="${APP_DIR}/.env.local"
VALUES_DIR="${APP_DIR}/values"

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
}


remove_git_sync_container() {
  local deployment_name="$1"

  print_info "Checking deployment: $deployment_name"

  # Check if deployment exists
  if ! kubectl -n "$AIRFLOW_NAMESPACE" get deployment "$deployment_name" &>/dev/null; then
    print_warning "Deployment $deployment_name not found, skipping"
    return 1
  fi

  # Check if git-sync container exists
  local has_git_sync=$(kubectl -n "$AIRFLOW_NAMESPACE" get deployment "$deployment_name" \
    -o jsonpath='{.spec.template.spec.containers[*].name}' | grep -c "git-sync" || true)

  if [[ $has_git_sync -eq 0 ]]; then
    print_info "No git-sync container found in $deployment_name"
    return 1
  fi

  # Find and remove git-sync container
  local container_count=$(kubectl -n "$AIRFLOW_NAMESPACE" get deployment "$deployment_name" \
    -o jsonpath='{.spec.template.spec.containers}' | jq '. | length')

  for ((i=container_count-1; i>=0; i--)); do
    local container_name=$(kubectl -n "$AIRFLOW_NAMESPACE" get deployment "$deployment_name" \
      -o jsonpath="{.spec.template.spec.containers[$i].name}")

    if [[ "$container_name" == "git-sync" ]]; then
      print_info "Removing git-sync container from $deployment_name..."
      kubectl -n "$AIRFLOW_NAMESPACE" patch deployment "$deployment_name" --type=json \
        -p="[{\"op\": \"remove\", \"path\": \"/spec/template/spec/containers/$i\"}]"
      print_success "Removed git-sync container"
      break
    fi
  done

  # Remove dags-data volume mount from Airflow container
  print_info "Removing dags-data volume mount from Airflow container..."

  local airflow_container_index=$(kubectl -n "$AIRFLOW_NAMESPACE" get deployment "$deployment_name" \
    -o json | jq '.spec.template.spec.containers | map(.name) | to_entries | .[] | select(.value != "git-sync" and .value != "scheduler-log-groomer" and .value != "worker-log-groomer" and .value != "dag-processor-log-groomer") | .key' | head -1)

  if [[ -n "$airflow_container_index" ]]; then
    # Get volume mounts and find dags-data index
    local volume_mounts=$(kubectl -n "$AIRFLOW_NAMESPACE" get deployment "$deployment_name" \
      -o json | jq ".spec.template.spec.containers[$airflow_container_index].volumeMounts")

    local dags_mount_index=$(echo "$volume_mounts" | jq 'to_entries | .[] | select(.value.name == "dags-data") | .key')

    if [[ -n "$dags_mount_index" ]]; then
      kubectl -n "$AIRFLOW_NAMESPACE" patch deployment "$deployment_name" --type=json \
        -p="[{\"op\": \"remove\", \"path\": \"/spec/template/spec/containers/$airflow_container_index/volumeMounts/$dags_mount_index\"}]" 2>/dev/null || true
      print_success "Removed dags-data volume mount"
    fi

    # Remove AIRFLOW__CORE__DAGS_FOLDER environment variable if it was set
    print_info "Removing AIRFLOW__CORE__DAGS_FOLDER environment variable..."
    local env_vars=$(kubectl -n "$AIRFLOW_NAMESPACE" get deployment "$deployment_name" \
      -o json | jq ".spec.template.spec.containers[$airflow_container_index].env")

    local dags_folder_env_index=$(echo "$env_vars" | jq 'to_entries | .[] | select(.value.name == "AIRFLOW__CORE__DAGS_FOLDER") | .key')

    if [[ -n "$dags_folder_env_index" ]]; then
      kubectl -n "$AIRFLOW_NAMESPACE" patch deployment "$deployment_name" --type=json \
        -p="[{\"op\": \"remove\", \"path\": \"/spec/template/spec/containers/$airflow_container_index/env/$dags_folder_env_index\"}]" 2>/dev/null || true
      print_success "Removed AIRFLOW__CORE__DAGS_FOLDER environment variable"
    fi
  fi

  # Remove shared volumes (dags-data, git-tmp, git-ssh-secret)
  print_info "Removing git-sync volumes..."

  local volumes=$(kubectl -n "$AIRFLOW_NAMESPACE" get deployment "$deployment_name" \
    -o json | jq '.spec.template.spec.volumes')

  for volume_name in "git-ssh-secret" "git-tmp" "dags-data"; do
    local volume_index=$(echo "$volumes" | jq "to_entries | .[] | select(.value.name == \"$volume_name\") | .key")

    if [[ -n "$volume_index" ]]; then
      kubectl -n "$AIRFLOW_NAMESPACE" patch deployment "$deployment_name" --type=json \
        -p="[{\"op\": \"remove\", \"path\": \"/spec/template/spec/volumes/$volume_index\"}]" 2>/dev/null || true
      print_success "Removed volume: $volume_name"
      # Re-fetch volumes after each removal since indices change
      volumes=$(kubectl -n "$AIRFLOW_NAMESPACE" get deployment "$deployment_name" \
        -o json | jq '.spec.template.spec.volumes')
    fi
  done

  echo ""
  return 0
}

remove_secrets() {
  print_header "Removing Git-Sync Secrets"

  local secrets=("${GIT_SYNC_SSH_SECRET_NAME:-airflow-git-ssh-key}" "${GIT_SYNC_CREDS_SECRET_NAME:-airflow-git-credentials}")
  local removed=0

  for secret in "${secrets[@]}"; do
    if kubectl -n "$AIRFLOW_NAMESPACE" get secret "$secret" &>/dev/null; then
      kubectl -n "$AIRFLOW_NAMESPACE" delete secret "$secret"
      print_success "Removed secret: $secret"
      removed=$((removed + 1))
    else
      print_info "Secret not found: $secret"
    fi
  done

  if [[ $removed -eq 0 ]]; then
    print_info "No git-sync secrets to remove"
  fi

  echo ""
}

remove_rendered_files() {
  print_header "Removing Rendered Configuration Files"

  local rendered_file="${VALUES_DIR}/git-sync-patch.rendered.yaml"

  if [[ -f "$rendered_file" ]]; then
    rm -f "$rendered_file"
    print_success "Removed: git-sync-patch.rendered.yaml"
  else
    print_info "No rendered files to remove"
  fi

  echo ""
}


restart_deployment() {
  local deployment_name="$1"

  if kubectl -n "$AIRFLOW_NAMESPACE" get deployment "$deployment_name" &>/dev/null; then
    print_info "Restarting deployment: $deployment_name"
    kubectl -n "$AIRFLOW_NAMESPACE" rollout restart deployment "$deployment_name"
  fi
}

wait_for_rollout() {
  local deployment_name="$1"

  if kubectl -n "$AIRFLOW_NAMESPACE" get deployment "$deployment_name" &>/dev/null; then
    print_info "Waiting for $deployment_name rollout..."
    if kubectl -n "$AIRFLOW_NAMESPACE" rollout status deployment "$deployment_name" --timeout=300s; then
      print_success "$deployment_name rolled out successfully"
    else
      print_warning "$deployment_name rollout timed out or failed"
    fi
    echo ""
  fi
}


remove_git_sync() {
  print_header "Removing Git-Sync from Airflow Deployments"

  # Define components to check
  local deployments=("${AIRFLOW_RELEASE}-scheduler" "${AIRFLOW_RELEASE}-worker" "${AIRFLOW_RELEASE}-dag-processor" "${AIRFLOW_RELEASE}-api-server")

  # Track deployments that had git-sync removed
  REMOVED_DEPLOYMENTS=()

  # Remove git-sync from each deployment
  for deployment in "${deployments[@]}"; do
    if remove_git_sync_container "$deployment"; then
      REMOVED_DEPLOYMENTS+=("$deployment")
    fi
  done

  if [[ ${#REMOVED_DEPLOYMENTS[@]} -eq 0 ]]; then
    print_warning "No git-sync containers found to remove"
    return 0
  fi

  print_success "Removed git-sync from ${#REMOVED_DEPLOYMENTS[@]} deployment(s)"
  echo ""
}

restart_deployments() {
  print_header "Restarting Deployments"

  if [[ ${#REMOVED_DEPLOYMENTS[@]} -eq 0 ]]; then
    print_info "No deployments to restart"
    return 0
  fi

  for deployment in "${REMOVED_DEPLOYMENTS[@]}"; do
    restart_deployment "$deployment"
  done

  echo ""
}

wait_for_rollouts() {
  print_header "Waiting for Rollouts"

  if [[ ${#REMOVED_DEPLOYMENTS[@]} -eq 0 ]]; then
    print_info "No deployments to wait for"
    return 0
  fi

  for deployment in "${REMOVED_DEPLOYMENTS[@]}"; do
    wait_for_rollout "$deployment"
  done
}


print_final_summary() {
  print_header "Removal Complete"

  print_success "Git-sync has been removed from Airflow!"
  echo ""

  print_info "What was removed:"
  echo "  ✓ Git-sync sidecar containers"
  echo "  ✓ Shared volumes (dags-data, git-tmp)"
  echo "  ✓ Volume mounts from Airflow containers"
  echo "  ✓ Kubernetes secrets (if any)"
  echo "  ✓ Rendered configuration files"
  echo ""

  print_info "Next steps:"
  echo "  1. Verify Airflow is running normally:"
  echo "     kubectl -n $AIRFLOW_NAMESPACE get pods"
  echo ""
  echo "  2. Check Airflow UI:"
  echo "     ${AIRFLOW_URL}"
  echo ""
  echo "  3. To re-install git-sync:"
  echo "     ./scripts/10-prep-git-sync.sh"
  echo "     ./scripts/20-install-git-sync.sh"
  echo ""
}


confirm_removal() {
  # Skip confirmation if -y or --yes flag is provided
  if [[ "${1:-}" == "-y" ]] || [[ "${1:-}" == "--yes" ]]; then
    return 0
  fi

  print_header "Git-Sync Removal Confirmation"
  echo ""
  print_warning "This will remove git-sync sidecars from Airflow deployments."
  print_info "Airflow will continue running but will no longer sync DAGs from Git."
  echo ""

  read -p "Are you sure you want to proceed? (yes/no): " confirmation

  if [[ "$confirmation" != "yes" ]]; then
    print_info "Removal cancelled by user"
    exit 0
  fi

  echo ""
}


main() {
  print_header "Git-Sync Removal for Airflow"
  echo ""

  load_env
  confirm_removal "$@"

  remove_git_sync
  remove_secrets
  remove_rendered_files

  restart_deployments
  wait_for_rollouts

  print_final_summary
}

# Run main
main "$@"
