#!/bin/bash
set -euo pipefail

# Custom Airflow image build script with OAuth support
echo "🚀 Building custom Airflow image with OAuth dependencies..."

# Cleanup function for error handling
cleanup_on_error() {
    local exit_code=$?
    if [ $exit_code -ne 0 ]; then
        echo "❌ Build failed with exit code: $exit_code"
        if [ -n "${CUSTOM_IMAGE:-}" ]; then
            echo "🧹 Cleaning up dangling images..."
            docker images -f "dangling=true" -q | xargs -r docker rmi -f 2>/dev/null || true
            echo "🧹 Removing failed build image if exists..."
            docker rmi "$CUSTOM_IMAGE" 2>/dev/null || true
        fi
    fi
}

# Set trap for cleanup on error
trap cleanup_on_error EXIT

# Load environment variables
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
APP_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
ENV_FILE="${APP_DIR}/.env.local"

if [[ -f "$ENV_FILE" ]]; then
    set -a
    source "$ENV_FILE"
    set +a
    echo "✅ Loaded environment from $ENV_FILE"
else
    echo "❌ Environment file not found: $ENV_FILE"
    exit 1
fi

# Get git information for versioning
GIT_COMMIT=$(git rev-parse --short HEAD 2>/dev/null || echo "unknown")
GIT_BRANCH=$(git rev-parse --abbrev-ref HEAD 2>/dev/null || echo "unknown")
GIT_DIRTY=$(git diff --quiet 2>/dev/null || echo "-dirty")

# Set image details
BASE_IMAGE="${HARBOR_URL}/${HARBOR_PROJECT}/airflow:${AIRFLOW_TAG}"
CUSTOM_IMAGE="${HARBOR_URL}/${HARBOR_PROJECT}/airflow:${AIRFLOW_TAG}-oauth-v2"
BUILD_DATE=$(date +%Y%m%d-%H%M%S)
VERSION_TAG="${AIRFLOW_TAG}-oauth-v1.1-${GIT_COMMIT}${GIT_DIRTY}"

echo "📋 Build configuration:"
echo "  Base image: $BASE_IMAGE"
echo "  Custom image: $CUSTOM_IMAGE"
echo "  Version tag: $VERSION_TAG"
echo "  Build date: $BUILD_DATE"
echo "  Git commit: $GIT_COMMIT"
echo "  Git branch: $GIT_BRANCH"

# Login to Harbor registry
echo "🔑 Logging into Harbor registry..."
if echo "$HARBOR_ADMIN_PASSWORD" | docker login "$HARBOR_URL" -u "$HARBOR_USER" --password-stdin; then
    echo "✅ Successfully logged into Harbor registry"
else
    echo "❌ Failed to login to Harbor registry"
    exit 1
fi

# Verify registry connectivity
echo "🔍 Verifying registry connectivity..."
if docker pull "$BASE_IMAGE" 2>/dev/null; then
    echo "✅ Base image accessible: $BASE_IMAGE"
else
    echo "⚠️  Warning: Could not pull base image. Build will attempt to use cached version."
fi

# Build the custom image
echo "🔨 Building custom Airflow image..."
cd "$SCRIPT_DIR"

# Use legacy builder to respect insecure registry settings
export DOCKER_BUILDKIT=0

# Check for Oracle client for offline build support
ORACLE_CLIENT_FILE="instantclient-basic-linux.x64-21.13.0.0.0dbru.zip"
if [[ -f "$ORACLE_CLIENT_FILE" ]]; then
    echo "📦 Found local Oracle client: $ORACLE_CLIENT_FILE (offline build enabled)"
    OFFLINE_BUILD="true"
else
    echo "🌐 Oracle client will be downloaded during build (online build)"
    OFFLINE_BUILD="false"
fi

# Build with enhanced metadata
docker build \
    --build-arg BASE_IMAGE="$BASE_IMAGE" \
    --build-arg ORACLE_CLIENT_VERSION="${ORACLE_CLIENT_VERSION:-21_13}" \
    --tag "$CUSTOM_IMAGE" \
    --tag "${HARBOR_URL}/${HARBOR_PROJECT}/airflow:${VERSION_TAG}" \
    --label "build-date=$BUILD_DATE" \
    --label "base-image=$BASE_IMAGE" \
    --label "oauth-enabled=true" \
    --label "git.commit=$GIT_COMMIT" \
    --label "git.branch=$GIT_BRANCH" \
    --label "version=$VERSION_TAG" \
    .

if [ $? -ne 0 ]; then
    echo "❌ Docker build failed"
    exit 1
fi

echo "✅ Custom image built successfully: $CUSTOM_IMAGE"

# Optional: Run vulnerability scan if trivy is available
if command -v trivy &> /dev/null; then
    echo "🔍 Running vulnerability scan with Trivy..."
    trivy image --severity HIGH,CRITICAL "$CUSTOM_IMAGE" || {
        echo "⚠️  Vulnerabilities found. Review before pushing to production."
        read -p "Continue with push? (y/n) " -n 1 -r
        echo
        if [[ ! $REPLY =~ ^[Yy]$ ]]; then
            echo "❌ Push cancelled by user"
            exit 1
        fi
    }
else
    echo "⚠️  Trivy not installed. Skipping vulnerability scan."
    echo "   Install with: curl -sfL https://raw.githubusercontent.com/aquasecurity/trivy/main/contrib/install.sh | sh -s -- -b /usr/local/bin"
fi

# Push the custom image to Harbor
echo "📤 Pushing custom image to Harbor..."
if docker push "$CUSTOM_IMAGE"; then
    echo "✅ Successfully pushed: $CUSTOM_IMAGE"
else
    echo "❌ Failed to push image to Harbor"
    exit 1
fi

# Push version-tagged image as well
echo "📤 Pushing version-tagged image..."
if docker push "${HARBOR_URL}/${HARBOR_PROJECT}/airflow:${VERSION_TAG}"; then
    echo "✅ Successfully pushed: ${VERSION_TAG}"
else
    echo "⚠️  Warning: Failed to push version-tagged image"
fi

# Disable cleanup trap on success
trap - EXIT

echo ""
echo "🎉 Custom Airflow image with OAuth support ready!"
echo "📍 Image locations:"
echo "   - Main: $CUSTOM_IMAGE"
echo "   - Versioned: ${HARBOR_URL}/${HARBOR_PROJECT}/airflow:${VERSION_TAG}"
echo ""
echo "📊 Build metadata:"
echo "   - Build date: $BUILD_DATE"
echo "   - Git commit: $GIT_COMMIT"
echo "   - Git branch: $GIT_BRANCH"
echo ""
echo "Next steps:"
echo "1. Update airflow-values.yaml to use: $CUSTOM_IMAGE"
echo "2. Or use versioned tag: ${VERSION_TAG}"
echo "3. Deploy updated Airflow configuration"