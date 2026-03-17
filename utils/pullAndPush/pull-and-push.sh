#!/usr/bin/env bash
# =============================================================================
# pull-and-push.sh
# Pull images from Harbor A and push them to Harbor B.
# Config : .env.local  (credentials + registry hosts)
# Mapping: images.list (source -> destination image pairs)
# =============================================================================
set -euo pipefail

# ── colour helpers 
RED='\033[0;31m'; GREEN='\033[0;32m'; YELLOW='\033[1;33m'
CYAN='\033[0;36m'; BOLD='\033[1m'; RESET='\033[0m'

info()    { echo -e "${CYAN}[INFO]${RESET}  $*"; }
success() { echo -e "${GREEN}[OK]${RESET}    $*"; }
warn()    { echo -e "${YELLOW}[WARN]${RESET}  $*"; }
error()   { echo -e "${RED}[ERROR]${RESET} $*" >&2; }
die()     { error "$*"; exit 1; }

# ── config 
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
MAPPING_FILE="${SCRIPT_DIR}/images.list"
ENV_FILE="${SCRIPT_DIR}/.env.local"

# ── load env 
[[ -f "$ENV_FILE" ]] || die "Env file not found: $ENV_FILE  (cp .env.local.template .env.local and fill in credentials)"
# shellcheck source=/dev/null
set -a; source "$ENV_FILE"; set +a

required_vars=(HARBOR_A_HOST HARBOR_A_USER HARBOR_A_PASS HARBOR_B_HOST HARBOR_B_USER HARBOR_B_PASS)
for var in "${required_vars[@]}"; do
  [[ -n "${!var:-}" ]] || die "Missing required variable: $var (check $ENV_FILE)"
done

# strip http(s):// scheme — valid for docker login but not for image references
HARBOR_A_HOST="${HARBOR_A_HOST#http://}"; HARBOR_A_HOST="${HARBOR_A_HOST#https://}"
HARBOR_B_HOST="${HARBOR_B_HOST#http://}"; HARBOR_B_HOST="${HARBOR_B_HOST#https://}"

# ── validate mapping file 
[[ -f "$MAPPING_FILE" ]] || die "Mapping file not found: $MAPPING_FILE"

# ── docker login helper 
docker_login() {
  local host="$1" user="$2" pass="$3"
  info "Logging in to ${BOLD}${host}${RESET} as ${user} …"
  echo "$pass" | docker login "$host" -u "$user" --password-stdin \
    || die "Login failed for $host"
  success "Logged in to $host"
}

# ── docker logout helper 
docker_logout() {
  docker logout "$1" &>/dev/null || true
}

# ── parse one mapping line 
# Sets SRC / DST globals; returns 1 for blank/comment lines or malformed lines.
parse_line() {
  local line="$1"
  line="${line%%#*}"
  line="$(echo "$line" | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')"
  [[ -z "$line" ]] && return 1

  if [[ "$line" =~ ^([^[:space:]]+)[[:space:]]*-\>[[:space:]]*([^[:space:]]+)$ ]]; then
    SRC="${BASH_REMATCH[1]}"
    DST="${BASH_REMATCH[2]}"
    return 0
  fi

  warn "Skipping malformed line: '$line'"
  return 1
}

# ── main 
main() {
  echo -e "\n${BOLD}═══════════════════════════════════════════════${RESET}"
  echo -e "${BOLD}  Harbor Pull-and-Push${RESET}"
  echo -e "${BOLD}  Source :${RESET} ${HARBOR_A_HOST}"
  echo -e "${BOLD}  Target :${RESET} ${HARBOR_B_HOST}"
  echo -e "${BOLD}═══════════════════════════════════════════════${RESET}\n"

  docker_login "$HARBOR_A_HOST" "$HARBOR_A_USER" "$HARBOR_A_PASS"
  docker_login "$HARBOR_B_HOST" "$HARBOR_B_USER" "$HARBOR_B_PASS"

  local total=0 passed=0 failed=0
  local -a failed_images=()

  while IFS= read -r raw_line; do
    SRC=""; DST=""
    parse_line "$raw_line" || continue

    total=$(( total + 1 ))

    local full_src="${HARBOR_A_HOST}/${SRC}"
    local full_dst="${HARBOR_B_HOST}/${DST}"

    echo -e "\n${BOLD}── Image ${total} ─────────────────────────────────────${RESET}"
    info "Pull  ${BOLD}${full_src}${RESET}"
    info "Push  ${BOLD}${full_dst}${RESET}"

    if docker pull "$full_src" \
      && docker tag  "$full_src" "$full_dst" \
      && docker push "$full_dst"; then

      docker rmi "$full_src" "$full_dst" &>/dev/null || true
      success "Done: ${SRC} → ${DST}"
      passed=$(( passed + 1 ))
    else
      error "Failed: ${SRC} → ${DST}"
      failed=$(( failed + 1 ))
      failed_images+=("${SRC} -> ${DST}")
    fi

  done < "$MAPPING_FILE"

  # ── summary 
  echo -e "\n${BOLD}═══════════════════════════════════════════════${RESET}"
  echo -e "${BOLD}  Summary${RESET}"
  echo -e "  Total   : ${total}"
  echo -e "  ${GREEN}Passed${RESET}  : ${passed}"
  echo -e "  ${RED}Failed${RESET}  : ${failed}"
  if [[ ${#failed_images[@]} -gt 0 ]]; then
    echo -e "\n  ${RED}Failed images:${RESET}"
    for img in "${failed_images[@]}"; do
      echo -e "    • $img"
    done
  fi
  echo -e "${BOLD}═══════════════════════════════════════════════${RESET}\n"

  docker_logout "$HARBOR_A_HOST"
  docker_logout "$HARBOR_B_HOST"

  [[ $failed -eq 0 ]] || exit 1
}

main
