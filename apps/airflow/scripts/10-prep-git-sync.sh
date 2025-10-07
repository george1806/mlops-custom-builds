#!/bin/bash
# Git-Sync Preparation: Validate config, create secrets, render values
set -euo pipefail

APP_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ENV_FILE="${APP_DIR}/.env.local"
VALUES_DIR="${APP_DIR}/values"
PATCH_VALUES_TEMPLATE="${VALUES_DIR}/git-sync-patch.yaml"
PATCH_VALUES_RENDERED="${VALUES_DIR}/git-sync-patch.rendered.yaml"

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
  print_info "Loading environment from .env.local..."

  if [[ ! -f "$ENV_FILE" ]]; then
    print_error "Missing .env.local file"
    exit 1
  fi

  set -a
  source "$ENV_FILE"
  set +a

  print_success "Environment loaded"
}


validate_config() {
  print_header "Validating Git-Sync Configuration"

  local errors=0

  # Required variables
  if [[ -z "${GIT_SYNC_REPO:-}" ]]; then
    print_error "GIT_SYNC_REPO is not set"
    errors=$((errors + 1))
  else
    print_success "Repository: $GIT_SYNC_REPO"
  fi

  if [[ -z "${GIT_SYNC_BRANCH:-}" ]]; then
    print_warning "GIT_SYNC_BRANCH not set, defaulting to 'main'"
    export GIT_SYNC_BRANCH="main"
  else
    print_success "Branch: $GIT_SYNC_BRANCH"
  fi

  # Check authentication configuration
  local has_auth=false

  if [[ -n "${GIT_SYNC_SSH_KEY_PATH:-}" ]]; then
    if [[ -f "$GIT_SYNC_SSH_KEY_PATH" ]]; then
      print_success "SSH authentication configured"
      export GIT_SYNC_SSH_ENABLED=true
      export GIT_SYNC_HTTPS_ENABLED=false
      has_auth=true
    else
      print_error "SSH key not found: $GIT_SYNC_SSH_KEY_PATH"
      errors=$((errors + 1))
    fi
  elif [[ -n "${GIT_SYNC_PASSWORD:-}" ]]; then
    # Token authentication: PASSWORD is required, USERNAME is optional
    if [[ -n "${GIT_SYNC_USERNAME:-}" ]]; then
      print_success "HTTPS token authentication configured (token + username)"
    else
      print_success "HTTPS token authentication configured (token-only mode)"
    fi
    export GIT_SYNC_SSH_ENABLED=false
    export GIT_SYNC_HTTPS_ENABLED=true
    has_auth=true
  elif [[ -n "${GIT_SYNC_USERNAME:-}" ]]; then
    print_error "GIT_SYNC_USERNAME is set but GIT_SYNC_PASSWORD is missing"
    print_info "For HTTPS authentication, GIT_SYNC_PASSWORD (token) is required"
    errors=$((errors + 1))
  fi

  if [[ "$has_auth" == "false" ]]; then
    # Check if repo is public (starts with https://)
    if [[ "${GIT_SYNC_REPO}" =~ ^https:// ]]; then
      print_warning "No authentication configured - assuming public repository"
      export GIT_SYNC_SSH_ENABLED=false
      export GIT_SYNC_HTTPS_ENABLED=false
    else
      print_error "No authentication configured for private repository"
      print_info "Set GIT_SYNC_SSH_KEY_PATH or GIT_SYNC_PASSWORD (token) in .env.local"
      errors=$((errors + 1))
    fi
  fi

  # Check Harbor configuration
  if [[ -z "${HARBOR_URL:-}" ]] || [[ -z "${HARBOR_PROJECT:-}" ]]; then
    print_error "Harbor configuration missing (HARBOR_URL, HARBOR_PROJECT)"
    errors=$((errors + 1))
  else
    print_success "Harbor: ${HARBOR_URL}/${HARBOR_PROJECT}"
  fi

  # Check image tag
  if [[ -z "${GIT_SYNC_TAG:-}" ]]; then
    print_warning "GIT_SYNC_TAG not set, defaulting to 'v4.2.1'"
    export GIT_SYNC_TAG="v4.2.1"
  else
    print_success "Git-sync image tag: $GIT_SYNC_TAG"
  fi

  # Set defaults for optional variables
  export GIT_SYNC_WAIT="${GIT_SYNC_WAIT:-60s}"
  export GIT_SYNC_DEPTH="${GIT_SYNC_DEPTH:-1}"
  export GIT_SYNC_MAX_FAILURES="${GIT_SYNC_MAX_FAILURES:-0}"
  export GIT_SYNC_VERBOSE="${GIT_SYNC_VERBOSE:-1}"
  export GIT_SYNC_SUBPATH="${GIT_SYNC_SUBPATH:-}"
  export GIT_SSL_NO_VERIFY="${GIT_SSL_NO_VERIFY:-false}"

  export GIT_SYNC_CPU_REQUEST="${GIT_SYNC_CPU_REQUEST:-50m}"
  export GIT_SYNC_MEMORY_REQUEST="${GIT_SYNC_MEMORY_REQUEST:-64Mi}"
  export GIT_SYNC_CPU_LIMIT="${GIT_SYNC_CPU_LIMIT:-100m}"
  export GIT_SYNC_MEMORY_LIMIT="${GIT_SYNC_MEMORY_LIMIT:-128Mi}"

  if [[ $errors -gt 0 ]]; then
    echo ""
    print_error "Configuration validation failed with $errors error(s)"
    print_info "Please check .env.local and fix the issues above"
    return 1
  fi

  print_success "Configuration validation passed"
  echo ""
}


create_ssh_secret() {
  if [[ "${GIT_SYNC_SSH_ENABLED:-false}" != "true" ]]; then
    print_info "SSH authentication disabled, skipping SSH secret"
    return 0
  fi

  print_header "Creating SSH Secret"

  local key_path="$GIT_SYNC_SSH_KEY_PATH"

  if [[ ! -f "$key_path" ]]; then
    print_error "SSH key not found: $key_path"
    print_info "Run: ./scripts/setup-git-ssh.sh to generate SSH keys"
    return 1
  fi

  # Delete existing secret if it exists
  kubectl -n "$AIRFLOW_NAMESPACE" delete secret "$GIT_SYNC_SSH_SECRET_NAME" --ignore-not-found 2>/dev/null

  # Create new secret
  kubectl -n "$AIRFLOW_NAMESPACE" create secret generic "$GIT_SYNC_SSH_SECRET_NAME" \
    --from-file=ssh="$key_path" \
    --from-literal=known_hosts="${GIT_SYNC_KNOWN_HOSTS:-}"

  print_success "SSH secret created: $GIT_SYNC_SSH_SECRET_NAME"
  echo ""
}

create_https_secret() {
  if [[ "${GIT_SYNC_HTTPS_ENABLED:-false}" != "true" ]]; then
    print_info "HTTPS authentication disabled, skipping credentials secret"
    return 0
  fi

  print_header "Creating HTTPS Credentials Secret"

  # Check if password/token is provided
  if [[ -z "${GIT_SYNC_PASSWORD:-}" ]]; then
    print_error "GIT_SYNC_PASSWORD (Personal Access Token) is required for HTTPS authentication"
    return 1
  fi

  # Default username to token if not provided (token-only mode)
  local username="${GIT_SYNC_USERNAME:-${GIT_SYNC_PASSWORD}}"

  if [[ -z "${GIT_SYNC_USERNAME:-}" ]]; then
    print_info "Using token-only authentication (username defaults to token)"
  else
    print_info "Using token with username: ${GIT_SYNC_USERNAME}"
  fi

  # Delete existing secret if it exists
  kubectl -n "$AIRFLOW_NAMESPACE" delete secret "$GIT_SYNC_CREDS_SECRET_NAME" --ignore-not-found 2>/dev/null

  # Create new secret
  kubectl -n "$AIRFLOW_NAMESPACE" create secret generic "$GIT_SYNC_CREDS_SECRET_NAME" \
    --from-literal=username="${username}" \
    --from-literal=password="${GIT_SYNC_PASSWORD}"

  print_success "HTTPS credentials secret created: $GIT_SYNC_CREDS_SECRET_NAME"
  echo ""
}


render_patch_values() {
  print_header "Rendering Git-Sync Patch Values"

  if [[ ! -f "$PATCH_VALUES_TEMPLATE" ]]; then
    print_error "Template file not found: $PATCH_VALUES_TEMPLATE"
    return 1
  fi

  # Use envsubst to replace variables
  envsubst < "$PATCH_VALUES_TEMPLATE" > "$PATCH_VALUES_RENDERED"

  if [[ ! -f "$PATCH_VALUES_RENDERED" ]]; then
    print_error "Failed to render patch values file"
    return 1
  fi

  print_success "Rendered values to: $PATCH_VALUES_RENDERED"

  # Show some key configurations
  print_info "Configuration summary:"
  echo "  Repository: ${GIT_SYNC_REPO}"
  echo "  Branch: ${GIT_SYNC_BRANCH}"
  echo "  Image: ${HARBOR_URL}/${HARBOR_PROJECT}/git-sync:${GIT_SYNC_TAG}"
  echo "  Sync interval: ${GIT_SYNC_WAIT}"
  echo "  Auth method: $([ "${GIT_SYNC_SSH_ENABLED:-false}" == "true" ] && echo "SSH" || echo "HTTPS/Public")"
  echo ""
}


check_namespace() {
  print_header "Checking Kubernetes Namespace"

  if ! kubectl get namespace "$AIRFLOW_NAMESPACE" &>/dev/null; then
    print_error "Namespace '$AIRFLOW_NAMESPACE' does not exist"
    print_info "Create it with: kubectl create namespace $AIRFLOW_NAMESPACE"
    return 1
  fi

  print_success "Namespace '$AIRFLOW_NAMESPACE' exists"
  echo ""
}

check_airflow_deployments() {
  print_header "Checking Airflow Deployments"

  local deployments=("${AIRFLOW_RELEASE}-scheduler" "${AIRFLOW_RELEASE}-worker" "${AIRFLOW_RELEASE}-dag-processor" "${AIRFLOW_RELEASE}-api-server")
  local found=0

  for deployment in "${deployments[@]}"; do
    if kubectl -n "$AIRFLOW_NAMESPACE" get deployment "$deployment" &>/dev/null; then
      print_success "Found: $deployment"
      found=$((found + 1))
    else
      print_warning "Not found: $deployment (will be skipped)"
    fi
  done

  if [[ $found -eq 0 ]]; then
    print_error "No Airflow deployments found in namespace '$AIRFLOW_NAMESPACE'"
    print_info "Deploy Airflow first with: ./scripts/20-install.sh"
    return 1
  fi

  print_success "Found $found Airflow deployment(s)"
  echo ""
}


print_summary() {
  print_header "Preparation Summary"

  print_success "Git-sync preparation completed successfully"
  echo ""
  print_info "Next steps:"
  echo "  1. Review rendered configuration:"
  echo "     cat ${PATCH_VALUES_RENDERED}"
  echo ""
  echo "  2. Install git-sync sidecars:"
  echo "     ./scripts/20-install-git-sync.sh"
  echo ""
  echo "  3. Verify deployment:"
  echo "     ./scripts/verify-git-sync.sh"
  echo ""
}


main() {
  print_header "Git-Sync Preparation for Airflow"
  echo ""

  load_env
  validate_config
  check_namespace
  check_airflow_deployments

  # Auto-detect authentication method if not already set by validate_config
  if [[ -z "${GIT_SYNC_SSH_ENABLED:-}" ]] && [[ -z "${GIT_SYNC_HTTPS_ENABLED:-}" ]]; then
    if [[ -n "${GIT_SYNC_SSH_KEY_PATH:-}" ]] && [[ -f "${GIT_SYNC_SSH_KEY_PATH}" ]]; then
      export GIT_SYNC_SSH_ENABLED=true
      export GIT_SYNC_HTTPS_ENABLED=false
      print_info "Auto-detected SSH authentication (key file found)"
    elif [[ -n "${GIT_SYNC_PASSWORD:-}" ]]; then
      # Token authentication: only PASSWORD is required, USERNAME is optional
      export GIT_SYNC_SSH_ENABLED=false
      export GIT_SYNC_HTTPS_ENABLED=true
      if [[ -n "${GIT_SYNC_USERNAME:-}" ]]; then
        print_info "Auto-detected HTTPS token authentication (token + username)"
      else
        print_info "Auto-detected HTTPS token authentication (token-only mode)"
      fi
    else
      export GIT_SYNC_SSH_ENABLED=false
      export GIT_SYNC_HTTPS_ENABLED=false
      print_info "No authentication configured - using public repository mode"
    fi
  fi

  # Create secrets based on authentication method
  if [[ "${GIT_SYNC_SSH_ENABLED:-false}" == "true" ]]; then
    create_ssh_secret
  elif [[ "${GIT_SYNC_HTTPS_ENABLED:-false}" == "true" ]]; then
    create_https_secret
  fi

  # Render configuration
  render_patch_values

  print_summary
}

# Run main
main "$@"
