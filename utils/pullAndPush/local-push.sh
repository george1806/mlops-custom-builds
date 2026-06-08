#!/usr/bin/env bash
set -euo pipefail

# Prompt for source and destination registry details.
read_inputs() {
    read -rp "SOURCE registry (e.g. harbor.old.local): " SRC_REGISTRY
    read -rp "SOURCE project: " SRC_PROJECT
    read -rp "SOURCE image: " SRC_IMAGE
    read -rp "SOURCE tag: " SRC_TAG
    read -rp "SOURCE username: " SRC_USERNAME
    read -srp "SOURCE password: " SRC_PASSWORD; echo ""

    read -rp "DEST registry (e.g. harbor.new.local): " DEST_REGISTRY
    read -rp "DEST project: " DEST_PROJECT
    read -rp "DEST image: " DEST_IMAGE
    read -rp "DEST tag: " DEST_TAG
    read -rp "DEST username: " DEST_USERNAME
    read -srp "DEST password: " DEST_PASSWORD; echo ""

    SRC_FULL="${SRC_REGISTRY}/${SRC_PROJECT}/${SRC_IMAGE}:${SRC_TAG}"
    DEST_FULL="${DEST_REGISTRY}/${DEST_PROJECT}/${DEST_IMAGE}:${DEST_TAG}"
}

# Log in to a registry with a password read from stdin.
registry_login() {
    local registry="$1" user="$2" password="$3"
    echo "${password}" | docker login "${registry}" --username "${user}" --password-stdin
}

# Pull from source, retag, and push to destination.
transfer_image() {
    docker pull "${SRC_FULL}"
    docker tag "${SRC_FULL}" "${DEST_FULL}"
    docker push "${DEST_FULL}"
}

main() {
    echo "=== Harbor to Harbor image transfer ==="
    read_inputs
    echo ""
    echo "Source:      ${SRC_FULL}"
    echo "Destination: ${DEST_FULL}"
    echo ""
    registry_login "${SRC_REGISTRY}" "${SRC_USERNAME}" "${SRC_PASSWORD}"
    registry_login "${DEST_REGISTRY}" "${DEST_USERNAME}" "${DEST_PASSWORD}"
    transfer_image
    echo ""
    echo "SUCCESS: ${DEST_FULL}"
}

main "$@"
