#!/bin/bash
# Git-Sync Installation: Patch Airflow deployments with git-sync sidecars
set -euo pipefail


APP_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ENV_FILE="${APP_DIR}/.env.local"
VALUES_DIR="${APP_DIR}/values"
PATCH_VALUES_RENDERED="${VALUES_DIR}/git-sync-patch.rendered.yaml"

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

  # Set defaults for secret names if not set
  export GIT_SYNC_SSH_SECRET_NAME="${GIT_SYNC_SSH_SECRET_NAME:-${AIRFLOW_RELEASE}-git-ssh-key}"
  export GIT_SYNC_CREDS_SECRET_NAME="${GIT_SYNC_CREDS_SECRET_NAME:-${AIRFLOW_RELEASE}-git-credentials}"
}


check_prep_completed() {
  print_header "Checking Prerequisites"

  if [[ ! -f "$PATCH_VALUES_RENDERED" ]]; then
    print_error "Rendered patch values not found: $PATCH_VALUES_RENDERED"
    print_info "Run preparation first: ./scripts/10-prep-git-sync.sh"
    return 1
  fi

  print_success "Rendered patch values found"
  echo ""
}


# Generate git-sync container spec from rendered values
get_git_sync_container_spec() {
  local auth_env=""
  local auth_volume_mount=""

  # Determine authentication method
  if [[ "${GIT_SYNC_SSH_ENABLED:-false}" == "true" ]]; then
    auth_env="
        - name: GITSYNC_SSH
          value: \"true\"
        - name: GIT_SSH_KEY_FILE
          value: \"/etc/git-secret/ssh\"
        - name: GIT_KNOWN_HOSTS
          value: \"false\"
        - name: GIT_SSH_KNOWN_HOSTS_FILE
          value: \"/etc/git-secret/known_hosts\""
    auth_volume_mount="
        - name: git-ssh-secret
          mountPath: /etc/git-secret
          readOnly: true"
  elif [[ "${GIT_SYNC_HTTPS_ENABLED:-false}" == "true" ]]; then
    auth_env="
        - name: GITSYNC_USERNAME
          valueFrom:
            secretKeyRef:
              name: ${GIT_SYNC_CREDS_SECRET_NAME}
              key: username
        - name: GITSYNC_PASSWORD
          valueFrom:
            secretKeyRef:
              name: ${GIT_SYNC_CREDS_SECRET_NAME}
              key: password"
  fi

  cat <<EOF
      - name: git-sync
        image: ${HARBOR_URL}/${HARBOR_PROJECT}/git-sync:${GIT_SYNC_TAG}
        imagePullPolicy: IfNotPresent
        env:
        - name: GITSYNC_REPO
          value: "${GIT_SYNC_REPO}"
        - name: GITSYNC_REF
          value: "${GIT_SYNC_BRANCH}"
        - name: GITSYNC_ROOT
          value: "/git"
        - name: GITSYNC_LINK
          value: "dags"
        - name: GITSYNC_PERIOD
          value: "${GIT_SYNC_WAIT}"
        - name: GITSYNC_DEPTH
          value: "${GIT_SYNC_DEPTH}"
        - name: GITSYNC_MAX_FAILURES
          value: "${GIT_SYNC_MAX_FAILURES}"
        - name: GITSYNC_SUBMODULES
          value: "off"
        - name: GITSYNC_ADD_USER
          value: "true"
        - name: GITSYNC_VERBOSE
          value: "${GIT_SYNC_VERBOSE}"
        - name: GIT_SSL_NO_VERIFY
          value: "${GIT_SSL_NO_VERIFY:-false}"${auth_env}
        volumeMounts:
        - name: dags-data
          mountPath: /git
        - name: git-tmp
          mountPath: /tmp${auth_volume_mount}
        resources:
          requests:
            cpu: ${GIT_SYNC_CPU_REQUEST:-50m}
            memory: ${GIT_SYNC_MEMORY_REQUEST:-64Mi}
          limits:
            cpu: ${GIT_SYNC_CPU_LIMIT:-100m}
            memory: ${GIT_SYNC_MEMORY_LIMIT:-128Mi}
        securityContext:
          runAsUser: 65533
          runAsGroup: 65533
          runAsNonRoot: true
          allowPrivilegeEscalation: false
          readOnlyRootFilesystem: true
          capabilities:
            drop:
              - ALL
EOF
}

# Get shared volume spec
get_shared_volume_spec() {
  local auth_volume=""

  if [[ "${GIT_SYNC_SSH_ENABLED:-false}" == "true" ]]; then
    auth_volume="
      - name: git-ssh-secret
        secret:
          secretName: ${GIT_SYNC_SSH_SECRET_NAME}
          defaultMode: 0400"
  elif [[ "${GIT_SYNC_HTTPS_ENABLED:-false}" == "true" ]]; then
    # HTTPS credentials are injected via env vars from secret, no volume needed
    auth_volume=""
  fi

  cat <<EOF
      - name: dags-data
        emptyDir: {}
      - name: git-tmp
        emptyDir: {}${auth_volume}
EOF
}

# Get DAGs volume mount for Airflow container
get_dags_volume_mount() {
  cat <<EOF
        - name: dags-data
          mountPath: /opt/airflow/dags
          readOnly: true
EOF
}


ensure_image_pull_secret() {
  print_info "Ensuring Harbor imagePullSecret exists..."

  if ! kubectl -n "$AIRFLOW_NAMESPACE" get secret harbor-creds &>/dev/null; then
    print_warning "harbor-creds secret not found, creating it..."

    if [[ -z "${HARBOR_URL:-}" ]] || [[ -z "${HARBOR_USER:-}" ]] || [[ -z "${HARBOR_ADMIN_PASSWORD:-}" ]]; then
      print_error "Harbor credentials not configured in .env.local"
      print_info "Required: HARBOR_URL, HARBOR_USER, HARBOR_ADMIN_PASSWORD"
      return 1
    fi

    kubectl -n "$AIRFLOW_NAMESPACE" create secret docker-registry harbor-creds \
      --docker-server="$HARBOR_URL" \
      --docker-username="$HARBOR_USER" \
      --docker-password="$HARBOR_ADMIN_PASSWORD"

    print_success "Created harbor-creds secret"
  else
    print_success "harbor-creds secret exists"
  fi
  echo ""
}

add_image_pull_secret_to_deployment() {
  local deployment_name="$1"

  print_info "Adding imagePullSecrets to $deployment_name..."

  # Check if imagePullSecrets already exists
  local has_secret=$(kubectl -n "$AIRFLOW_NAMESPACE" get deployment "$deployment_name" \
    -o jsonpath='{.spec.template.spec.imagePullSecrets[*].name}' | grep -c "harbor-creds" || true)

  if [[ $has_secret -gt 0 ]]; then
    print_info "imagePullSecrets already configured"
    return 0
  fi

  # Add imagePullSecrets
  kubectl -n "$AIRFLOW_NAMESPACE" patch deployment "$deployment_name" --type=strategic -p '{
    "spec": {
      "template": {
        "spec": {
          "imagePullSecrets": [
            {"name": "harbor-creds"}
          ]
        }
      }
    }
  }'

  print_success "Added imagePullSecrets to $deployment_name"
}

patch_deployment() {
  local deployment_name="$1"
  local component_name="$2"

  print_info "Patching deployment: $deployment_name"

  # Check if deployment exists
  if ! kubectl -n "$AIRFLOW_NAMESPACE" get deployment "$deployment_name" &>/dev/null; then
    print_warning "Deployment $deployment_name not found, skipping"
    return 1
  fi

  # Ensure imagePullSecrets is configured
  add_image_pull_secret_to_deployment "$deployment_name"

  # Check if git-sync container already exists
  local has_git_sync=$(kubectl -n "$AIRFLOW_NAMESPACE" get deployment "$deployment_name" \
    -o jsonpath='{.spec.template.spec.containers[*].name}' | grep -c "git-sync" || true)

  if [[ $has_git_sync -gt 0 ]]; then
    print_warning "git-sync already exists in $deployment_name, removing first..."

    # Remove existing git-sync container
    local container_count=$(kubectl -n "$AIRFLOW_NAMESPACE" get deployment "$deployment_name" \
      -o jsonpath='{.spec.template.spec.containers}' | jq '. | length')

    for ((i=container_count-1; i>=0; i--)); do
      local container_name=$(kubectl -n "$AIRFLOW_NAMESPACE" get deployment "$deployment_name" \
        -o jsonpath="{.spec.template.spec.containers[$i].name}")

      if [[ "$container_name" == "git-sync" ]]; then
        kubectl -n "$AIRFLOW_NAMESPACE" patch deployment "$deployment_name" --type=json \
          -p="[{\"op\": \"remove\", \"path\": \"/spec/template/spec/containers/$i\"}]" 2>/dev/null || true
        sleep 2
        break
      fi
    done
  fi

  # Create temporary patch file
  local patch_file=$(mktemp)
  cat > "$patch_file" <<EOF
spec:
  template:
    spec:
      volumes:
$(get_shared_volume_spec)
      containers:
$(get_git_sync_container_spec)
EOF

  # Apply the patch
  if kubectl -n "$AIRFLOW_NAMESPACE" patch deployment "$deployment_name" \
    --type=strategic --patch "$(cat $patch_file)"; then
    print_success "Patched $deployment_name with git-sync sidecar"
  else
    print_error "Failed to patch $deployment_name"
    rm -f "$patch_file"
    return 1
  fi

  rm -f "$patch_file"

  # Add DAGs volume mount to Airflow container (not git-sync container)
  print_info "Adding DAGs volume mount to Airflow container..."

  # Find the index of the Airflow container (not git-sync)
  local container_index=$(kubectl -n "$AIRFLOW_NAMESPACE" get deployment "$deployment_name" \
    -o json | jq '.spec.template.spec.containers | map(.name) | to_entries | .[] | select(.value != "git-sync" and .value != "scheduler-log-groomer" and .value != "worker-log-groomer") | .key' | head -1)

  if [[ -z "$container_index" ]]; then
    print_error "Could not find Airflow container"
    return 1
  fi

  # Check if volume mount already exists and remove it to recreate without subPath
  local mount_index=$(kubectl -n "$AIRFLOW_NAMESPACE" get deployment "$deployment_name" \
    -o json | jq ".spec.template.spec.containers[$container_index].volumeMounts | map(.name) | index(\"dags-data\")")

  if [[ "$mount_index" != "null" ]] && [[ -n "$mount_index" ]]; then
    print_info "Removing existing dags-data mount to recreate without subPath..."
    kubectl -n "$AIRFLOW_NAMESPACE" patch deployment "$deployment_name" --type=json -p="[
      {\"op\": \"remove\", \"path\": \"/spec/template/spec/containers/$container_index/volumeMounts/$mount_index\"}
    ]" 2>/dev/null
    sleep 2
  fi

  # Add mount without subPath (subPath doesn't work with git-sync symlinks)
  kubectl -n "$AIRFLOW_NAMESPACE" patch deployment "$deployment_name" --type=json -p="[
    {
      \"op\": \"add\",
      \"path\": \"/spec/template/spec/containers/$container_index/volumeMounts/-\",
      \"value\": {
        \"name\": \"dags-data\",
        \"mountPath\": \"/opt/airflow/dags\",
        \"readOnly\": true
      }
    }
  ]" 2>/dev/null && print_success "Added DAGs volume mount (without subPath)" || print_warning "Failed to add volume mount"

  # Set AIRFLOW__CORE__DAGS_FOLDER environment variable to point to the symlinked directory
  # This avoids the .worktrees directory issue by pointing directly to the synced DAGs
  # The path is /opt/airflow/dags/dags because:
  #   /opt/airflow/dags = git root (contains .git, .worktrees, and 'dags' symlink)
  #   /opt/airflow/dags/dags = follows the 'dags' symlink to the actual worktree
  print_info "Setting AIRFLOW__CORE__DAGS_FOLDER=/opt/airflow/dags/dags..."

  local has_dags_folder_env=$(kubectl -n "$AIRFLOW_NAMESPACE" get deployment "$deployment_name" \
    -o jsonpath="{.spec.template.spec.containers[$container_index].env[?(@.name=='AIRFLOW__CORE__DAGS_FOLDER')].name}" || echo "")

  if [[ -z "$has_dags_folder_env" ]]; then
    kubectl -n "$AIRFLOW_NAMESPACE" patch deployment "$deployment_name" --type=json -p="[
      {
        \"op\": \"add\",
        \"path\": \"/spec/template/spec/containers/$container_index/env/-\",
        \"value\": {
          \"name\": \"AIRFLOW__CORE__DAGS_FOLDER\",
          \"value\": \"/opt/airflow/dags/dags\"
        }
      }
    ]" 2>/dev/null && print_success "Set AIRFLOW__CORE__DAGS_FOLDER environment variable" || print_warning "Failed to set environment variable"
  else
    print_success "AIRFLOW__CORE__DAGS_FOLDER already set"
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


install_git_sync() {
  print_header "Installing Git-Sync Sidecars"

  # Define components to patch
  local -A components=(
    ["${AIRFLOW_RELEASE}-scheduler"]="scheduler"
    ["${AIRFLOW_RELEASE}-worker"]="worker"
    ["${AIRFLOW_RELEASE}-dag-processor"]="dag-processor"
    ["${AIRFLOW_RELEASE}-api-server"]="api-server"
  )

  # Track successfully patched deployments
  PATCHED_DEPLOYMENTS=()

  # Patch each deployment
  for deployment in "${!components[@]}"; do
    if patch_deployment "$deployment" "${components[$deployment]}"; then
      PATCHED_DEPLOYMENTS+=("$deployment")
    fi
  done

  if [[ ${#PATCHED_DEPLOYMENTS[@]} -eq 0 ]]; then
    print_warning "No deployments were patched"
    return 1
  fi

  print_success "Patched ${#PATCHED_DEPLOYMENTS[@]} deployment(s)"
  echo ""
}

restart_deployments() {
  print_header "Restarting Deployments"

  if [[ ${#PATCHED_DEPLOYMENTS[@]} -eq 0 ]]; then
    print_warning "No deployments to restart"
    return 0
  fi

  for deployment in "${PATCHED_DEPLOYMENTS[@]}"; do
    restart_deployment "$deployment"
  done

  echo ""
}

wait_for_rollouts() {
  print_header "Waiting for Rollouts"

  if [[ ${#PATCHED_DEPLOYMENTS[@]} -eq 0 ]]; then
    print_warning "No deployments to wait for"
    return 0
  fi

  for deployment in "${PATCHED_DEPLOYMENTS[@]}"; do
    wait_for_rollout "$deployment"
  done
}


print_final_summary() {
  print_header "Installation Complete"

  print_success "Git-sync sidecars successfully installed!"
  echo ""

  print_info "Next steps:"
  echo ""
  echo "  1. Verify git-sync is running:"
  echo "     kubectl -n $AIRFLOW_NAMESPACE get pods -l component=scheduler"
  echo ""
  echo "  2. Check git-sync logs:"
  echo "     kubectl -n $AIRFLOW_NAMESPACE logs -l component=scheduler -c git-sync --tail=50"
  echo ""
  echo "  3. Verify DAGs are syncing:"
  echo "     kubectl -n $AIRFLOW_NAMESPACE exec deploy/${AIRFLOW_RELEASE}-scheduler -- ls -la /opt/airflow/dags/"
  echo ""
  echo "  4. Run verification script:"
  echo "     ./scripts/verify-git-sync.sh"
  echo ""
  echo "  5. Check Airflow UI:"
  echo "     ${AIRFLOW_URL}"
  echo ""
}


main() {
  print_header "Git-Sync Installation for Airflow"
  echo ""

  load_env

  # Auto-detect authentication method if not explicitly set
  if [[ -z "${GIT_SYNC_SSH_ENABLED:-}" ]] && [[ -z "${GIT_SYNC_HTTPS_ENABLED:-}" ]]; then
    # Check if HTTPS credentials secret exists
    if kubectl -n "$AIRFLOW_NAMESPACE" get secret "${GIT_SYNC_CREDS_SECRET_NAME}" &>/dev/null; then
      export GIT_SYNC_HTTPS_ENABLED=true
      print_info "Auto-detected HTTPS token authentication (credentials secret found)"
    # Check if SSH secret exists
    elif kubectl -n "$AIRFLOW_NAMESPACE" get secret "${GIT_SYNC_SSH_SECRET_NAME}" &>/dev/null; then
      export GIT_SYNC_SSH_ENABLED=true
      print_info "Auto-detected SSH authentication (SSH secret found)"
    else
      print_info "No authentication secrets found - using public repository mode"
    fi
    echo ""
  fi

  check_prep_completed
  ensure_image_pull_secret

  install_git_sync
  restart_deployments
  wait_for_rollouts

  print_final_summary
}

# Run main
main "$@"
