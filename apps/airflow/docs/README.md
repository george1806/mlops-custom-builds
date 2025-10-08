# Airflow Documentation

This directory contains a comprehensive guide for deploying and managing Apache Airflow with Keycloak OAuth and Git-Sync in air-gapped production environments.

---

## Documentation

### 🚀 [COMPLETE-DEPLOYMENT-GUIDE.md](COMPLETE-DEPLOYMENT-GUIDE.md)

**All-in-one deployment guide - Start here!**

Complete end-to-end guide (2,500+ lines) covering:

**Phase 1: Environment Preparation**
- ✅ `.env.local` configuration
- ✅ Harbor image preparation
- ✅ TLS certificates
- ✅ Pre-deployment checklist

**Phase 2: Keycloak OAuth Setup** (Detailed UI walkthrough)
- ✅ Creating realm and groups for RBAC
- ✅ Configuring OAuth client (automated + manual)
- ✅ Groups mapper configuration (CRITICAL for role mapping!)
- ✅ Creating test users with different roles
- ✅ JWT token verification

**Phase 3: Airflow Deployment**
- ✅ Building custom OAuth-enabled image
- ✅ Deploying via Helm with rendered values
- ✅ Automated database migrations and FAB auth
- ✅ OAuth configuration reference
- ✅ Deployment verification

**Phase 4: Git-Sync Integration** (Automated DAG synchronization)
- ✅ What Git-Sync does and architecture
- ✅ Public and private repository support (SSH/HTTPS)
- ✅ DAG path configuration and symlink structure
- ✅ Deployment and verification
- ✅ Removal procedure

**Phase 5: Verification & Testing**
- ✅ OAuth login testing (all roles)
- ✅ DAG synchronization verification
- ✅ System health checks
- ✅ Performance monitoring

**Troubleshooting**
- ✅ Pods not starting
- ✅ OAuth login issues
- ✅ Git-Sync not syncing
- ✅ Database migrations
- ✅ DAGs not appearing
- ✅ TLS certificate errors

**Production Ready**
- ✅ Security hardening checklist
- ✅ Performance tuning
- ✅ Monitoring & observability
- ✅ High availability configuration
- ✅ Disaster recovery procedures
- ✅ Compliance & audit requirements

**Reference Sections**
- ✅ Complete script execution order (numbered steps)
- ✅ Scripts reference table
- ✅ Air-gapped environment checklist
- ✅ Quick command reference
- ✅ Maintenance tasks (daily, weekly, monthly, quarterly)
- ✅ Upgrade procedures

**Time to complete:** 30-45 minutes
**Difficulty:** Beginner-friendly
**For:** All users - from novice to expert

---

## Quick Start

**New Complete Deployment:**

1. Read [COMPLETE-DEPLOYMENT-GUIDE.md](COMPLETE-DEPLOYMENT-GUIDE.md)
2. Follow Phase 1: Environment Preparation
3. Follow Phase 2: Keycloak Setup
4. Follow Phase 3: Airflow Deployment
5. Follow Phase 4: Git-Sync Deployment (optional)
6. Follow Phase 5: Verification & Testing

**Adding Git-Sync to Existing Airflow:**

1. Start at Phase 4 in [COMPLETE-DEPLOYMENT-GUIDE.md](COMPLETE-DEPLOYMENT-GUIDE.md)
2. Configure `.env.local` with Git-Sync variables
3. Run `./scripts/10-prep-git-sync.sh`
4. Run `./scripts/20-install-git-sync.sh`
5. Verify with `./scripts/verify-git-sync.sh`

---

## Documentation Standards

This guide follows production-ready documentation principles:

- ✅ **Beginner-friendly** - Assumes minimal Kubernetes/Keycloak knowledge
- ✅ **Complete** - Every command, every click documented (no gaps)
- ✅ **Air-gapped ready** - No internet dependencies after initial setup
- ✅ **Production-focused** - Security, HA, compliance, monitoring covered
- ✅ **Tested** - All procedures verified end-to-end in real deployments
- ✅ **Step-by-step** - Numbered execution order with expected outputs
- ✅ **Troubleshooting** - Common issues with solutions
- ✅ **Checklists** - Verification at each phase

---

## What's Included

### Keycloak Integration
- Detailed UI walkthrough for realm, client, groups, and mapper setup
- Automated client creation script (optional)
- Role-based access control (4 groups: admin, op, user, viewer)
- OAuth token verification procedures
- Complete troubleshooting for OAuth issues

### Git-Sync for DAG Synchronization
- Architecture and sidecar deployment pattern
- Support for public and private repositories
- SSH and HTTPS authentication
- DAG path configuration and symlink structure explanation
- Non-disruptive deployment and removal
- Comprehensive verification tools

### Production Deployment
- Air-gapped environment checklist (100+ items)
- Security hardening procedures
- High availability configuration
- Monitoring and observability setup
- Disaster recovery planning
- Compliance and audit requirements

---

## Getting Help

If you encounter issues:

1. **Check the Troubleshooting section** - Covers 6 major issue categories
2. **Review the checklist** - Ensure no steps were missed
3. **Check logs** - Debug commands provided throughout guide
4. **Verify configuration** - Review `.env.local` and rendered YAML files

---

## File Organization

```
docs/
├── README.md                       # This file - Documentation overview
└── COMPLETE-DEPLOYMENT-GUIDE.md    # Complete deployment guide (all-in-one)
```

**All documentation consolidated** - Everything you need in one comprehensive guide!

---

**Last Updated:** 2025-10-05
**Airflow Version:** 3.0.2
**Keycloak Version:** 26.x
**Git-Sync Version:** v4.2.1
**Guide Size:** 2,500+ lines | 74KB
