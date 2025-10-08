#!/bin/bash
# =============================================================================
# Setup SSH Authentication for Git-Sync
# =============================================================================
# This script helps set up SSH key authentication for git-sync in an
# air-gapped production environment.
#
# It will:
# 1. Generate SSH key pair (if needed)
# 2. Display public key for adding to git server
# 3. Get SSH host key from git server
# 4. Update .env.git-sync with correct values
# =============================================================================

set -euo pipefail

# Colors for output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m' # No Color

# Configuration
APP_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SSH_KEY_DIR="${HOME}/.ssh"
SSH_KEY_NAME="id_rsa_airflow_dags"
SSH_KEY_PATH="${SSH_KEY_DIR}/${SSH_KEY_NAME}"
ENV_FILE="${APP_DIR}/.env.local"

print_header() {
  echo -e "${BLUE}=======================================================================${NC}"
  echo -e "${BLUE}  $1${NC}"
  echo -e "${BLUE}=======================================================================${NC}"
  echo ""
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

# ============================ SSH Key Generation =============================

generate_ssh_key() {
  print_header "Step 1: SSH Key Generation"

  if [[ -f "$SSH_KEY_PATH" ]]; then
    print_warning "SSH key already exists at: $SSH_KEY_PATH"
    read -p "Do you want to use the existing key? (y/n): " -n 1 -r
    echo
    if [[ $REPLY =~ ^[Yy]$ ]]; then
      print_success "Using existing SSH key"
      return 0
    else
      print_info "Generating new SSH key (old key will be backed up)"
      mv "$SSH_KEY_PATH" "${SSH_KEY_PATH}.backup.$(date +%s)"
      mv "${SSH_KEY_PATH}.pub" "${SSH_KEY_PATH}.pub.backup.$(date +%s)" 2>/dev/null || true
    fi
  fi

  print_info "Generating SSH key pair for Airflow DAGs repository..."

  ssh-keygen -t rsa -b 4096 -f "$SSH_KEY_PATH" -C "airflow-dags-sync" -N ""

  print_success "SSH key pair generated at: $SSH_KEY_PATH"
  echo ""
}

display_public_key() {
  print_header "Step 2: Add Public Key to Git Server"

  print_info "Copy the following public key and add it to your git server:"
  print_info "(GitHub: Deploy Keys, GitLab: Deploy Keys, Gitea: Deploy Keys, etc.)"
  echo ""

  echo -e "${GREEN}--- BEGIN PUBLIC KEY ---${NC}"
  cat "${SSH_KEY_PATH}.pub"
  echo -e "${GREEN}--- END PUBLIC KEY ---${NC}"
  echo ""

  print_warning "Add this key to your git server before continuing!"
  echo ""
  read -p "Press Enter after you've added the public key to your git server..."
  echo ""
}

get_git_host_key() {
  print_header "Step 3: Get Git Server Host Key"

  read -p "Enter your git server hostname (e.g., github.com, gitserver.local): " git_host

  if [[ -z "$git_host" ]]; then
    print_error "Git server hostname cannot be empty"
    return 1
  fi

  print_info "Scanning SSH host keys from $git_host..."

  # Get SSH host keys
  local host_keys=$(ssh-keyscan -H "$git_host" 2>/dev/null)

  if [[ -z "$host_keys" ]]; then
    print_error "Could not retrieve host keys from $git_host"
    print_info "Make sure the git server is accessible and SSH port (22) is open"
    return 1
  fi

  print_success "Retrieved host keys from $git_host"
  echo ""
  echo -e "${GREEN}--- BEGIN HOST KEYS ---${NC}"
  echo "$host_keys"
  echo -e "${GREEN}--- END HOST KEYS ---${NC}"
  echo ""

  # Store for later use
  export GIT_HOST_KEYS="$host_keys"
  export GIT_HOST="$git_host"
}

test_git_connection() {
  print_header "Step 4: Test Git Connection"

  read -p "Enter your git repository URL (e.g., git@github.com:user/repo.git): " git_repo

  if [[ -z "$git_repo" ]]; then
    print_warning "Skipping connection test (no repository URL provided)"
    export GIT_REPO="$git_repo"
    return 0
  fi

  print_info "Testing SSH connection to git repository..."

  # Add host key to known_hosts temporarily
  mkdir -p ~/.ssh
  echo "$GIT_HOST_KEYS" >> ~/.ssh/known_hosts

  # Test git connection
  if GIT_SSH_COMMAND="ssh -i $SSH_KEY_PATH -o StrictHostKeyChecking=no" \
     git ls-remote "$git_repo" HEAD &>/dev/null; then
    print_success "Successfully connected to git repository!"
  else
    print_error "Could not connect to git repository"
    print_info "This might be because:"
    print_info "  1. Public key not added to git server yet"
    print_info "  2. Repository URL is incorrect"
    print_info "  3. Network connectivity issues"
    print_warning "You can still continue and fix this later"
  fi

  export GIT_REPO="$git_repo"
  echo ""
}

update_env_file() {
  print_header "Step 5: Update .env.local Configuration"

  # Check if env file exists
  if [[ ! -f "$ENV_FILE" ]]; then
    print_error "Configuration file not found: $ENV_FILE"
    print_info "Please ensure .env.local exists in apps/airflow/"
    return 1
  fi

  # Update values in .env.local
  print_info "Updating .env.local with generated values..."

  # Update SSH key path
  if [[ "$OSTYPE" == "darwin"* ]]; then
    # macOS
    sed -i '' "s|^GIT_SYNC_SSH_KEY_PATH=.*|GIT_SYNC_SSH_KEY_PATH=\"${SSH_KEY_PATH}\"|" "$ENV_FILE"
    sed -i '' "s|^GIT_SYNC_KNOWN_HOSTS=.*|GIT_SYNC_KNOWN_HOSTS=\"${GIT_HOST_KEYS}\"|" "$ENV_FILE"
    [[ -n "${GIT_REPO:-}" ]] && sed -i '' "s|^GIT_SYNC_REPO=.*|GIT_SYNC_REPO=\"${GIT_REPO}\"|" "$ENV_FILE"
  else
    # Linux
    sed -i "s|^GIT_SYNC_SSH_KEY_PATH=.*|GIT_SYNC_SSH_KEY_PATH=\"${SSH_KEY_PATH}\"|" "$ENV_FILE"
    sed -i "s|^GIT_SYNC_KNOWN_HOSTS=.*|GIT_SYNC_KNOWN_HOSTS=\"${GIT_HOST_KEYS}\"|" "$ENV_FILE"
    [[ -n "${GIT_REPO:-}" ]] && sed -i "s|^GIT_SYNC_REPO=.*|GIT_SYNC_REPO=\"${GIT_REPO}\"|" "$ENV_FILE"
  fi

  print_success "Updated .env.local configuration"
  echo ""
}

display_next_steps() {
  print_header "Setup Complete! 🎉"

  print_success "SSH authentication for git-sync has been configured"
  echo ""
  print_info "Next steps:"
  echo ""
  echo "  1. Review and edit .env.local if needed:"
  echo "     ${YELLOW}vim $ENV_FILE${NC}"
  echo ""
  echo "  2. Verify git-sync image in Harbor:"
  echo "     ${YELLOW}# Image: \${HARBOR_URL}/\${HARBOR_PROJECT}/git-sync:\${GIT_SYNC_TAG}${NC}"
  echo ""
  echo "  3. Prepare and install git-sync:"
  echo "     ${YELLOW}./apps/airflow/scripts/10-prep-git-sync.sh${NC}"
  echo "     ${YELLOW}./apps/airflow/scripts/20-install-git-sync.sh${NC}"
  echo ""
  echo "  4. Verify git-sync is working:"
  echo "     ${YELLOW}kubectl -n airflow logs -l component=scheduler -c git-sync --tail=50${NC}"
  echo ""
  print_info "Configuration file: $ENV_FILE"
  print_info "SSH private key: $SSH_KEY_PATH"
  print_info "SSH public key: ${SSH_KEY_PATH}.pub"
  echo ""
}

# ============================ Main Execution =================================

main() {
  print_header "Git-Sync SSH Authentication Setup"

  echo "This script will help you set up SSH authentication for git-sync."
  echo "It will guide you through:"
  echo "  - Generating SSH key pair"
  echo "  - Adding public key to git server"
  echo "  - Configuring .env.local"
  echo ""
  read -p "Continue? (y/n): " -n 1 -r
  echo

  if [[ ! $REPLY =~ ^[Yy]$ ]]; then
    print_info "Setup cancelled"
    exit 0
  fi
  echo ""

  generate_ssh_key
  display_public_key
  get_git_host_key
  test_git_connection
  update_env_file
  display_next_steps
}

# Run main
main "$@"
