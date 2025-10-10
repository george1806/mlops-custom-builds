# Airflow Custom Image - Build & Deploy Guide

This guide explains how to build and deploy the custom Airflow image with data science libraries and OAuth authentication.

## Table of Contents
- [Overview](#overview)
- [Configuration](#configuration)
- [Building the Custom Image](#building-the-custom-image)
- [Deploying/Restarting Airflow](#deployingrestarting-airflow)
- [Customization](#customization)
- [Troubleshooting](#troubleshooting)

---

## Overview

The custom Airflow image includes:
- **OAuth/Keycloak Authentication**: Preserved from original setup
- **Data Science Libraries**: pandas, numpy, scipy, scikit-learn, statsmodels, polars
- **ML Frameworks**: xgboost, lightgbm, catboost, h2o (with Java 17)
- **Database Connectors**: cx_Oracle, oracledb (with Oracle Instant Client 21c)
- **Visualization**: matplotlib, seaborn, plotly
- **Utilities**: minio, pyarrow, openpyxl, jupyterlab-git
- **Airflow 3.0.2 Compatible**: SQLAlchemy 1.4.53

---

## Configuration

All configuration is centralized in `.env.local`. **No hard-coded values** in scripts.

### Where to Change Settings

**File**: `apps/airflow/.env.local`

```bash
# Airflow Configuration
AIRFLOW_NAMESPACE=airflow          # ← Change namespace here
AIRFLOW_RELEASE=airflow
AIRFLOW_TAG=3.0.2
AIRFLOW_HOST=airflow.local

# Harbor Configuration
HARBOR_URL=harbor.local:30002      # ← Change Harbor URL here
HARBOR_PROJECT=mlops
HARBOR_USER=admin
HARBOR_ADMIN_PASSWORD=Harbor12345
```

### Important Configuration Points

| Setting | Location | Default Value | Description |
|---------|----------|---------------|-------------|
| **Namespace** | `.env.local` → `AIRFLOW_NAMESPACE` | `airflow` | Kubernetes namespace for Airflow |
| **Harbor URL** | `.env.local` → `HARBOR_URL` | `harbor.local:30002` | Harbor registry address |
| **Image Tag** | `.env.local` → `AIRFLOW_TAG` | `3.0.2` | Base Airflow version |
| **Custom Image** | Auto-generated | `${AIRFLOW_TAG}-oauth` | Custom image tag (e.g., `3.0.2-oauth`) |

**⚠️ After changing `.env.local`, both build and restart scripts will automatically use the new values.**

---

## Building the Custom Image

### Location
```
apps/airflow/img-prep/
```

### Files
- `Dockerfile` - Image definition
- `requirements.airflow.txt` - Python dependencies
- `webserver_config.py` - OAuth configuration
- `build-custom-image.sh` - Build script

### Step-by-Step Build Process

#### Step 1: Navigate to the Directory
```bash
cd apps/airflow/img-prep
```

#### Step 2: (Optional) Modify Python Dependencies
Edit `requirements.airflow.txt` to add/remove/update libraries:

```bash
# Example: Update h2o version
vim requirements.airflow.txt

# Change this line:
h2o==3.36.1.2

# To a different version:
h2o==3.40.0.1
```

**Important Version Constraints:**
- `sqlalchemy==1.4.53` (Required for Airflow 3.0.2 - DO NOT upgrade to 2.x)
- Python packages should be compatible with Python 3.12

#### Step 3: Run the Build Script
```bash
./build-custom-image.sh
```

**What the script does:**
1. Loads configuration from `.env.local`
2. Logs into Harbor registry
3. Builds Docker image with:
   - System dependencies (Java 17, Oracle Instant Client)
   - OAuth libraries (preserved)
   - Data science packages from `requirements.airflow.txt`
4. Verifies all critical components
5. Pushes to Harbor registry

**Build Output:**
```
🚀 Building custom Airflow image with OAuth dependencies...
✅ Loaded environment from .env.local
📋 Build configuration:
  Base image: harbor.local:30002/mlops/airflow:3.0.2
  Custom image: harbor.local:30002/mlops/airflow:3.0.2-oauth
  Build date: YYYYMMDD-HHMMSS

...

✅ All critical components verified successfully!
🎉 Custom Airflow image with OAuth support ready!
📍 Image location: harbor.local:30002/mlops/airflow:3.0.2-oauth
```

**Build Time:** ~8-12 minutes (depending on network speed for downloading packages)

---

## Deploying/Restarting Airflow

### Location
```
utils/helpers/restart-airflow.sh
```

### Automated Restart Script

The script provides **fully automated** rolling restart with cache management and verification.

### Usage Options

#### Option 1: Interactive Mode (with confirmation)
```bash
bash utils/helpers/restart-airflow.sh
```
- Prompts for confirmation before restart
- Good for manual operations

#### Option 2: Automated Mode (recommended for CI/CD)
```bash
bash utils/helpers/restart-airflow.sh --force-pull --skip-confirmation
```
- No prompts or manual intervention
- Forces fresh image pull by clearing all caches
- Recommended after building new image

#### Option 3: Automated with Verification (most thorough)
```bash
bash utils/helpers/restart-airflow.sh --force-pull --skip-confirmation --verify
```
- Same as Option 2, plus:
- Verifies all data science libraries after restart
- Confirms h2o, pandas, numpy, Oracle libraries, etc.

### Command-Line Options

| Option | Description | Default |
|--------|-------------|---------|
| `--force-pull` | Remove cached images and force fresh pull | Off |
| `--skip-confirmation` | Skip user confirmation prompt | Off |
| `--verify` | Verify data science libraries after restart | Off |
| `--timeout <seconds>` | Rollout timeout per component | 300 |
| `--namespace <name>` | Override namespace from .env.local | From .env.local |
| `--help` | Show help message | - |

### What the Script Does (Automated)

1. **✅ Validates Configuration**
   - Loads settings from `.env.local`
   - Checks namespace exists
   - Verifies kubectl access

2. **✅ Harbor Health Check** (if `--force-pull`)
   - Checks Harbor registry availability
   - Retries up to 30 times (2.5 minutes)
   - Fails early if Harbor is down

3. **✅ Aggressive Cache Removal** (if `--force-pull`)
   - Removes from Docker daemon
   - Removes from containerd/crictl (k3s)
   - Removes from podman/CRI-O (if present)
   - **Targeted**: Only removes Airflow images
   - **Thorough**: Removes all tags and digest references

4. **✅ Rolling Restart** (in dependency order)
   - `airflow-scheduler` → restart & wait
   - `airflow-dag-processor` → restart & wait
   - `airflow-worker` → restart & wait
   - `airflow-triggerer` → restart & wait
   - `airflow-api-server` → restart & wait
   - `airflow-webserver` → restart & wait (if exists)

5. **✅ Verification** (if `--verify`)
   - Tests all critical libraries in running scheduler pod
   - Verifies h2o, pandas, numpy, Oracle connectors, ML frameworks

### Complete Workflow Example

```bash
# 1. Build new image
cd apps/airflow/img-prep
./build-custom-image.sh

# 2. Deploy with automated restart
cd ../../..  # Back to repo root
bash utils/helpers/restart-airflow.sh --force-pull --skip-confirmation --verify

# 3. Verify deployment
kubectl get pods -n airflow
```

### Expected Output

```
==========================================
   Airflow Rolling Restart Utility
==========================================
ℹ️  Namespace: airflow
ℹ️  Force image pull: true
ℹ️  Rollout timeout: 300s
ℹ️  Verify libraries: true

ℹ️  Checking Harbor registry availability at http://harbor.local:30002/health...
✅ Harbor registry is available

ℹ️  Removing cached Airflow images to force fresh pull...
ℹ️  Removing image: harbor.local:30002/mlops/airflow:3.0.2-oauth
✅ Removed from Docker cache
✅ Removed from containerd cache

ℹ️  Restarting deployment: airflow-scheduler
✅ airflow-scheduler restarted successfully

...

✅ Airflow restart process completed!

ℹ️  Verifying data science libraries installation...
Python Version: 3.12.11
✅ pandas: 2.2.1
✅ numpy: 1.26.4
✅ h2o: 3.36.1.2
✅ cx_Oracle: 8.3.0
✅ oracledb: 2.1.1
✅ SQLAlchemy: 1.4.53
✅ xgboost: 2.0.3
✅ lightgbm: 4.3.0
✅ catboost: 1.2.3

✅ Library verification completed
✅ 🎉 All operations complete!
```

---

## Customization

### Adding New Python Libraries

1. Edit `apps/airflow/img-prep/requirements.airflow.txt`
2. Add your library with version pinning:
   ```
   my-library==1.2.3
   ```
3. Rebuild the image:
   ```bash
   cd apps/airflow/img-prep
   ./build-custom-image.sh
   ```

### Changing h2o Version

Edit `apps/airflow/img-prep/requirements.airflow.txt`:
```bash
# Current
h2o==3.36.1.2

# Change to
h2o==3.40.0.1
```

Then rebuild.

### Changing Namespace

**Method 1: Update .env.local (Recommended)**
```bash
# Edit apps/airflow/.env.local
AIRFLOW_NAMESPACE=my-custom-namespace
```

Both scripts will automatically use the new namespace.

**Method 2: Command-Line Override (Temporary)**
```bash
bash utils/helpers/restart-airflow.sh --namespace my-custom-namespace
```

### Changing Harbor URL

Edit `apps/airflow/.env.local`:
```bash
HARBOR_URL=my-harbor.example.com:5000
```

Both scripts will automatically use the new URL.

---

## Troubleshooting

### Issue: Pods Still Using Old Image After Restart

**Symptom:**
```bash
kubectl describe pod <pod-name> -n airflow
# Shows old image SHA
```

**Solution:**
Use `--force-pull` to aggressively clear caches:
```bash
bash utils/helpers/restart-airflow.sh --force-pull --skip-confirmation
```

### Issue: Harbor Registry Unavailable

**Symptom:**
```
❌ Harbor registry is not responding after 30 attempts
```

**Solution:**
1. Check Harbor is running:
   ```bash
   kubectl get pods -n harbor
   ```

2. Test Harbor health endpoint:
   ```bash
   curl http://harbor.local:30002/health
   ```

3. Restart Harbor if needed

### Issue: Build Fails - Oracle Instant Client Download

**Symptom:**
```
ERROR: Failed to download Oracle Instant Client
```

**Solution:**
1. Download manually from: https://www.oracle.com/database/technologies/instant-client/downloads.html
2. Place in `apps/airflow/img-prep/`
3. Update Dockerfile to use `COPY` instead of `wget`

### Issue: SQLAlchemy Version Conflict

**Symptom:**
```
sqlalchemy.exc.ArgumentError: Type annotation for "TaskInstance.dag_model" can't be correctly interpreted
```

**Solution:**
Airflow 3.0.2 requires SQLAlchemy <2.0. Ensure `requirements.airflow.txt` has:
```
sqlalchemy==1.4.53
```

**DO NOT upgrade to 2.x**

### Issue: Rollout Timeout

**Symptom:**
```
❌ airflow-scheduler rollout timed out or failed
```

**Solution:**
1. Increase timeout:
   ```bash
   bash utils/helpers/restart-airflow.sh --timeout 600  # 10 minutes
   ```

2. Check pod status:
   ```bash
   kubectl get pods -n airflow
   kubectl describe pod <failing-pod> -n airflow
   kubectl logs <failing-pod> -n airflow -c scheduler
   ```

### Issue: Library Import Fails in Pod

**Symptom:**
```
❌ h2o: No module named 'h2o'
```

**Solution:**
1. Verify image was built correctly:
   ```bash
   docker pull harbor.local:30002/mlops/airflow:3.0.2-oauth
   docker run --rm harbor.local:30002/mlops/airflow:3.0.2-oauth python -c "import h2o; print(h2o.__version__)"
   ```

2. If image is correct, ensure cache was cleared:
   ```bash
   bash utils/helpers/restart-airflow.sh --force-pull --skip-confirmation
   ```

---

## Quick Reference

### Most Common Commands

```bash
# 1. Build new image
cd apps/airflow/img-prep && ./build-custom-image.sh

# 2. Deploy with full automation
bash utils/helpers/restart-airflow.sh --force-pull --skip-confirmation --verify

# 3. Check deployment status
kubectl get pods -n airflow

# 4. Verify library in running pod
kubectl exec -n airflow <scheduler-pod> -c scheduler -- python -c "import h2o; print(h2o.__version__)"

# 5. View pod logs
kubectl logs -n airflow <pod-name> -c scheduler --tail=100

# 6. Get help
bash utils/helpers/restart-airflow.sh --help
```

### File Locations

| File | Purpose | Location |
|------|---------|----------|
| Configuration | All settings | `apps/airflow/.env.local` |
| Dockerfile | Image definition | `apps/airflow/img-prep/Dockerfile` |
| Python deps | Library versions | `apps/airflow/img-prep/requirements.airflow.txt` |
| Build script | Build image | `apps/airflow/img-prep/build-custom-image.sh` |
| Restart script | Deploy/restart | `utils/helpers/restart-airflow.sh` |

---

## FAQ

**Q: Do I need to rebuild after changing .env.local?**
A: Only if you changed image-related settings (AIRFLOW_TAG, HARBOR_URL, etc.). For namespace changes, just re-run the restart script.

**Q: Can I run this in CI/CD?**
A: Yes! Use the automated mode:
```bash
bash utils/helpers/restart-airflow.sh --force-pull --skip-confirmation --verify
```

**Q: How long does the restart take?**
A: Typically 3-5 minutes for all components to roll out.

**Q: Will this cause downtime?**
A: Minimal. The script performs rolling restarts - one component at a time.

**Q: Can I add system dependencies (not Python packages)?**
A: Yes, edit the Dockerfile. See the existing examples for Java, Oracle Client, etc.

**Q: Is the OAuth configuration preserved?**
A: Yes! All OAuth/Keycloak settings are preserved in the custom image.

**Q: What if I need to use a different base Airflow version?**
A: Update `AIRFLOW_TAG` in `.env.local` and rebuild. Ensure compatibility with libraries.

---

## Support

For issues or questions:
1. Check the [Troubleshooting](#troubleshooting) section
2. Review logs: `kubectl logs -n airflow <pod-name>`
3. Verify configuration in `.env.local`
4. Check Harbor registry health

---

**Last Updated:** 2025-10-10
**Airflow Version:** 3.0.2
**h2o Version:** 3.36.1.2
**Python Version:** 3.12.11
