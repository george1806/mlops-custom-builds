#!/bin/bash
set -euo pipefail

# Custom Jupyter image build script for offline MLOps environment
echo "🚀 Building custom Jupyter image for MLOps operations..."

# Load environment variables
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
UTILS_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
ENV_FILE="${UTILS_DIR}/.env.local"

if [[ -f "$ENV_FILE" ]]; then
    set -a
    source "$ENV_FILE"
    set +a
    echo "✅ Loaded environment from $ENV_FILE"
else
    echo "❌ Environment file not found: $ENV_FILE"
    echo "Please create $ENV_FILE with Harbor configuration"
    exit 1
fi

# Configuration
JUPYTER_VERSION="${JUPYTER_VERSION:-1.9.1}"
BUILD_STAGE="${BUILD_STAGE:-standard}"
CUSTOM_TAG="${CUSTOM_TAG:-cv-${BUILD_STAGE}-$(date +%Y%m%d-%H%M%S)}"
BASE_IMAGE="${HARBOR_URL}/${HARBOR_PROJECT}/jupyter:${JUPYTER_VERSION}"
CUSTOM_IMAGE="${HARBOR_URL}/${HARBOR_PROJECT}/jupyter:${CUSTOM_TAG}"
REQUIREMENTS_FILE="requirements.${BUILD_STAGE}.txt"

echo "📋 Build configuration:"
echo "  Base image: $BASE_IMAGE"
echo "  Custom image: $CUSTOM_IMAGE"
echo "  Build stage: $BUILD_STAGE"
echo "  Requirements: $REQUIREMENTS_FILE"
echo "  Harbor URL: $HARBOR_URL"
echo "  Harbor Project: $HARBOR_PROJECT"

# Validate build stage
if [[ ! -f "$SCRIPT_DIR/$REQUIREMENTS_FILE" ]]; then
    echo "❌ Requirements file not found: $REQUIREMENTS_FILE"
    echo "Available stages: minimal, standard, full"
    exit 1
fi

# Login to Harbor registry
echo "🔑 Logging into Harbor registry..."
echo "$HARBOR_ADMIN_PASSWORD" | docker login "$HARBOR_URL" -u "$HARBOR_USER" --password-stdin

# Pull base image from Harbor (optional - for offline environments, ensure base image is already available)
if [[ "${PULL_BASE_IMAGE:-true}" == "true" ]]; then
    echo "📥 Pulling base Jupyter image from Harbor..."
    docker pull "$BASE_IMAGE" || echo "⚠️  Could not pull base image, using local cache if available"
fi

# Build the custom image
echo "🔨 Building custom Jupyter image (${BUILD_STAGE} stage)..."
cd "$SCRIPT_DIR"
docker build \
    -f Dockerfile.jupyter \
    --tag "$CUSTOM_IMAGE" \
    --build-arg BASE_IMAGE="$BASE_IMAGE" \
    --build-arg REQUIREMENTS_FILE="$REQUIREMENTS_FILE" \
    --label "build-date=$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
    --label "base-image=$BASE_IMAGE" \
    --label "build-stage=$BUILD_STAGE" \
    --label "mlops-enabled=true" \
    --label "version=$CUSTOM_TAG" \
    .

echo "✅ Custom Jupyter image built successfully!"

# Push the custom image to Harbor
echo "📤 Pushing custom image to Harbor..."
docker push "$CUSTOM_IMAGE"

echo "🎉 Custom Jupyter image for MLOps ready!"
echo "📍 Image location: $CUSTOM_IMAGE"
echo ""
echo "📊 Image size:"
docker images "$CUSTOM_IMAGE" --format "{{.Repository}}:{{.Tag}} - {{.Size}}"
echo ""
echo "Next steps:"
echo "1. Use this image in your Airflow KubernetesPodOperator"
echo "2. Configure notebooks to use: $CUSTOM_IMAGE"
echo "3. To add/update packages, edit requirements.jupyter.txt and rebuild"
echo ""
echo "Example KubernetesPodOperator usage:"
echo "  image='${CUSTOM_IMAGE}'"
