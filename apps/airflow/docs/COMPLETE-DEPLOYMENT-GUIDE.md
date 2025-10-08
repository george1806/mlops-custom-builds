# Complete Airflow Deployment Guide

## Full Integration: Airflow + Keycloak OAuth + Git-Sync DAG Synchronization

**For Air-Gapped Production Environments**

This guide provides step-by-step instructions for deploying a complete, production-ready Airflow installation with Keycloak OAuth authentication and automated DAG synchronization using Git-Sync. Designed for novice users in air-gapped/offline environments.

---

## Table of Contents

1. [Overview](#overview)
2. [Prerequisites](#prerequisites)
3. [Architecture](#architecture)
4. [Phase 1: Environment Preparation](#phase-1-environment-preparation)
5. [Phase 2: Keycloak Setup](#phase-2-keycloak-setup)
6. [Phase 3: Airflow Deployment](#phase-3-airflow-deployment)
7. [Phase 4: Git-Sync Deployment](#phase-4-git-sync-deployment)
8. [Phase 5: Verification & Testing](#phase-5-verification--testing)
9. [Troubleshooting](#troubleshooting)
10. [Production Checklist](#production-checklist)

---

## Overview

This deployment consists of three integrated components:

1. **Apache Airflow 3.0.2** - Workflow orchestration platform
2. **Keycloak OAuth** - Enterprise authentication and authorization
3. **Git-Sync** - Automated DAG synchronization from Git repositories

**Deployment Time:** 30-45 minutes
**Difficulty Level:** Beginner-friendly (step-by-step)

---

## Prerequisites

### Required Infrastructure

-   **Kubernetes Cluster**: Version 1.24+ with kubectl access
-   **Helm**: Version 3.x installed
-   **Harbor Registry**: Private container registry (e.g., `harbor.local:30002`)
-   **PostgreSQL Database**: External database for Airflow metadata
-   **Redis**: Message broker for Celery executor
-   **Keycloak**: Version 26.x deployed and accessible
-   **DNS Configuration**: Internal DNS resolving `airflow.local`, `keycloak.local`
-   **TLS Certificates**: Valid certificates for HTTPS

### Required Tools

-   `kubectl` - Kubernetes CLI
-   `helm` - Helm package manager
-   `docker` - For building custom images
-   `bash` - For running deployment scripts
-   `jq` - JSON processor (for Keycloak setup)
-   `curl` - For API calls

### Required Access

-   Kubernetes cluster admin access
-   Harbor registry push access
-   Keycloak admin console access
-   PostgreSQL database access
-   Git repository access (for DAG sync)

### Pre-Deployed Services

Before starting, ensure these services are running:

```bash
# Check PostgreSQL
kubectl get pods -n databases-airflow | grep postgresql

# Check Redis
kubectl get pods -n databases-airflow | grep redis

# Check Keycloak
kubectl get pods -n keycloak | grep keycloak

# Check Harbor
kubectl get pods -n harbor | grep harbor
```

---

## Architecture

### Component Diagram

```
┌─────────────────────────────────────────────────────────────┐
│                    Air-Gapped Environment                    │
│                                                              │
│  ┌──────────────┐      ┌──────────────┐                    │
│  │   Browser    │──────│  Traefik     │                    │
│  │   (User)     │      │  Ingress     │                    │
│  └──────────────┘      └──────┬───────┘                    │
│                               │                             │
│                    ┌──────────┴──────────┐                 │
│                    │                     │                 │
│              ┌─────▼──────┐      ┌──────▼──────┐          │
│              │  Keycloak  │      │   Airflow   │          │
│              │   OAuth    │◄─────│  API Server │          │
│              │            │      │             │          │
│              └────────────┘      └──────┬──────┘          │
│                                         │                  │
│                          ┌──────────────┼──────────────┐  │
│                          │              │              │  │
│                   ┌──────▼─────┐ ┌─────▼──────┐ ┌─────▼────────┐
│                   │ Scheduler  │ │    DAG     │ │   Worker     │
│                   │            │ │ Processor  │ │              │
│                   │ ┌────────┐ │ │ ┌────────┐ │ │ ┌────────┐  │
│                   │ │git-sync│ │ │ │git-sync│ │ │ │git-sync│  │
│                   │ └───┬────┘ │ │ └───┬────┘ │ │ └───┬────┘  │
│                   └─────┼──────┘ └─────┼──────┘ └─────┼────────┘
│                         │              │              │         │
│                         └──────────────┴──────────────┘         │
│                                        │                         │
│                                 ┌──────▼──────┐                 │
│                                 │ Git Repo    │                 │
│                                 │ (DAGs)      │                 │
│                                 └─────────────┘                 │
│                                                                 │
│  ┌─────────────┐                ┌─────────────┐               │
│  │ PostgreSQL  │                │   Redis     │               │
│  │ (Metadata)  │                │  (Broker)   │               │
│  └─────────────┘                └─────────────┘               │
│                                                                 │
│  ┌─────────────┐                                               │
│  │   Harbor    │                                               │
│  │  Registry   │                                               │
│  └─────────────┘                                               │
└─────────────────────────────────────────────────────────────────┘
```

### Data Flow

1. **User Authentication**: Browser → Traefik → Airflow → Keycloak OAuth → Back to Airflow
2. **DAG Synchronization**: Git-Sync sidecar → Git Repository → Shared volume → Airflow containers
3. **Task Execution**: Scheduler → Redis → Worker → PostgreSQL (metadata)

---

## Phase 1: Environment Preparation

### Step 1.1: Clone Repository

Navigate to your deployment directory:

```bash
cd /path/to/mlopsdeploy/apps/airflow
```

### Step 1.2: Configure Environment Variables

Create your local environment configuration:

```bash
# Copy template
cp .env.template .env.local

# Edit the file
nano .env.local  # or vim, vi, etc.
```

### Step 1.3: Configure Required Variables

Edit `.env.local` with your environment-specific values:

```bash
# ============================================================================
# HARBOR REGISTRY
# ============================================================================
HARBOR_URL=harbor.local:30002
HARBOR_PROJECT=mlops
HARBOR_USER=admin
HARBOR_ADMIN_PASSWORD=Harbor12345

# ============================================================================
# AIRFLOW CONFIGURATION
# ============================================================================
AIRFLOW_NAMESPACE=airflow
AIRFLOW_RELEASE=airflow
AIRFLOW_CHART_VERSION=1.17.0
AIRFLOW_TAG=3.0.2
AIRFLOW_HOST=airflow.local
AIRFLOW_URL=https://airflow.local

# ============================================================================
# TLS CERTIFICATES
# ============================================================================
TLS_SECRET_NAME=airflow-tls
TLS_CERT_FILE=certs/airflow.local.crt
TLS_KEY_FILE=certs/airflow.local.key

# ============================================================================
# AIRFLOW EXECUTOR
# ============================================================================
AIRFLOW_EXECUTOR=CeleryExecutor

# ============================================================================
# POSTGRESQL DATABASE (External - must exist)
# ============================================================================
AIRFLOW_DB_HOST=postgresql-airflow.databases-airflow.svc.cluster.local
AIRFLOW_DB_PORT=5432
AIRFLOW_DB_NAME=airflow
AIRFLOW_DB_USER=airflow
AIRFLOW_DB_PASSWORD=airflow123

# ============================================================================
# REDIS MESSAGE BROKER (External - must exist)
# ============================================================================
AIRFLOW_REDIS_HOST=redis-airflow-master.databases-airflow.svc.cluster.local
AIRFLOW_REDIS_PORT=6379
AIRFLOW_REDIS_PASSWORD=redis123

# ============================================================================
# KEYCLOAK OAUTH CONFIGURATION
# ============================================================================
KEYCLOAK_HOST=https://keycloak.local
KEYCLOAK_REALM=mlops
KEYCLOAK_CLIENT_ID=airflow-client
KEYCLOAK_CLIENT_SECRET=PLACEHOLDER_WILL_BE_GENERATED
KEYCLOAK_ADMIN_USER=admin
KEYCLOAK_ADMIN_PASSWORD=admin123

# ============================================================================
# AIRFLOW SECURITY (CHANGE IN PRODUCTION!)
# ============================================================================
AIRFLOW_FERNET_KEY=MsCpjjmMKJnj6DWh0/E5XhD2qlENGKUF
AIRFLOW_WEBSERVER_SECRET_KEY=60040b565551b76020baf8d0e0e8de4e236d87c854659bbc0b18cd7042acf135
AIRFLOW_ADMIN_USERNAME=admin
AIRFLOW_ADMIN_PASSWORD=admin
AIRFLOW_ADMIN_EMAIL=admin@example.com
AIRFLOW_ADMIN_FIRSTNAME=Admin
AIRFLOW_ADMIN_LASTNAME=User

# ============================================================================
# OFFLINE MODE (Air-gapped deployment)
# ============================================================================
OFFLINE_MODE=true

# ============================================================================
# GIT-SYNC CONFIGURATION (Optional - configured in Phase 4)
# ============================================================================
# Leave these as default for now, configure later
GIT_SYNC_REPO=https://github.com/apache/airflow.git
GIT_SYNC_BRANCH=main
GIT_SYNC_SUBPATH=airflow/example_dags
GIT_SYNC_WAIT=60s
GIT_SYNC_DEPTH=1
GIT_SYNC_MAX_FAILURES=0
GIT_SYNC_TAG=v4.2.1
GIT_SYNC_VERBOSE=1
GIT_SYNC_CPU_REQUEST=50m
GIT_SYNC_MEMORY_REQUEST=64Mi
GIT_SYNC_CPU_LIMIT=100m
GIT_SYNC_MEMORY_LIMIT=128Mi
GIT_SYNC_SSH_SECRET_NAME=${AIRFLOW_RELEASE}-git-ssh-key
GIT_SYNC_CREDS_SECRET_NAME=${AIRFLOW_RELEASE}-git-credentials
```

**Important Notes:**

-   `KEYCLOAK_CLIENT_SECRET` will be generated in Phase 2
-   Change `AIRFLOW_FERNET_KEY` and `AIRFLOW_WEBSERVER_SECRET_KEY` in production
-   Git-Sync configuration will be completed in Phase 4

### Step 1.4: Create TLS Certificates

If you don't have TLS certificates yet, create them:

```bash
# Create certificates directory
mkdir -p certs/

# Option 1: Self-signed certificate (for testing)
./patches/create-tls-secret.sh

# Option 2: Use existing certificates (production)
# Copy your certificates to the certs/ directory:
# cp /path/to/airflow.local.crt certs/
# cp /path/to/airflow.local.key certs/
```

### Step 1.5: Prepare Harbor Registry

Ensure required base images are in Harbor:

```bash
# Check if base Airflow image exists
docker pull apache/airflow:3.0.2
docker tag apache/airflow:3.0.2 harbor.local:30002/mlops/airflow:3.0.2
docker push harbor.local:30002/mlops/airflow:3.0.2

# Check if statsd-exporter exists
docker pull prom/statsd-exporter:v0.28.0
docker tag prom/statsd-exporter:v0.28.0 harbor.local:30002/mlops/statsd-exporter:v0.28.0
docker push harbor.local:30002/mlops/statsd-exporter:v0.28.0

# Git-sync image (needed for Phase 4)
docker pull registry.k8s.io/git-sync/git-sync:v4.2.1
docker tag registry.k8s.io/git-sync/git-sync:v4.2.1 harbor.local:30002/mlops/git-sync:v4.2.1
docker push harbor.local:30002/mlops/git-sync:v4.2.1
```

### Step 1.6: Download Helm Chart (For Offline Deployment)

If deploying in an offline environment:

```bash
# On an internet-connected machine:
mkdir -p charts/
helm repo add apache-airflow https://airflow.apache.org
helm repo update
helm pull apache-airflow/airflow --version 1.17.0 --destination charts/

# Transfer the charts/ directory to your offline environment
```

---

## Phase 2: Keycloak Setup

This phase configures Keycloak for OAuth authentication with role-based access control. Follow each step carefully in the Keycloak admin console.

### Step 2.1: Access Keycloak Admin Console

1. Open your browser
2. Navigate to: `https://keycloak.local`
3. Click **Administration Console**
4. Login with admin credentials:
    - Username: `admin`
    - Password: `admin123` (or your configured password)

### Step 2.2: Create Realm

1. In the top-left corner, click the **realm dropdown** (currently showing "Master")
2. Click **Create Realm**
3. Fill in the form:
    - **Realm name**: `mlops`
    - **Enabled**: ON (toggle switch)
4. Click **Create**
5. You should now see "mlops" in the realm dropdown

---

### Step 2.3: Create Keycloak Groups

Groups control role-based access in Airflow. Create 4 groups for different access levels.

1. In the left sidebar, click **Groups**
2. Click **Create group** button

**Create Group 1: airflow_admin**

-   **Name**: `airflow_admin`
-   **Description**: Full Airflow administrative access
-   Click **Create**

**Create Group 2: airflow_op**

-   Click **Create group** again
-   **Name**: `airflow_op`
-   **Description**: Airflow operators - can manage DAGs and workflows
-   Click **Create**

**Create Group 3: airflow_user**

-   Click **Create group** again
-   **Name**: `airflow_user`
-   **Description**: Standard Airflow users - read-only access
-   Click **Create**

**Create Group 4: airflow_viewer**

-   Click **Create group** again
-   **Name**: `airflow_viewer`
-   **Description**: View-only access to Airflow
-   Click **Create**

You should now have 4 groups in the Groups list.

---

### Step 2.4: Configure Groups Claim Mapper (CRITICAL!)

This step ensures group information is included in OAuth tokens. **Without this, role mapping will not work!**

**Option A: Use Built-in Groups Scope (Recommended)**

1. In left sidebar, click **Client scopes**
2. Find and click **groups** in the list
3. Click the **Mappers** tab
4. Look for a mapper named "groups"
    - If it exists: Click it and verify settings match below
    - If it doesn't exist: Click **Add mapper** → **By configuration** → **Group Membership**
5. Configure the mapper with these exact settings:
    - **Name**: `groups`
    - **Mapper Type**: `Group Membership`
    - **Token Claim Name**: `groups`
    - **Full group path**: **OFF** ⚠️ (VERY IMPORTANT - use simple group names!)
    - **Add to ID token**: **ON**
    - **Add to access token**: **ON**
    - **Add to userinfo**: **ON**
6. Click **Save**

**Option B: Create Custom Mapper on Client (Alternative)**

If you prefer to configure directly on the airflow-client:

1. Go to **Clients** → **airflow-client** (after creating it in Step 2.5)
2. Click **Mappers** tab
3. Click **Add mapper** → **By configuration** → **Group Membership**
4. Configure with the same settings as Option A above
5. Click **Save**

---

### Step 2.5: Create Airflow OAuth Client

You have two options: automated script or manual creation.

**Option A: Automated Script (Faster)**

Run the automated setup script:

```bash
# Run automated Keycloak client setup
./patches/setup-keycloak-client-simple.sh
```

**Expected Output:**

```
🔧 Setting up Keycloak client for Airflow...
🔑 Getting Keycloak admin token...
🏠 Checking if realm 'mlops' exists...
👥 Creating Airflow client...
✅ Keycloak client setup completed successfully
🎉 Airflow OIDC client is ready for authentication
```

The script will:

-   Create or update the `airflow-client` in Keycloak
-   Configure redirect URIs based on `AIRFLOW_URL` from `.env.local`
-   Set up confidential client authentication
-   Configure authorization code flow

**Option B: Manual Creation (Step-by-Step)**

If you prefer manual control or the script fails:

1. Go to **Clients** in the left sidebar
2. Click **Create client** button
3. **General Settings** tab:
    - **Client type**: `OpenID Connect`
    - **Client ID**: `airflow-client`
    - Click **Next**
4. **Capability config** tab:
    - **Client authentication**: **ON** (creates confidential client)
    - **Authorization**: **OFF**
    - **Authentication flow**:
        - ✅ **Standard flow** (MUST be enabled)
        - ✅ **Direct access grants** (optional, enables CLI/API login)
        - ❌ Leave all others disabled (Implicit, Service accounts, Device flow, CIBA)
    - Click **Next**
5. **Login settings** tab:
    - **Root URL**: `https://airflow.local`
    - **Valid redirect URIs**:
        ```
        https://airflow.local/*
        ```
    - **Web origins**: `https://airflow.local`
    - Click **Save**

---

### Step 2.6: Get Client Secret

1. Go to **Clients** → **airflow-client**
2. Click the **Credentials** tab
3. Copy the **Client Secret** value (long random string)
4. Update your `.env.local` file:

```bash
KEYCLOAK_CLIENT_SECRET=wZSialWAclUuxV7Z30EQIYK0XF3aZFKW  # Replace with your actual secret
```

---

### Step 2.7: Add Groups Scope to Client

This ensures the groups claim is included in OAuth tokens.

1. Still in **airflow-client**, click the **Client scopes** tab
2. Look at the **Assigned default client scopes** section
3. If `groups` is not listed there:
    - Find `groups` in the **Assigned optional client scopes** section
    - Click the checkbox next to `groups`
    - Click **Add to default scope** button
4. Verify `groups` now appears in **Assigned default client scopes**

**⚠️ CRITICAL:** The `groups` scope MUST be in "default" scopes, not "optional"!

---

### Step 2.8: Create Test Users

Create test users to verify different access levels work correctly.

**Create Admin Test User:**

1. Go to **Users** in the left sidebar
2. Click **Create new user** button
3. Fill in the form:
    - **Username**: `admin-test`
    - **Email**: `admin-test@example.com`
    - **Email verified**: **ON** (toggle switch)
    - **First name**: `Admin`
    - **Last name**: `Test`
4. Click **Create**
5. Click the **Credentials** tab
6. Click **Set password** button
7. Enter:
    - **Password**: `password`
    - **Password confirmation**: `password`
    - **Temporary**: **OFF** (important - user won't need to change password)
8. Click **Save**
9. Click the **Groups** tab
10. Click **Join Group** button
11. Select `airflow_admin` from the list
12. Click **Join**

**Create Operator Test User:**

Repeat the same steps with these values:

-   Username: `operator-test`
-   Email: `operator-test@example.com`
-   Password: `password`
-   Group: `airflow_op`

**Create User Test User:**

Repeat with:

-   Username: `user-test`
-   Email: `user-test@example.com`
-   Password: `password`
-   Group: `airflow_user`

**Create Viewer Test User:**

Repeat with:

-   Username: `viewer-test`
-   Email: `viewer-test@example.com`
-   Password: `password`
-   Group: `airflow_viewer`

**Create No-Group Test User (Optional):**

Repeat with:

-   Username: `no-group-test`
-   Email: `no-group-test@example.com`
-   Password: `password`
-   **Do NOT assign to any group** (will test default "Public" role)

---

### Step 2.9: Verify Group Configuration

Before proceeding, verify groups are correctly configured in OAuth tokens.

**Test Token Claims:**

1. Open browser developer tools (F12)
2. Go to the **Network** tab
3. Navigate to `https://airflow.local` (once deployed in Phase 3)
4. Login with `admin-test` user
5. In Network tab, find the OAuth redirect/callback request
6. Look for the access token in the response
7. Copy the JWT token
8. Go to https://jwt.io
9. Paste the token in the "Encoded" section
10. In the decoded payload (right side), verify you see:

```json
{
  "groups": ["airflow_admin"],
  "email": "admin-test@example.com",
  "preferred_username": "admin-test",
  "given_name": "Admin",
  "family_name": "Test",
  ...
}
```

**⚠️ If `groups` claim is missing:**

-   Check groups mapper is configured (Step 2.4)
-   Verify groups scope is in default client scopes (Step 2.7)
-   Verify user is assigned to a group (Step 2.8)

---

### Step 2.10: Keycloak Configuration Checklist

Before proceeding to Airflow deployment, verify all items:

-   [ ] Realm `mlops` created
-   [ ] Client `airflow-client` created
-   [ ] Client authentication is ON (confidential client)
-   [ ] Standard flow enabled, other flows disabled
-   [ ] Valid redirect URIs set to `https://airflow.local/*`
-   [ ] Client secret copied to `.env.local`
-   [ ] 4 groups created: `airflow_admin`, `airflow_op`, `airflow_user`, `airflow_viewer`
-   [ ] Groups mapper configured with **Full group path = OFF**
-   [ ] `groups` scope added to client's **default** scopes (not optional!)
-   [ ] Test users created and assigned to different groups
-   [ ] Verified `groups` claim appears in JWT tokens (via https://jwt.io)

---

### Role Mapping Reference

Once configured, Keycloak groups automatically map to Airflow roles:

| Keycloak Group   | Airflow Role | Access Level               | Permissions                          |
| ---------------- | ------------ | -------------------------- | ------------------------------------ |
| `airflow_admin`  | Admin        | Full administrative access | All menus, user management, configs  |
| `airflow_op`     | Op           | Operator access            | Manage DAGs, trigger runs, view logs |
| `airflow_user`   | User         | Standard user              | View DAGs, limited modifications     |
| `airflow_viewer` | Viewer       | Read-only access           | View DAGs and runs only              |
| (no groups)      | Public       | Minimal access             | Login only, very limited permissions |

This mapping is configured in `img-prep/webserver_config.py`:

```python
AUTH_ROLES_MAPPING = {
    "airflow_admin": ["Admin"],
    "airflow_op": ["Op"],
    "airflow_user": ["User"],
    "airflow_viewer": ["Viewer"],
}
```

The role assignment happens automatically when users login via OAuth using JMESPath expression in `AUTH_USER_REGISTRATION_ROLE_JMESPATH`

---

## Phase 3: Airflow Deployment

### Step 3.1: Build Custom Airflow Image with OAuth

Build the OAuth-enabled Airflow image:

```bash
# Navigate to airflow directory (if not already there)
cd /path/to/mlopsdeploy/apps/airflow

# Build custom image with OAuth dependencies
./img-prep/build-custom-image.sh
```

**Expected Output:**

```
🚀 Building custom Airflow image with OAuth dependencies...
✅ Loaded environment from /path/to/.env.local
📋 Build configuration:
  Base image: harbor.local:30002/mlops/airflow:3.0.2
  Custom image: harbor.local:30002/mlops/airflow:3.0.2-oauth
Building custom Airflow image...
[Docker build output...]
Pushing to Harbor registry...
[Docker push output...]
✅ Custom image pushed to harbor.local:30002/mlops/airflow:3.0.2-oauth
🎉 Custom Airflow image with OAuth support ready!
```

This script:

-   Installs OAuth dependencies: `authlib`, `flask-oauthlib`, `requests-oauthlib`
-   Copies `webserver_config.py` with Keycloak integration
-   Pushes to Harbor as `airflow:3.0.2-oauth`

**OAuth Configuration Reference**

The custom image includes `img-prep/webserver_config.py` which configures Keycloak OAuth. Key configuration:

```python
# Enable OAuth authentication
AUTH_TYPE = AUTH_OAUTH

# OAuth providers configuration
OAUTH_PROVIDERS = [{
    "name": "keycloak",
    "icon": "fa-key",
    "token_key": "access_token",
    "remote_app": {
        "client_id": os.environ.get('KEYCLOAK_CLIENT_ID', 'airflow-client'),
        "client_secret": os.environ.get('KEYCLOAK_CLIENT_SECRET', ''),
        "api_base_url": f"{KEYCLOAK_INTERNAL_HOST}/realms/{KEYCLOAK_REALM}/protocol/",
        "access_token_url": f"{KEYCLOAK_INTERNAL_HOST}/realms/{KEYCLOAK_REALM}/protocol/openid-connect/token",
        "authorize_url": f"{KEYCLOAK_EXTERNAL_HOST}/realms/{KEYCLOAK_REALM}/protocol/openid-connect/auth",
        "client_kwargs": {
            "scope": "openid email profile groups",  # Note: 'groups' scope is critical!
        },
    },
}]

# Role mapping - Maps Keycloak groups to Airflow roles
AUTH_ROLES_MAPPING = {
    "airflow_admin": ["Admin"],
    "airflow_op": ["Op"],
    "airflow_user": ["User"],
    "airflow_viewer": ["Viewer"],
}

# JMESPath expression for automatic role assignment based on groups
AUTH_USER_REGISTRATION_ROLE_JMESPATH = """
    (groups && length(groups) > `0`) &&
    (
        (contains(groups, 'airflow_admin') && 'Admin') ||
        (contains(groups, 'airflow_op') && 'Op') ||
        (contains(groups, 'airflow_user') && 'User') ||
        (contains(groups, 'airflow_viewer') && 'Viewer') ||
        'Public'
    ) || 'Public'
"""
```

All environment variables (`KEYCLOAK_CLIENT_ID`, `KEYCLOAK_CLIENT_SECRET`, etc.) are loaded from `.env.local` and injected into the container.

---

### Step 3.2: Prepare Airflow Deployment

Run the preparation script:

```bash
./scripts/10-prep.sh
```

**Expected Output:**

```
📦 Preparing Airflow deployment...
✅ Loaded environment from .env.local
📋 Configuration:
  Namespace: airflow
  Release: airflow
  Chart version: 1.17.0
  Offline mode: true
✅ Using local Helm chart: charts/airflow-1.17.0.tgz
✅ Rendered values to: values/airflow-values.rendered.yaml
✅ Preparation complete
```

This script:

-   Validates environment variables
-   Uses local Helm chart (offline mode)
-   Renders `airflow-values.yaml` with your environment variables
-   Creates necessary directories

### Step 3.3: Deploy Airflow

Run the installation script:

```bash
./scripts/20-install.sh
```

**Expected Output:**

```
🚀 Deploying Airflow...
✅ Created namespace: airflow
🔐 Creating Harbor imagePullSecret...
✅ TLS secret found: airflow-tls
✅ Webserver secret configured
🔧 Deploying webserver configuration...
✅ Webserver config deployed
🚀 Installing Airflow using local chart: airflow-1.17.0.tgz
[Helm installation output...]
⚙️ Running Airflow DB migrations...
[Migration output...]
🔧 Initializing FAB authentication...
[FAB initialization output...]
⏳ Waiting for Airflow deployment to be ready...
deployment.apps/airflow-scheduler condition met
deployment.apps/airflow-api-server condition met
deployment.apps/airflow-dag-processor condition met
✅ Airflow installed, migrations applied, and authentication initialized in namespace airflow
```

This script automatically:

1. Creates `airflow` namespace
2. Sets up Harbor image pull secrets
3. Verifies TLS certificates
4. Deploys webserver OAuth configuration
5. Installs Airflow via Helm
6. **Runs database migrations**
7. **Initializes FAB authentication tables**
8. **Creates admin user**
9. Waits for all deployments to be ready

### Step 3.4: Verify Airflow Deployment

Check pod status:

```bash
kubectl get pods -n airflow
```

**Expected Output:**

```
NAME                                    READY   STATUS    RESTARTS   AGE
airflow-scheduler-xxx-xxx               2/2     Running   0          2m
airflow-dag-processor-xxx-xxx           2/2     Running   0          2m
airflow-api-server-xxx-xxx              1/1     Running   0          2m
airflow-worker-0                        2/2     Running   0          2m
airflow-triggerer-0                     2/2     Running   0          2m
airflow-statsd-xxx-xxx                  1/1     Running   0          2m
```

All pods should show `Running` status with the correct number of ready containers (e.g., `2/2`).

### Step 3.5: Test Airflow Web UI Access

1. Open your browser
2. Navigate to: `https://airflow.local`
3. You should see the Airflow login page with a **"Sign In with keycloak"** button

**Do not login yet** - we'll test OAuth in Phase 5 after verifying everything is configured.

### Step 3.6: Check Airflow Logs

Verify there are no critical errors:

```bash
# Check API server logs
kubectl logs -n airflow deployment/airflow-api-server --tail=50

# Check scheduler logs
kubectl logs -n airflow deployment/airflow-scheduler -c scheduler --tail=50
```

Look for:

-   ✅ No critical errors
-   ✅ "Airflow webserver starting" messages
-   ✅ Database connection successful
-   ✅ OAuth provider configured

---

## Phase 4: Git-Sync Deployment

Git-Sync automatically synchronizes DAGs from a Git repository to Airflow in air-gapped environments.

**What Git-Sync Does:**
- Runs as a sidecar container alongside Airflow components
- Continuously syncs DAGs from a Git repository
- Shares DAGs via volume mounts with Airflow containers
- Non-disruptive - can be added/removed without affecting Airflow operation

**Components That Get Git-Sync:**
- `airflow-scheduler` - Needs DAGs to schedule runs
- `airflow-dag-processor` - Parses and processes DAGs
- `airflow-api-server` - Serves Web UI (Airflow 3.0), needs DAGs for display
- `airflow-worker` - Optional (only if workers need DAG file access, executor-dependent)

**Key Features:**
- **Non-Disruptive**: Can be added/removed without affecting Airflow
- **Stateless**: Uses `emptyDir` volumes, no persistent storage needed
- **Secure**: Runs as non-root user (65533) with minimal permissions
- **Atomic Updates**: Uses Git worktrees for atomic DAG updates
- **Air-Gapped Ready**: Works with internal Git servers

---

### Step 4.1: Configure Git-Sync Variables

Edit your `.env.local` file and configure Git-Sync settings:

```bash
# ============================================================================
# GIT-SYNC CONFIGURATION
# ============================================================================

# Git repository URL (examples):
# Public repos for testing:
#   - https://github.com/apache/airflow.git
#   - https://github.com/astronomer/2-9-example-dags.git
#   - https://github.com/astronomer/ded-ultimate-guide-to-dags.git
# Private production repo:
#   - https://vcs.your-company.com/airflow/production-dags.git

GIT_SYNC_REPO=https://github.com/astronomer/2-9-example-dags.git

# Branch to sync
GIT_SYNC_BRANCH=main

# Subdirectory within repo containing DAG files
# Leave empty if DAGs are in the root
# Examples:
#   - airflow/example_dags (for apache/airflow repo)
#   - dags (for astronomer repos)
#   - "" (empty, if DAGs are in root)
GIT_SYNC_SUBPATH=dags

# Sync interval (how often to check for updates)
GIT_SYNC_WAIT=60s

# Git clone depth (1 = shallow clone, faster)
GIT_SYNC_DEPTH=1

# Max sync failures before stopping (0 = never stop)
GIT_SYNC_MAX_FAILURES=0

# Git-sync image version
GIT_SYNC_TAG=v4.2.1

# Verbose logging (0 = minimal, 1 = normal, 2 = debug)
GIT_SYNC_VERBOSE=1

# Resource limits for git-sync container
GIT_SYNC_CPU_REQUEST=50m
GIT_SYNC_MEMORY_REQUEST=64Mi
GIT_SYNC_CPU_LIMIT=100m
GIT_SYNC_MEMORY_LIMIT=128Mi

# Kubernetes secret names (use defaults)
GIT_SYNC_SSH_SECRET_NAME=${AIRFLOW_RELEASE}-git-ssh-key
GIT_SYNC_CREDS_SECRET_NAME=${AIRFLOW_RELEASE}-git-credentials
```

### Step 4.2: Choose Authentication Method

**Option A: Public Repository (No Authentication)**

For public repositories like GitHub examples:

-   No additional setup needed
-   Git-Sync will clone without authentication
-   Skip to Step 4.3

**Option B: Private Repository - SSH Authentication**

For private repositories using SSH:

1. Generate SSH key pair (if you don't have one):

```bash
# Generate SSH key
ssh-keygen -t rsa -b 4096 -C "airflow-dags@your-company.com" -f ~/.ssh/id_rsa_airflow_dags -N ""
```

2. Add public key to your Git repository:

    - GitHub: Settings → SSH and GPG keys → New SSH key
    - GitLab: Settings → SSH Keys → Add new key
    - Paste contents of `~/.ssh/id_rsa_airflow_dags.pub`

3. Update `.env.local`:

```bash
GIT_SYNC_SSH_KEY_PATH=${HOME}/.ssh/id_rsa_airflow_dags
GIT_SYNC_REPO=git@github.com:your-org/your-dags-repo.git  # SSH URL
```

4. Create SSH secret:

```bash
./scripts/setup-git-ssh.sh
```

**Option C: Private Repository - HTTPS Token Authentication (RECOMMENDED)**

For private repositories using Personal Access Tokens (PAT) from GitHub, GitLab, or other Git providers:

**Why Token Authentication?**
- ✅ More secure than passwords (scoped permissions, revocable)
- ✅ Required by modern Git providers (GitHub deprecated password auth in 2021)
- ✅ Easy to rotate and manage
- ✅ Works with CI/CD and automation

**Step 1: Generate Personal Access Token**

Choose your Git provider:

**GitHub:**
1. Go to: Settings → Developer Settings → Personal Access Tokens → Tokens (classic)
2. Click "Generate new token"
3. Select scopes: `repo` (for private repos) or `public_repo` (for public repos)
4. Copy the token: `ghp_xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx`

**GitLab:**
1. Go to: Preferences → Access Tokens
2. Create token with `read_repository` scope
3. Copy the token: `glpat-xxxxxxxxxxxxxxxxxxxx`

**Generic Git Server (Gitea, Gogs, Bitbucket):**
1. Navigate to user settings → Access Tokens or Application Passwords
2. Generate token with repository read permissions
3. Copy the generated token

**Step 2: Update `.env.local`**

**Token-Only Mode (RECOMMENDED - simplest):**

Just set the token, no username needed:

```bash
# Repository URL (HTTPS format)
GIT_SYNC_REPO=https://github.com/your-org/your-private-dags-repo.git
GIT_SYNC_BRANCH=main
GIT_SYNC_SUBPATH=dags

# Token-only authentication (username defaults to token)
GIT_SYNC_PASSWORD=ghp_your_github_personal_access_token_here
```

**Token + Username Mode (if your Git provider requires it):**

```bash
# Repository URL
GIT_SYNC_REPO=https://github.com/your-org/your-private-dags-repo.git
GIT_SYNC_BRANCH=main
GIT_SYNC_SUBPATH=dags

# Token with explicit username
GIT_SYNC_USERNAME=git
GIT_SYNC_PASSWORD=ghp_your_github_personal_access_token_here
```

**Examples for Different Providers:**

```bash
# ========================================
# GitHub - Token-Only (RECOMMENDED)
# ========================================
GIT_SYNC_REPO=https://github.com/my-company/airflow-dags.git
GIT_SYNC_PASSWORD=ghp_1234567890abcdefghijklmnopqrstuvwxyz

# ========================================
# GitLab - Token-Only (RECOMMENDED)
# ========================================
GIT_SYNC_REPO=https://gitlab.com/my-company/airflow-dags.git
GIT_SYNC_PASSWORD=glpat-xxxxxxxxxxxxxxxxxxxx

# ========================================
# Gitea/Gogs - Token-Only
# ========================================
GIT_SYNC_REPO=https://git.my-company.com/airflow/dags.git
GIT_SYNC_PASSWORD=abc123token456def789

# ========================================
# Alternative: Token + Username (if required)
# ========================================
GIT_SYNC_REPO=https://your-git-server.com/repo.git
GIT_SYNC_USERNAME=my-username
GIT_SYNC_PASSWORD=my-token
```

**Step 3: Auto-Detection**

The preparation script automatically detects your authentication method:
- ✅ If `GIT_SYNC_PASSWORD` is set (with or without username) → **HTTPS Token Auth**
- ✅ If `GIT_SYNC_SSH_KEY_PATH` points to a file → **SSH Key Auth**
- ✅ If neither is set → **Public Repository (no auth)**

**Token-only mode**: If only `GIT_SYNC_PASSWORD` is provided, the token is used as both username and password (works with GitHub, GitLab, and most providers).

No manual configuration of `GIT_SYNC_*_ENABLED` flags needed!

### Step 4.3: Prepare Git-Sync Deployment

Run the git-sync preparation script:

```bash
./scripts/10-prep-git-sync.sh
```

**Expected Output:**

```
🔧 Preparing Git-Sync deployment...
✅ Loaded environment from .env.local

📋 Git-Sync Configuration:
  Repository: https://github.com/astronomer/2-9-example-dags.git
  Branch: main
  Subpath: dags
  Sync interval: 60s
  Authentication: Public (no auth)

🔍 Checking Airflow deployments...
  ✅ Found: airflow-scheduler
  ✅ Found: airflow-dag-processor
  ✅ Found: airflow-api-server
  ℹ️  Not found (optional): airflow-worker

✅ Creating git-sync secret for public repository...
✅ Rendering git-sync configuration...
✅ Git-sync preparation complete

📝 Next step:
  ./scripts/20-install-git-sync.sh
```

This script:

-   Validates Git-Sync configuration
-   Checks which Airflow deployments exist
-   Creates authentication secrets (if needed)
-   Renders git-sync configuration

### Step 4.4: Deploy Git-Sync Sidecars

Run the git-sync installation script:

```bash
./scripts/20-install-git-sync.sh
```

**Expected Output:**

```
🚀 Deploying Git-Sync to Airflow components...
✅ Loaded environment from .env.local

🔧 Patching airflow-scheduler...
  ✅ Added git-sync sidecar container
  ✅ Added git-sync volumes
  ✅ Updated DAGs volume mount
  ✅ Restarting deployment...
  ⏳ Waiting for rollout...
deployment.apps/airflow-scheduler successfully rolled out

🔧 Patching airflow-dag-processor...
  ✅ Added git-sync sidecar container
  ✅ Added git-sync volumes
  ✅ Updated DAGs volume mount
  ✅ Restarting deployment...
  ⏳ Waiting for rollout...
deployment.apps/airflow-dag-processor successfully rolled out

🔧 Patching airflow-api-server...
  ✅ Added git-sync sidecar container
  ✅ Added git-sync volumes
  ✅ Updated DAGs volume mount
  ✅ Restarting deployment...
  ⏳ Waiting for rollout...
deployment.apps/airflow-api-server successfully rolled out

✅ Git-Sync deployment complete!

📋 Summary:
  Components patched: 3
  - scheduler (3/3 containers)
  - dag-processor (3/3 containers)
  - api-server (2/2 containers)

🔍 Verify deployment:
  ./scripts/verify-git-sync.sh
```

This script:

-   Patches Airflow deployments with git-sync sidecars
-   Adds shared volumes for DAG synchronization
-   Restarts deployments to apply changes
-   Only patches components that exist

### Step 4.5: Verify Git-Sync Deployment

Run the verification script:

```bash
./scripts/verify-git-sync.sh
```

**Expected Output:**

```
=======================================================================
Git-Sync Verification Tool
=======================================================================

=======================================================================
Checking Secrets
=======================================================================
✅ SSH key secret exists: airflow-git-ssh-key
  OR
✅ HTTPS credentials secret exists: airflow-git-credentials

=======================================================================
Checking scheduler
=======================================================================
✅ Found 1 running pod(s)
✅ git-sync container exists
✅ git-sync container is ready
✅ git-sync volume mounted at /git/dags
✅ DAGs directory accessible at /opt/airflow/dags
✅ Found 23 DAG file(s)
ℹ️  Recent git-sync logs:
  {"level":0,"msg":"update required","ref":"main","local":"","remote":"4f10ef1e"}
  {"level":0,"msg":"updated successfully","ref":"main","remote":"4f10ef1e","syncCount":1}

[... Similar output for dag-processor and api-server ...]

=======================================================================
Summary
=======================================================================
  scheduler: 23 DAG file(s)
  dag-processor: 23 DAG file(s)
  api-server: 23 DAG file(s)

✅ Git-sync is working! Total DAG files: 23

ℹ️  Useful commands:
  # View git-sync logs:
  kubectl -n airflow logs -l component=scheduler -c git-sync -f

  # List DAG files:
  kubectl -n airflow exec deploy/airflow-scheduler -- ls -la /opt/airflow/dags/

  # Check git-sync status:
  kubectl -n airflow exec deploy/airflow-scheduler -c git-sync -- ls -la /git/

✅ All checks passed! 🎉
```

### Step 4.6: Check DAG Files in Airflow

Verify DAGs are synced:

```bash
# List DAG files in scheduler
kubectl -n airflow exec deployment/airflow-scheduler -c scheduler -- ls -la /opt/airflow/dags/dags/dags/

# Count DAG files
kubectl -n airflow exec deployment/airflow-scheduler -c scheduler -- sh -c "find /opt/airflow/dags -name '*.py' 2>/dev/null | wc -l"
```

### Step 4.7: Monitor Git-Sync Logs

Watch git-sync in action:

```bash
# Watch live git-sync logs from scheduler
kubectl -n airflow logs -f deployment/airflow-scheduler -c git-sync

# Check last 20 lines
kubectl -n airflow logs deployment/airflow-scheduler -c git-sync --tail=20
```

You should see:

-   Initial clone: `"msg":"initializing repo directory"`
-   Successful sync: `"msg":"updated successfully"`
-   Periodic checks every 60s (based on `GIT_SYNC_WAIT`)

---

### Step 4.8: Understanding DAG Path Configuration

Git-sync creates a specific directory structure using symlinks. Understanding this helps troubleshoot path issues.

**How Git-Sync Organizes Files:**

```
/opt/airflow/dags/              # Volume mount point
├── .git/                       # Git metadata
├── .worktrees/                 # Git worktree directory
│   └── <commit-hash>/          # Actual repository content at specific commit
│       └── dags/               # Your DAGs subdirectory (from GIT_SYNC_SUBPATH)
│           ├── dag1.py
│           └── dag2.py
└── dags -> .worktrees/<hash>/  # Symlink created by git-sync (name from GITSYNC_LINK)
```

**Airflow Configuration:**

The `dags_folder` in Airflow configuration must match this structure:

```yaml
# In values/airflow-values.yaml
config:
    core:
        dags_folder: /opt/airflow/dags/dags/dags
        #                          │    │    └─ Your subdirectory from repo (GIT_SYNC_SUBPATH)
        #                          │    └────── Git-sync symlink name (from GITSYNC_LINK)
        #                          └─────────── Volume mount point
```

**Example with Different Repository Structures:**

| Repository Structure                 | GIT_SYNC_SUBPATH      | Airflow dags_folder                          |
| ------------------------------------ | --------------------- | -------------------------------------------- |
| `repo/dags/*.py`                     | `dags`                | `/opt/airflow/dags/dags/dags`                |
| `repo/airflow/example_dags/*.py`     | `airflow/example_dags` | `/opt/airflow/dags/dags/airflow/example_dags` |
| `repo/*.py` (DAGs in root)           | `` (empty)            | `/opt/airflow/dags/dags`                     |

**Verify Path Configuration:**

```bash
# Check symlink structure
kubectl exec -n airflow deployment/airflow-scheduler -c scheduler -- \
  ls -la /opt/airflow/dags/

# Check actual DAG files location
kubectl exec -n airflow deployment/airflow-scheduler -c scheduler -- \
  find /opt/airflow/dags -name "*.py" -type f

# Verify Airflow config matches
kubectl exec -n airflow deployment/airflow-scheduler -c scheduler -- \
  airflow config get-value core dags_folder
```

---

### Step 4.9: Git-Sync Architecture

Understanding the git-sync architecture helps with troubleshooting and optimization.

```
┌─────────────────────────────────────────────────────────────────┐
│ Airflow Pod (e.g., scheduler)                                   │
├─────────────────────────────────────────────────────────────────┤
│                                                                  │
│  ┌──────────────────┐              ┌─────────────────────┐     │
│  │  git-sync        │              │  scheduler          │     │
│  │  container       │              │  container          │     │
│  │                  │              │                     │     │
│  │ • Clones repo    │              │ • Reads DAGs from   │     │
│  │ • Pulls updates  │              │   shared volume     │     │
│  │ • Creates symlink│              │ • Schedules tasks   │     │
│  └────────┬─────────┘              └────────┬────────────┘     │
│           │                                 │                   │
│           │     ┌──────────────────────┐    │                   │
│           └────►│  dags-data volume    │◄───┘                   │
│                 │  (emptyDir)          │                        │
│                 │                      │                        │
│                 │ /git (git-sync)      │                        │
│                 │ /opt/airflow/dags    │                        │
│                 │      (airflow)       │                        │
│                 └──────────────────────┘                        │
│                                                                  │
│  ┌─────────────────────────────────────────────────┐           │
│  │ Additional containers in pod:                    │           │
│  │  • scheduler-log-groomer (cleans logs)           │           │
│  └─────────────────────────────────────────────────┘           │
└─────────────────────────────────────────────────────────────────┘
                           │
                           │ Periodic sync (every 60s)
                           ▼
                  ┌─────────────────┐
                  │  Git Repository │
                  │  (VCS/GitHub)   │
                  └─────────────────┘
```

**Key Architecture Features:**

1. **Sidecar Pattern**: Git-sync runs alongside Airflow containers in same pod
2. **Shared Volume**: `emptyDir` volume shared between containers
3. **No Persistent Storage**: Volumes are ephemeral, re-cloned on pod restart
4. **Non-Root Security**: Git-sync runs as user 65533 with minimal permissions
5. **Read-Only for Airflow**: Airflow containers mount DAGs as read-only
6. **Atomic Updates**: Git-sync uses worktrees for atomic DAG updates

---

### Step 4.10: Removing Git-Sync (Optional)

If you need to remove git-sync while keeping Airflow running:

```bash
./scripts/30-remove-git-sync.sh
```

**What This Script Does:**

1. **Removes git-sync containers** from all deployments
2. **Removes volume mounts** and shared volumes
3. **Deletes Kubernetes secrets** (SSH keys, credentials)
4. **Cleans up rendered files** (git-sync-patch.rendered.yaml)
5. **Restarts deployments** with original container counts
6. **Preserves Airflow** - No data loss, Airflow continues running

**Expected Behavior:**

```
Before removal:
- scheduler: 3/3 containers (git-sync, scheduler, log-groomer)
- dag-processor: 3/3 containers
- api-server: 2/2 containers

After removal:
- scheduler: 2/2 containers (scheduler, log-groomer)
- dag-processor: 2/2 containers
- api-server: 1/1 container
```

**Verification:**

```bash
# Check pod container counts
kubectl get pods -n airflow

# Verify git-sync removed
kubectl get pods -n airflow -o jsonpath='{.items[*].spec.containers[*].name}' | grep git-sync
# Should return nothing

# Verify secrets deleted
kubectl get secrets -n airflow | grep git
# Should return nothing
```

---

## Phase 5: Verification & Testing

### Step 5.1: Verify All Pods Are Running

```bash
kubectl get pods -n airflow
```

**Expected Output:**

```
NAME                                    READY   STATUS    RESTARTS   AGE
airflow-scheduler-xxx-xxx               3/3     Running   0          5m
airflow-dag-processor-xxx-xxx           3/3     Running   0          5m
airflow-api-server-xxx-xxx              2/2     Running   0          5m
airflow-worker-0                        2/2     Running   0          10m
airflow-triggerer-0                     2/2     Running   0          10m
airflow-statsd-xxx-xxx                  1/1     Running   0          10m
```

**Container Breakdown:**

-   **Scheduler**: 3 containers (git-sync, scheduler, log-groomer)
-   **DAG Processor**: 3 containers (git-sync, dag-processor, log-groomer)
-   **API Server**: 2 containers (git-sync, api-server)
-   **Worker**: 2 containers (worker, log-groomer)
-   **Triggerer**: 2 containers (triggerer, log-groomer)
-   **Statsd**: 1 container (statsd)

### Step 5.2: Test OAuth Login

**Test Admin User:**

1. Open browser: `https://airflow.local`
2. Click **"Sign In with keycloak"**
3. Login with Keycloak credentials:
    - Username: `admin-test`
    - Password: `password`
4. You should be redirected back to Airflow dashboard
5. Verify:
    - Top-right corner shows username: `admin-test`
    - Full access to all menus (Admin, Browse, Security, etc.)

**Check User Role:**

1. Go to **Security** → **List Users**
2. Find `admin-test`
3. Verify **Roles** column shows: `Admin`

**Test Operator User:**

1. Logout (click username → Logout)
2. You may need to manually clear Keycloak session:
    - Navigate to: `https://keycloak.local/realms/mlops/protocol/openid-connect/logout`
3. Go back to: `https://airflow.local`
4. Click **"Sign In with keycloak"**
5. Login with:
    - Username: `operator-test`
    - Password: `password`
6. Verify role: **Op** (Operator)
7. Check permissions (can manage DAGs but not all admin features)

**Test Regular User:**

1. Repeat logout process
2. Login with:
    - Username: `user-test`
    - Password: `password`
3. Verify role: **User**
4. Check permissions (read-only access)

**Test Viewer User:**

1. Repeat logout process
2. Login with:
    - Username: `viewer-test`
    - Password: `password`
3. Verify role: **Viewer**
4. Check permissions (view-only, no modifications)

### Step 5.3: Verify DAGs Are Loaded

1. In Airflow UI, go to **DAGs** page
2. You should see DAG files from your Git repository
3. Verify:
    - DAG count matches expected (e.g., 23 DAGs from astronomer/2-9-example-dags)
    - DAGs show correct status (paused/active)
    - Click a DAG to view details

### Step 5.4: Test DAG Execution

**Test a Simple DAG:**

1. Find a simple DAG (e.g., `example_bash_operator` or similar)
2. Enable the DAG (toggle switch)
3. Click the DAG name
4. Click **Trigger DAG** (play button)
5. Watch the execution:
    - Go to **Grid** view
    - Click the running instance
    - Monitor task status
6. Verify successful execution (green checkmark)

### Step 5.5: Test DAG Sync Updates

Test that git-sync automatically pulls updates:

**Option 1: Wait for Auto-Sync (60 seconds)**

1. Wait 60 seconds (based on `GIT_SYNC_WAIT=60s`)
2. Check git-sync logs:

```bash
kubectl -n airflow logs deployment/airflow-scheduler -c git-sync --tail=5
```

3. You should see periodic sync checks

**Option 2: Force Sync (Restart Pod)**

1. Restart scheduler to force immediate sync:

```bash
kubectl rollout restart deployment/airflow-scheduler -n airflow
```

2. Wait for pod to restart
3. Verify DAGs are still present

### Step 5.6: Check System Health

**Verify Database Connection:**

```bash
# Check scheduler can connect to PostgreSQL
kubectl logs -n airflow deployment/airflow-scheduler -c scheduler --tail=50 | grep -i database
```

**Verify Redis Connection:**

```bash
# Check worker can connect to Redis
kubectl logs -n airflow statefulset/airflow-worker -c worker --tail=50 | grep -i redis
```

**Verify Keycloak Connection:**

```bash
# Check API server OAuth connectivity
kubectl logs -n airflow deployment/airflow-api-server --tail=50 | grep -i oauth
```

### Step 5.7: Performance Check

**Check Resource Usage:**

```bash
# Pod resource usage
kubectl top pods -n airflow

# Node resource usage
kubectl top nodes
```

**Check Pod Logs for Errors:**

```bash
# No critical errors in scheduler
kubectl logs -n airflow deployment/airflow-scheduler -c scheduler --tail=100 | grep -i error

# No critical errors in API server
kubectl logs -n airflow deployment/airflow-api-server --tail=100 | grep -i error
```

---

## Troubleshooting

### Issue: Pods Not Starting

**Symptoms:**

-   Pods stuck in `Pending`, `ImagePullBackOff`, or `CrashLoopBackOff`

**Diagnosis:**

```bash
# Check pod status
kubectl get pods -n airflow

# Describe problematic pod
kubectl describe pod <pod-name> -n airflow

# Check events
kubectl get events -n airflow --sort-by='.lastTimestamp'
```

**Common Causes & Solutions:**

1. **ImagePullBackOff**:

    - **Cause**: Image not in Harbor or imagePullSecret missing
    - **Solution**:

        ```bash
        # Verify image exists
        curl -u admin:Harbor12345 https://harbor.local:30002/v2/mlops/airflow/tags/list

        # Recreate imagePullSecret
        kubectl -n airflow delete secret harbor-creds
        kubectl -n airflow create secret docker-registry harbor-creds \
          --docker-server=harbor.local:30002 \
          --docker-username=admin \
          --docker-password=Harbor12345
        ```

2. **CrashLoopBackOff**:

    - **Cause**: Database connection issues
    - **Solution**:

        ```bash
        # Verify PostgreSQL is running
        kubectl get pods -n databases-airflow | grep postgresql

        # Test connection from Airflow pod
        kubectl exec -n airflow deployment/airflow-scheduler -c scheduler -- \
          bash -c 'echo "SELECT 1;" | psql postgresql://airflow:airflow123@postgresql-airflow.databases-airflow.svc.cluster.local:5432/airflow'
        ```

3. **Pending**:
    - **Cause**: Insufficient cluster resources
    - **Solution**: Check node capacity and reduce resource requests

### Issue: OAuth Login Not Working

**Symptoms:**

-   "Sign In with keycloak" button doesn't appear
-   OAuth redirect fails
-   Users get "Public" role instead of assigned role

**Diagnosis:**

```bash
# Check API server logs
kubectl logs -n airflow deployment/airflow-api-server --tail=100

# Check webserver config
kubectl get configmap airflow-webserver-config -n airflow -o yaml
```

**Solutions:**

1. **No OAuth Button**:

    - Verify webserver config deployed:
        ```bash
        kubectl get configmap airflow-webserver-config -n airflow
        ```
    - Check API server has config mounted:
        ```bash
        kubectl describe deployment airflow-api-server -n airflow | grep -A5 webserver-config
        ```

2. **Redirect Fails**:

    - Verify Keycloak redirect URIs:
        - Go to Keycloak admin console
        - Clients → airflow-client → Settings
        - Verify redirect URIs: `https://airflow.local/*`
    - Check Keycloak is accessible:
        ```bash
        curl -k https://keycloak.local/realms/mlops/.well-known/openid-configuration
        ```

3. **Wrong Roles Assigned**:
    - Verify groups in JWT token:
        - Login to Airflow
        - Open browser developer tools (F12)
        - Go to Network tab → Find OAuth redirect
        - Decode JWT token at https://jwt.io
        - Verify `groups` claim exists
    - Verify groups scope configured:
        - Keycloak → Clients → airflow-client → Client Scopes
        - Verify `groups` is in "Assigned default client scopes"

### Issue: Git-Sync Not Syncing

**Symptoms:**

-   No DAGs appearing in Airflow
-   Git-sync container failing
-   Sync errors in logs

**Diagnosis:**

```bash
# Check git-sync logs
kubectl logs -n airflow deployment/airflow-scheduler -c git-sync --tail=50

# Check git-sync container status
kubectl get pods -n airflow -o jsonpath='{.items[*].status.containerStatuses[?(@.name=="git-sync")].ready}'

# Check DAG directory
kubectl exec -n airflow deployment/airflow-scheduler -c scheduler -- ls -la /opt/airflow/dags/
```

**Solutions:**

1. **Authentication Failed (Private Repository)**:

    **For Personal Access Token (HTTPS):**

    ```bash
    # Verify credentials secret exists
    kubectl get secret airflow-git-credentials -n airflow

    # Check if username/password are set
    kubectl get secret airflow-git-credentials -n airflow -o jsonpath='{.data.username}' | base64 -d
    # Should show: git (for GitHub/GitLab) or your username

    # Verify token is set (don't display it!)
    kubectl get secret airflow-git-credentials -n airflow -o jsonpath='{.data.password}' | base64 -d | wc -c
    # Should show: >20 (token length)
    ```

    **Common Token Issues:**
    - ✅ **GitHub**: Token must have `repo` scope for private repos
    - ✅ **GitLab**: Token must have `read_repository` scope
    - ✅ **Token Expired**: Regenerate token in Git provider settings
    - ✅ **Wrong Username**: Use `git` for GitHub/GitLab, not your actual username

    **Fix Token Authentication:**
    ```bash
    # 1. Update .env.local with new token
    GIT_SYNC_USERNAME=git
    GIT_SYNC_PASSWORD=ghp_NEW_TOKEN_HERE

    # 2. Recreate secret
    ./scripts/30-remove-git-sync.sh
    ./scripts/10-prep-git-sync.sh
    ./scripts/20-install-git-sync.sh
    ```

    **For SSH Key Authentication:**

    ```bash
    # Verify SSH secret exists
    kubectl get secret airflow-git-ssh-key -n airflow

    # Check SSH key format
    kubectl get secret airflow-git-ssh-key -n airflow -o jsonpath='{.data.ssh}' | base64 -d | head -1
    # Should show: -----BEGIN OPENSSH PRIVATE KEY-----

    # Verify known_hosts
    kubectl get secret airflow-git-ssh-key -n airflow -o jsonpath='{.data.known_hosts}' | base64 -d
    ```

2. **Wrong Repository Path**:

    - Verify `GIT_SYNC_SUBPATH` in `.env.local`
    - Check repository structure:
        ```bash
        kubectl exec -n airflow deployment/airflow-scheduler -c git-sync -- ls -la /git/dags/
        ```
    - Common subpaths:
        - Apache Airflow repo: `airflow/example_dags`
        - Astronomer repos: `dags`
        - Custom repos: varies (check your repo)

3. **Network Issues**:
    - Test connectivity from pod:
        ```bash
        kubectl exec -n airflow deployment/airflow-scheduler -c git-sync -- \
          sh -c 'git ls-remote https://github.com/astronomer/2-9-example-dags.git'
        ```

### Issue: Database Migration Errors

**Symptoms:**

-   Pods crashing during startup
-   "Database needs to be upgraded" errors
-   Migration job failed

**Solution:**

```bash
# Manually run migrations
./patches/run-migrate.sh

# Check migration job logs
kubectl logs -n airflow job/airflow-run-airflow-migrations --tail=100

# Verify FAB tables initialized
./patches/init-fab-auth.sh
```

### Issue: DAGs Not Appearing in UI

**Symptoms:**

-   Git-sync working, files synced
-   But DAGs don't show in Airflow UI

**Diagnosis:**

```bash
# Check DAG processor logs
kubectl logs -n airflow deployment/airflow-dag-processor -c dag-processor --tail=100

# Check scheduler logs
kubectl logs -n airflow deployment/airflow-scheduler -c scheduler --tail=100 | grep -i dag
```

**Solutions:**

1. **Wrong DAG Folder Path**:

    - Check `dags_folder` config:
        ```bash
        kubectl get configmap airflow-airflow-config -n airflow -o yaml | grep dags_folder
        ```
    - Should match: `/opt/airflow/dags/dags/dags` (or similar based on repo structure)

2. **DAG Parse Errors**:

    - Check for Python errors:
        ```bash
        kubectl exec -n airflow deployment/airflow-scheduler -c scheduler -- \
          airflow dags list
        ```
    - Fix DAG syntax errors in your repository

3. **Permissions Issues**:
    - Check file permissions:
        ```bash
        kubectl exec -n airflow deployment/airflow-scheduler -c scheduler -- \
          ls -la /opt/airflow/dags/dags/dags/
        ```
    - Files should be readable (644 or 755)

### Issue: TLS Certificate Errors

**Symptoms:**

-   Browser shows certificate warnings
-   "NET::ERR_CERT_AUTHORITY_INVALID"

**Solutions:**

1. **Self-Signed Certificates (Testing)**:

    - Accept browser warning (not recommended for production)
    - Add exception in browser

2. **Production Certificates**:
    - Ensure valid certificate:
        ```bash
        openssl x509 -in certs/airflow.local.crt -text -noout
        ```
    - Verify certificate matches domain:
        ```bash
        openssl x509 -in certs/airflow.local.crt -noout -subject
        # Should show: CN=airflow.local
        ```
    - Recreate TLS secret:
        ```bash
        kubectl delete secret airflow-tls -n airflow
        ./patches/create-tls-secret.sh
        ```

### Debug Commands Reference

```bash
# Get all resources in airflow namespace
kubectl get all -n airflow

# Describe deployment
kubectl describe deployment airflow-scheduler -n airflow

# Get pod logs
kubectl logs -n airflow <pod-name> -c <container-name>

# Follow logs in real-time
kubectl logs -n airflow <pod-name> -c <container-name> -f

# Execute command in pod
kubectl exec -n airflow deployment/airflow-scheduler -c scheduler -- <command>

# Get pod YAML
kubectl get pod <pod-name> -n airflow -o yaml

# Check events
kubectl get events -n airflow --sort-by='.lastTimestamp' | tail -20

# Port-forward to access service locally
kubectl port-forward -n airflow svc/airflow-api-server 8080:8080

# Restart deployment
kubectl rollout restart deployment/airflow-scheduler -n airflow

# Check rollout status
kubectl rollout status deployment/airflow-scheduler -n airflow

# Scale deployment
kubectl scale deployment airflow-scheduler --replicas=0 -n airflow
kubectl scale deployment airflow-scheduler --replicas=1 -n airflow
```

---

## Production Checklist

### Security Hardening

Before going to production, complete these security tasks:

**1. Change Default Credentials**

```bash
# Generate new Fernet key
python3 -c "from cryptography.fernet import Fernet; print(Fernet.generate_key().decode())"

# Generate new webserver secret
openssl rand -hex 32

# Update .env.local with new values
nano .env.local
```

**2. Update Admin Credentials**

-   Change `AIRFLOW_ADMIN_USERNAME` and `AIRFLOW_ADMIN_PASSWORD`
-   Use strong passwords (16+ characters, mixed case, numbers, symbols)

**3. Secure Keycloak**

-   Change Keycloak admin password
-   Rotate `KEYCLOAK_CLIENT_SECRET`
-   Enable 2FA for admin accounts

**4. Database Security**

-   Use strong database passwords
-   Enable SSL/TLS for PostgreSQL connections
-   Restrict database network access

**5. TLS Certificates**

-   Use valid certificates from trusted CA
-   Set up certificate rotation
-   Enable HSTS headers

**6. Kubernetes Security**

-   Enable Pod Security Policies
-   Configure Network Policies
-   Use RBAC for access control
-   Enable audit logging

**7. Secrets Management**

-   Use Kubernetes Secrets (not ConfigMaps) for sensitive data
-   Consider using external secret managers (Vault, AWS Secrets Manager)
-   Enable encryption at rest for etcd

### Performance Tuning

**1. Resource Allocation**
Adjust based on your workload:

```yaml
# In values/airflow-values.yaml
scheduler:
    resources:
        requests:
            memory: "1Gi" # Increase for many DAGs
            cpu: "500m" # Increase for complex scheduling
        limits:
            memory: "2Gi"
            cpu: "1000m"

workers:
    replicas: 3 # Scale based on task volume
    resources:
        requests:
            memory: "2Gi" # Increase for memory-intensive tasks
            cpu: "1000m"
```

**2. Database Optimization**

```bash
# PostgreSQL tuning
# Increase max_connections
# Tune shared_buffers, work_mem
# Enable connection pooling
```

**3. Redis Optimization**

```bash
# Increase maxmemory
# Configure eviction policy
# Enable persistence if needed
```

**4. Airflow Configuration**

```bash
# In .env.local or airflow.cfg
# Tune parallelism settings
AIRFLOW__CORE__PARALLELISM=32
AIRFLOW__CORE__DAG_CONCURRENCY=16
AIRFLOW__CORE__MAX_ACTIVE_TASKS_PER_DAG=16

# Enable DAG serialization
AIRFLOW__CORE__MIN_SERIALIZED_DAG_UPDATE_INTERVAL=30
```

### Monitoring & Observability

**1. Enable Metrics Collection**

```bash
# StatsD is already deployed
# Configure Prometheus to scrape metrics
kubectl apply -f monitoring/prometheus-servicemonitor.yaml
```

**2. Set Up Logging**

```bash
# Configure log aggregation (ELK, Loki, etc.)
# Centralize logs from all components
# Set up log retention policies
```

**3. Health Checks**

```bash
# Create monitoring dashboard
# Set up alerts for:
# - Pod crashes
# - High memory usage
# - Database connection issues
# - OAuth failures
# - DAG parse errors
```

**4. Backup Strategy**

```bash
# Backup PostgreSQL database regularly
# Backup Airflow configurations
# Backup DAG files (via Git)
# Test restore procedures
```

### High Availability

**1. Database HA**

-   Deploy PostgreSQL with replication
-   Configure automatic failover
-   Regular backups and restore testing

**2. Redis HA**

-   Deploy Redis in cluster mode or with Sentinel
-   Configure persistence

**3. Airflow Components**

```yaml
# Scale critical components
scheduler:
    replicas: 2 # Multiple schedulers (Airflow 2.0+)

workers:
    replicas: 5 # Auto-scaling based on load

triggerer:
    replicas: 2 # HA for deferrable operators
```

**4. Multi-Zone Deployment**

-   Spread pods across availability zones
-   Use pod anti-affinity rules
-   Configure topology spread constraints

### Disaster Recovery

**1. Backup Plan**

```bash
# Daily PostgreSQL backups
pg_dump -h $DB_HOST -U airflow airflow > backup_$(date +%Y%m%d).sql

# Backup Kubernetes resources
kubectl get all -n airflow -o yaml > airflow-backup.yaml

# Git repository backups
# (DAGs are already version-controlled)
```

**2. Recovery Procedures**

```bash
# Document step-by-step recovery process
# Test recovery in staging environment
# Define RTO (Recovery Time Objective)
# Define RPO (Recovery Point Objective)
```

### Compliance & Audit

**1. Access Control**

-   Document role-based access policies
-   Regularly review user permissions
-   Audit Keycloak group memberships
-   Log all administrative actions

**2. Data Governance**

-   Classify data processed by DAGs
-   Implement data retention policies
-   Ensure GDPR/compliance requirements met
-   Document data flows

**3. Audit Logging**

-   Enable Kubernetes audit logs
-   Enable Airflow audit logs
-   Centralize logs for compliance
-   Set up tamper-proof log storage

### Production Deployment Checklist

Before deploying to production:

-   [ ] Changed all default passwords and secrets
-   [ ] Valid TLS certificates installed
-   [ ] Database backups configured and tested
-   [ ] Monitoring and alerting set up
-   [ ] Resource limits properly configured
-   [ ] High availability configured for critical components
-   [ ] Network policies implemented
-   [ ] Pod security policies enabled
-   [ ] RBAC roles configured
-   [ ] Secrets stored securely (Vault/etc.)
-   [ ] Disaster recovery plan documented
-   [ ] Restore procedures tested
-   [ ] Performance tuning completed
-   [ ] Load testing performed
-   [ ] Security scanning completed
-   [ ] Compliance requirements verified
-   [ ] Runbooks created for operations team
-   [ ] On-call rotation established
-   [ ] User documentation completed
-   [ ] Training provided to users

---

## Maintenance Tasks

### Regular Maintenance

**Daily:**

```bash
# Check pod health
kubectl get pods -n airflow

# Check for failed tasks
# (via Airflow UI or CLI)
```

**Weekly:**

```bash
# Review logs for errors
kubectl logs -n airflow deployment/airflow-scheduler -c scheduler --tail=1000 | grep -i error

# Check resource usage
kubectl top pods -n airflow

# Verify backups completed
ls -lh /backups/postgresql/

# Review security events
kubectl get events -n airflow --field-selector type=Warning
```

**Monthly:**

```bash
# Update Helm chart (if new version available)
helm repo update
helm search repo apache-airflow/airflow

# Review and rotate secrets
# Update Keycloak client secret
# Rotate database passwords

# Performance review
# Analyze slow DAGs
# Optimize resource allocation

# Security audit
# Review user access
# Check for CVEs in images
```

**Quarterly:**

```bash
# Disaster recovery test
# Perform full restore from backup

# Compliance review
# Audit logs review
# Access control review

# Capacity planning
# Project resource needs
# Plan for scaling
```

### Upgrade Procedures

**Upgrading Airflow:**

1. **Prepare**

```bash
# Backup database
pg_dump airflow > backup_before_upgrade.sql

# Review release notes
# Check breaking changes
```

2. **Test in Staging**

```bash
# Deploy to staging environment
# Run full test suite
# Verify DAGs still work
```

3. **Upgrade Production**

```bash
# Update AIRFLOW_TAG in .env.local
# Rebuild custom image
./img-prep/build-custom-image.sh

# Update values
./scripts/10-prep.sh

# Apply upgrade
helm upgrade airflow charts/airflow-1.17.0.tgz \
  -n airflow \
  -f values/airflow-values.rendered.yaml

# Run migrations
./patches/run-migrate.sh

# Verify
kubectl get pods -n airflow
```

**Upgrading Keycloak:**

1. Backup Keycloak database
2. Test in staging
3. Upgrade Keycloak deployment
4. Verify OAuth still works
5. Test role mappings

---

## Summary

You have successfully deployed a complete, production-ready Airflow installation with:

✅ **Airflow 3.0.2** with CeleryExecutor
✅ **Keycloak OAuth** authentication with role-based access control
✅ **Git-Sync** automated DAG synchronization
✅ **High Security** with TLS encryption
✅ **Air-Gapped** deployment capability
✅ **Fully Automated** installation scripts
✅ **Production Ready** configuration

### Complete Script Execution Order

This section provides the exact order to execute all scripts for a complete deployment from scratch.

#### Phase 1: Environment Preparation

```bash
# 1. Configure environment variables
cp .env.template .env.local
nano .env.local  # Edit with your values

# 2. Create TLS certificates (if needed)
./patches/create-tls-secret.sh
```

#### Phase 2: Keycloak Setup

**Manual steps in Keycloak UI** (see Phase 2 section for details):
- Create realm `mlops`
- Create groups (airflow_admin, airflow_op, airflow_user, airflow_viewer)
- Configure groups mapper
- Create test users

**Optional: Automated client creation**
```bash
# 3. Create Keycloak OAuth client (optional - can be done manually)
./patches/setup-keycloak-client-simple.sh
```

**Manual step**: Copy client secret to `.env.local`

#### Phase 3: Airflow Deployment

```bash
# 4. Build custom OAuth-enabled Airflow image
./img-prep/build-custom-image.sh

# 5. Prepare Airflow deployment (render values, validate)
./scripts/10-prep.sh

# 6. Deploy Airflow via Helm
./scripts/20-install.sh
```

**Included automatically in `20-install.sh`:**
- `./patches/run-migrate.sh` - Database migrations
- `./patches/init-fab-auth.sh` - FAB authentication initialization

#### Phase 4: Git-Sync Deployment (Optional)

```bash
# 7. Prepare Git-Sync deployment (validate config, create secrets)
./scripts/10-prep-git-sync.sh

# 8. Deploy Git-Sync sidecars to Airflow components
./scripts/20-install-git-sync.sh

# 9. Verify Git-Sync deployment
./scripts/verify-git-sync.sh
```

#### Phase 5: Verification

```bash
# 10. Check all pods are running
kubectl get pods -n airflow

# 11. Check Airflow logs
kubectl logs -n airflow deployment/airflow-api-server --tail=50
kubectl logs -n airflow deployment/airflow-scheduler -c scheduler --tail=50

# 12. Check Git-Sync logs (if deployed)
kubectl logs -n airflow deployment/airflow-scheduler -c git-sync --tail=20

# 13. Access Airflow UI
# Open browser: https://airflow.local
# Login with Keycloak OAuth
```

#### Maintenance Scripts

```bash
# Verify Git-Sync is working
./scripts/verify-git-sync.sh

# Remove Git-Sync (preserves Airflow)
./scripts/30-remove-git-sync.sh

# Re-run migrations manually (if needed)
./patches/run-migrate.sh

# Reinitialize FAB auth (if needed)
./patches/init-fab-auth.sh

# Wipe Airflow completely (DESTRUCTIVE!)
./scripts/wipe-airflow.sh
```

#### Complete Removal

```bash
# Remove Git-Sync first (if deployed)
./scripts/30-remove-git-sync.sh

# Remove Airflow deployment
helm uninstall airflow -n airflow

# Delete namespace (removes all resources)
kubectl delete namespace airflow
```

---

### Scripts Reference Table

Complete list of all deployment and maintenance scripts:

| Script | Phase | Purpose | Required |
|--------|-------|---------|----------|
| **Image Build** ||||
| `./img-prep/build-custom-image.sh` | 3 | Build OAuth-enabled Airflow image | Yes |
| **Keycloak Setup** ||||
| `./patches/setup-keycloak-client-simple.sh` | 2 | Create Keycloak OAuth client (automated) | Optional |
| **Airflow Deployment** ||||
| `./scripts/10-prep.sh` | 3 | Prepare deployment (render values, validate) | Yes |
| `./scripts/20-install.sh` | 3 | Deploy Airflow via Helm | Yes |
| `./patches/run-migrate.sh` | 3 | Run database migrations (called by 20-install.sh) | Auto |
| `./patches/init-fab-auth.sh` | 3 | Initialize FAB authentication (called by 20-install.sh) | Auto |
| **Git-Sync Deployment** ||||
| `./scripts/10-prep-git-sync.sh` | 4 | Prepare Git-Sync (validate config, create secrets) | Yes (if using Git-Sync) |
| `./scripts/20-install-git-sync.sh` | 4 | Deploy Git-Sync sidecars to Airflow | Yes (if using Git-Sync) |
| `./scripts/verify-git-sync.sh` | 4 | Verify Git-Sync deployment | Recommended |
| `./scripts/setup-git-ssh.sh` | 4 | Helper to setup SSH keys for private repos | Optional |
| **Maintenance** ||||
| `./scripts/30-remove-git-sync.sh` | - | Remove Git-Sync from Airflow | As needed |
| `./scripts/wipe-airflow.sh` | - | Complete Airflow removal (DESTRUCTIVE!) | As needed |
| `./patches/create-tls-secret.sh` | 1 | Create TLS certificates | If needed |

---

### Air-Gapped Environment Checklist

Before deploying in air-gapped production, ensure all these items are ready:

**Images in Harbor Registry:**
- [ ] `${HARBOR_URL}/${HARBOR_PROJECT}/airflow:3.0.2` - Base Airflow image
- [ ] `${HARBOR_URL}/${HARBOR_PROJECT}/airflow:3.0.2-oauth` - Custom OAuth-enabled image
- [ ] `${HARBOR_URL}/${HARBOR_PROJECT}/statsd-exporter:v0.28.0` - StatsD metrics exporter
- [ ] `${HARBOR_URL}/${HARBOR_PROJECT}/git-sync:v4.2.1` - Git-Sync sidecar (if using Git-Sync)

**Helm Charts:**
- [ ] Airflow Helm chart downloaded: `charts/airflow-1.17.0.tgz`
- [ ] Set `OFFLINE_MODE=true` in `.env.local`

**External Services Running:**
- [ ] PostgreSQL database deployed and accessible
- [ ] Redis deployed and accessible
- [ ] Keycloak deployed and accessible
- [ ] Harbor registry deployed and accessible

**Network Configuration:**
- [ ] Internal DNS resolves: `airflow.local`, `keycloak.local`, `harbor.local`
- [ ] TLS certificates created for all domains
- [ ] Network policies allow pod-to-pod communication
- [ ] Firewall rules allow access to external services

**Git Repository Access (for Git-Sync):**
- [ ] VCS/Git server accessible from Kubernetes cluster
- [ ] SSH keys or HTTPS credentials configured
- [ ] Repository contains valid DAG files
- [ ] Test git clone/pull works from cluster

**Keycloak Configuration:**
- [ ] Realm created: `mlops`
- [ ] Groups created: `airflow_admin`, `airflow_op`, `airflow_user`, `airflow_viewer`
- [ ] Groups mapper configured (Full group path = OFF)
- [ ] OAuth client created: `airflow-client`
- [ ] Client secret saved in `.env.local`
- [ ] Test users created with group assignments

**Configuration Files:**
- [ ] `.env.local` fully configured with production values
- [ ] All secrets changed from defaults (Fernet key, passwords, etc.)
- [ ] TLS certificate paths correct in `.env.local`
- [ ] Database connection string verified
- [ ] Redis connection string verified

**Pre-Deployment Testing:**
- [ ] Test deployment completed in staging environment
- [ ] All pods start successfully
- [ ] OAuth login works with test users
- [ ] Git-Sync syncs DAGs correctly (if using)
- [ ] DAGs appear in Airflow UI
- [ ] Test DAG execution succeeds
- [ ] Rollback procedure documented

**Security Hardening:**
- [ ] Changed all default passwords and secrets
- [ ] TLS enabled for all external communication
- [ ] Pod security policies configured
- [ ] Network policies defined
- [ ] RBAC roles configured
- [ ] Secrets stored securely (not in code/ConfigMaps)

**Backup & Recovery:**
- [ ] Database backup procedure configured
- [ ] Backup restoration tested
- [ ] Disaster recovery plan documented
- [ ] RTO/RPO defined

**Operations Readiness:**
- [ ] Monitoring and alerting configured
- [ ] Log aggregation set up
- [ ] Runbooks created for common operations
- [ ] On-call rotation established
- [ ] User training completed
- [ ] Documentation accessible to ops team

---

### Quick Command Reference

**One-liner for complete deployment:**

```bash
# Copy and configure environment
cp .env.template .env.local && nano .env.local

# Deploy Airflow (after Keycloak setup)
./img-prep/build-custom-image.sh && \
./scripts/10-prep.sh && \
./scripts/20-install.sh

# Deploy Git-Sync (optional)
./scripts/10-prep-git-sync.sh && \
./scripts/20-install-git-sync.sh && \
./scripts/verify-git-sync.sh
```

**Quick status check:**

```bash
# Check pods
kubectl get pods -n airflow

# Check Airflow logs
kubectl logs -n airflow deployment/airflow-scheduler -c scheduler --tail=50

# Check Git-Sync logs
kubectl logs -n airflow deployment/airflow-scheduler -c git-sync --tail=20

# Access UI
echo "Open browser: https://airflow.local"
```

**Quick removal:**

```bash
# Remove Git-Sync only
./scripts/30-remove-git-sync.sh

# Remove Airflow completely
helm uninstall airflow -n airflow && kubectl delete namespace airflow
```

### Additional Resources

-   **Airflow Documentation**: https://airflow.apache.org/docs/
-   **Keycloak Documentation**: https://www.keycloak.org/documentation
-   **Git-Sync Documentation**: https://github.com/kubernetes/git-sync
-   **Helm Chart Documentation**: https://airflow.apache.org/docs/helm-chart/

### Getting Help

If you encounter issues:

1. Check the [Troubleshooting](#troubleshooting) section
2. Review pod logs: `kubectl logs -n airflow <pod-name>`
3. Check events: `kubectl get events -n airflow`
4. Verify configuration: Review `.env.local` and rendered YAML files

---

**Deployment Guide Version:** 1.0
**Last Updated:** 2025-10-05
**Airflow Version:** 3.0.2
**Keycloak Version:** 26.x
**Git-Sync Version:** v4.2.1
