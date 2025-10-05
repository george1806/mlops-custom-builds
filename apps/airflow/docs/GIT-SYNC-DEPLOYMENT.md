# Git-Sync Deployment Guide for Air-Gapped Environments

## Overview

This guide describes how to deploy git-sync sidecars to Airflow for DAG synchronization in air-gapped environments.

**What Git-Sync Does:**
- Runs as a sidecar container alongside Airflow components
- Continuously syncs DAGs from a Git repository
- Shares DAGs via volume mounts with Airflow containers
- Non-disruptive - can be added/removed without affecting Airflow

**Components That Get Git-Sync:**
- `airflow-scheduler` - Needs DAGs to schedule runs
- `airflow-dag-processor` - Parses and processes DAGs
- `airflow-api-server` - Serves Web UI (Airflow 3.0)
- `airflow-worker` - Optional (only if workers need DAGs)

---

## Prerequisites

1. **Airflow Already Deployed** - Git-sync is added to existing deployment
2. **Git Repository** - With DAGs to sync (public or private)
3. **Harbor Registry** - Git-sync image must be in Harbor: `${HARBOR_URL}/${HARBOR_PROJECT}/git-sync:${GIT_SYNC_TAG}`

---

## Configuration

All configuration is in `.env.local`. Copy from `.env.template` and customize:

### Required Variables

```bash
# Harbor Configuration
HARBOR_URL=harbor.local:30002
HARBOR_PROJECT=mlops

# Airflow Configuration
AIRFLOW_NAMESPACE=airflow
AIRFLOW_RELEASE=airflow
AIRFLOW_URL=https://airflow.local

# Git Repository
GIT_SYNC_REPO=https://github.com/your-org/your-dags-repo.git
GIT_SYNC_BRANCH=main
GIT_SYNC_SUBPATH=dags  # Subdirectory containing DAGs (or empty if root)

# Git-Sync Image
GIT_SYNC_TAG=v4.2.1
```

### Authentication (Choose One)

**For Public Repositories:**
```bash
# No authentication needed
```

**For Private Repositories (SSH):**
```bash
GIT_SYNC_SSH_KEY_PATH=${HOME}/.ssh/id_rsa_airflow_dags
GIT_SYNC_KNOWN_HOSTS=
```

**For Private Repositories (HTTPS):**
```bash
GIT_SYNC_USERNAME=your-git-username
GIT_SYNC_PASSWORD=your-git-token
```

### Optional Settings

```bash
# Sync behavior
GIT_SYNC_WAIT=60s              # Sync interval
GIT_SYNC_DEPTH=1               # Git clone depth
GIT_SYNC_MAX_FAILURES=0        # 0 = infinite retries
GIT_SYNC_VERBOSE=1             # Log verbosity

# Resource limits
GIT_SYNC_CPU_REQUEST=50m
GIT_SYNC_MEMORY_REQUEST=64Mi
GIT_SYNC_CPU_LIMIT=100m
GIT_SYNC_MEMORY_LIMIT=128Mi

# Secret names (auto-generated from AIRFLOW_RELEASE)
GIT_SYNC_SSH_SECRET_NAME=${AIRFLOW_RELEASE}-git-ssh-key
GIT_SYNC_CREDS_SECRET_NAME=${AIRFLOW_RELEASE}-git-credentials
```

---

## Deployment Steps

### 1. Prepare Environment

```bash
cd /path/to/airflow
cp .env.template .env.local
vim .env.local  # Configure as above
```

### 2. Prepare Git-Sync

```bash
./scripts/10-prep-git-sync.sh
```

**What it does:**
- Validates `.env.local` configuration
- Creates Kubernetes secrets for authentication (if needed)
- Renders `values/git-sync-patch.rendered.yaml`
- Checks that Airflow deployments exist

### 3. Install Git-Sync

```bash
./scripts/20-install-git-sync.sh
```

**What it does:**
- Patches deployments with git-sync sidecar containers
- Adds shared volumes for DAG files
- Mounts volumes to Airflow containers
- Restarts only affected deployments
- Waits for successful rollout

### 4. Verify Deployment

```bash
# Check pods (should show 3/3 or 2/2 containers)
kubectl -n airflow get pods

# Check git-sync logs
kubectl -n airflow logs -l component=scheduler -c git-sync --tail=50

# Verify DAGs are syncing
kubectl -n airflow exec deploy/airflow-scheduler -c scheduler -- ls -la /opt/airflow/dags/

# Check Airflow UI
curl -k https://airflow.local
```

---

## Removal

To remove git-sync from Airflow:

```bash
./scripts/30-remove-git-sync.sh --yes
```

**What it does:**
- Removes git-sync containers from deployments
- Removes shared volumes and volume mounts
- Deletes Kubernetes secrets
- Cleans up rendered files
- Restarts deployments (back to 2/2 or 1/1 containers)

---

## DAG Path Configuration

Git-sync creates a symlink structure. The DAG path depends on your repository structure:

**Repository Structure:**
```
your-repo/
├── dags/              # ← GIT_SYNC_SUBPATH points here
│   ├── dag1.py
│   └── dag2.py
```

**Inside Container:**
```
/opt/airflow/dags/              # Mount point
├── .git/
├── .worktrees/
│   └── <commit-hash>/         # Actual repo content
│       └── dags/              # Your DAGs subdirectory
└── dags -> .worktrees/<hash>/ # Symlink created by git-sync
```

**Airflow DAGs Path:**
```bash
# In airflow-values.yaml
config:
  core:
    dags_folder: /opt/airflow/dags/dags/dags
    #                          │    │    └─ Your subdirectory from repo
    #                          │    └────── Git-sync symlink name
    #                          └─────────── Volume mount point
```

Adjust based on your repository structure in `values/airflow-values.yaml`.

---

## Troubleshooting

### Git-Sync Not Syncing

```bash
# Check git-sync logs
kubectl -n airflow logs -l component=scheduler -c git-sync

# Common issues:
# - Authentication failure (check secrets)
# - Repository not accessible
# - Branch doesn't exist
# - Network connectivity
```

### DAGs Not Appearing in UI

```bash
# Check DAG path
kubectl -n airflow exec deploy/airflow-scheduler -c scheduler -- \
  ls -la /opt/airflow/dags/dags/dags/

# Verify Airflow config
kubectl -n airflow exec deploy/airflow-scheduler -c scheduler -- \
  airflow config get-value core dags_folder
```

### Pod Not Starting

```bash
# Check pod events
kubectl -n airflow describe pod <pod-name>

# Common issues:
# - Image not in Harbor
# - Volume mount conflicts
# - Secret not found
```

---

## Air-Gapped Environment Checklist

Before deploying in air-gapped production:

- [ ] Git-sync image pushed to Harbor: `${HARBOR_URL}/${HARBOR_PROJECT}/git-sync:${GIT_SYNC_TAG}`
- [ ] VCS accessible from Kubernetes cluster
- [ ] SSH keys or credentials configured
- [ ] `.env.local` configured with production values
- [ ] Test deployment in staging environment first
- [ ] Verify DAGs sync correctly
- [ ] Verify Airflow UI loads DAGs
- [ ] Document rollback procedure

---

## Architecture

```
┌─────────────────────────────────────────────────────────┐
│ Airflow Pod (e.g., scheduler)                          │
├─────────────────────────────────────────────────────────┤
│                                                         │
│  ┌──────────────┐           ┌──────────────┐          │
│  │  git-sync    │           │  scheduler   │          │
│  │  container   │           │  container   │          │
│  └──────┬───────┘           └───────┬──────┘          │
│         │                           │                  │
│         │   ┌───────────────────┐   │                  │
│         └──►│  dags-data volume │◄──┘                  │
│             │  (emptyDir)       │                      │
│             └───────────────────┘                      │
│                                                         │
│  ┌─────────────────────────────────────────┐          │
│  │ /opt/airflow/dags/                      │          │
│  │  ├── .git/                              │          │
│  │  ├── .worktrees/<hash>/  ← Repo content│          │
│  │  └── dags → .worktrees/  ← Symlink     │          │
│  └─────────────────────────────────────────┘          │
└─────────────────────────────────────────────────────────┘
```

---

## Scripts Reference

| Script | Purpose |
|--------|---------|
| `10-prep-git-sync.sh` | Validate config, create secrets, render values |
| `20-install-git-sync.sh` | Patch deployments with git-sync sidecars |
| `30-remove-git-sync.sh` | Remove git-sync from deployments |
| `verify-git-sync.sh` | Verify git-sync is working correctly |
| `setup-git-ssh.sh` | Helper to setup SSH keys (optional) |

---

## Notes

- **Non-Disruptive**: Git-sync can be added/removed without affecting Airflow operation
- **Airflow 3.0**: API server serves both API and Web UI, needs DAGs
- **Worker**: Only needs git-sync if tasks require DAG file access (executor-dependent)
- **Stateless**: Uses `emptyDir` volumes, no persistent storage
- **Security**: Git-sync runs as non-root user (65533) with minimal permissions

---

## Support

For issues or questions:
- Check logs: `kubectl -n airflow logs <pod> -c git-sync`
- Review events: `kubectl -n airflow get events --sort-by='.lastTimestamp'`
- Verify configuration: `cat values/git-sync-patch.rendered.yaml`
