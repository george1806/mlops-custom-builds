#!/usr/bin/env bash
# Pull images from a public registry and push them into the internal Harbor.
# Config:  .env.local (HARBOR_B_* required; DOCKERHUB_USER/PASS optional)
# Mapping: public-images.list  (full-source-ref -> harbor-project/image:tag)
set -euo pipefail

RED='\033[0;31m'; GREEN='\033[0;32m'; YELLOW='\033[1;33m'
CYAN='\033[0;36m'; BOLD='\033[1m'; RESET='\033[0m'

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
MAPPING_FILE="${SCRIPT_DIR}/public-images.list"
ENV_FILE="${SCRIPT_DIR}/.env.local"

# Coloured log helpers.
info()    { echo -e "${CYAN}[INFO]${RESET}  $*"; }
success() { echo -e "${GREEN}[OK]${RESET}    $*"; }
warn()    { echo -e "${YELLOW}[WARN]${RESET}  $*"; }
error()   { echo -e "${RED}[ERROR]${RESET} $*" >&2; }
die()     { error "$*"; exit 1; }

# Load .env.local and verify required Harbor target vars are set.
load_environment() {
    [[ -f "$ENV_FILE" ]] || die "Env file not found: $ENV_FILE  (cp .env.local.template .env.local and fill in credentials)"
    # shellcheck source=/dev/null
    set -a; source "$ENV_FILE"; set +a

    local required=(HARBOR_B_HOST HARBOR_B_USER HARBOR_B_PASS)
    local var
    for var in "${required[@]}"; do
        [[ -n "${!var:-}" ]] || die "Missing required variable: $var (check $ENV_FILE)"
    done

    HARBOR_B_HOST="${HARBOR_B_HOST#http://}"; HARBOR_B_HOST="${HARBOR_B_HOST#https://}"
    PLATFORM="${TARGET_PLATFORM:-linux/amd64}"
}

# Check the mapping file exists and is readable.
validate_mapping_file() {
    [[ -f "$MAPPING_FILE" ]] || die "Mapping file not found: $MAPPING_FILE"
}

# Authenticate docker against a registry using stdin password.
docker_login() {
    local host="$1" user="$2" pass="$3"
    info "Logging in to ${BOLD}${host}${RESET} as ${user} …"
    echo "$pass" | docker login "$host" -u "$user" --password-stdin \
        || die "Login failed for $host"
    success "Logged in to $host"
}

# Drop docker credentials for a host, ignoring failure.
docker_logout() {
    docker logout "$1" &>/dev/null || true
}

# Conditionally log into Docker Hub when DOCKERHUB_* creds are provided.
maybe_login_dockerhub() {
    if [[ -n "${DOCKERHUB_USER:-}" && -n "${DOCKERHUB_PASS:-}" ]]; then
        docker_login "docker.io" "$DOCKERHUB_USER" "$DOCKERHUB_PASS"
    else
        info "Docker Hub credentials not set — using anonymous pulls (subject to rate limit)"
    fi
}

# Parse a 'src -> dst' mapping line into globals SRC and DST. Returns 1 to skip.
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

# Pull, retag, push, and clean up a single image. Returns 0 on success.
transfer_image() {
    local src="$1" dst="$2"
    docker pull --platform "$PLATFORM" "$src" \
        && docker tag  "$src" "$dst" \
        && docker push "$dst"
    local status=$?
    docker rmi "$src" "$dst" &>/dev/null || true
    return $status
}

# Iterate the mapping file and transfer every image, tracking pass/fail.
process_mapping() {
    TOTAL=0; PASSED=0; FAILED=0; FAILED_IMAGES=()
    local raw_line full_dst

    while IFS= read -r raw_line || [[ -n "$raw_line" ]]; do
        SRC=""; DST=""
        parse_line "$raw_line" || continue

        TOTAL=$(( TOTAL + 1 ))
        full_dst="${HARBOR_B_HOST}/${DST}"

        echo -e "\n${BOLD}── Image ${TOTAL} ─────────────────────────────────────${RESET}"
        info "Pull  ${BOLD}${SRC}${RESET}"
        info "Push  ${BOLD}${full_dst}${RESET}"

        if transfer_image "$SRC" "$full_dst"; then
            success "Done: ${SRC} → ${DST}"
            PASSED=$(( PASSED + 1 ))
        else
            error "Failed: ${SRC} → ${DST}"
            FAILED=$(( FAILED + 1 ))
            FAILED_IMAGES+=("${SRC} -> ${DST}")
        fi
    done < "$MAPPING_FILE"
}

# Print the run banner with target host and platform.
print_banner() {
    echo -e "\n${BOLD}═══════════════════════════════════════════════${RESET}"
    echo -e "${BOLD}  Public-Registry → Harbor Pull-and-Push${RESET}"
    echo -e "${BOLD}  Target  :${RESET} ${HARBOR_B_HOST}"
    echo -e "${BOLD}  Platform:${RESET} ${PLATFORM}"
    echo -e "${BOLD}═══════════════════════════════════════════════${RESET}\n"
}

# Print pass/fail summary and exit non-zero if anything failed.
print_summary() {
    echo -e "\n${BOLD}═══════════════════════════════════════════════${RESET}"
    echo -e "${BOLD}  Summary${RESET}"
    echo -e "  Total   : ${TOTAL}"
    echo -e "  ${GREEN}Passed${RESET}  : ${PASSED}"
    echo -e "  ${RED}Failed${RESET}  : ${FAILED}"
    if [[ ${#FAILED_IMAGES[@]} -gt 0 ]]; then
        echo -e "\n  ${RED}Failed images:${RESET}"
        local img
        for img in "${FAILED_IMAGES[@]}"; do
            echo -e "    • $img"
        done
    fi
    echo -e "${BOLD}═══════════════════════════════════════════════${RESET}\n"

    [[ $FAILED -eq 0 ]] || exit 1
}

# Drop both registry sessions on exit.
cleanup_logins() {
    [[ -n "${DOCKERHUB_USER:-}" ]] && docker_logout "docker.io"
    docker_logout "$HARBOR_B_HOST"
}

# Orchestrate the full pull-and-push run.
main() {
    load_environment
    validate_mapping_file
    print_banner
    maybe_login_dockerhub
    docker_login "$HARBOR_B_HOST" "$HARBOR_B_USER" "$HARBOR_B_PASS"
    process_mapping
    print_summary
    cleanup_logins
}

main "$@"
