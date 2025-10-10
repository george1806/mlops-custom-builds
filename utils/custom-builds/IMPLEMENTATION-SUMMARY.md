# Custom Jupyter Image Implementation Summary

## Overview

Robust implementation for building custom Jupyter images with **h2o**, **Oracle database support**, and comprehensive ML libraries for air-gapped deployment.

## Problem Solved

### Error 1: H2OStartupError

```
H2OStartupError: Cannot find Java. Please install the latest JRE
```

**Solution:** OpenJDK 11 JRE installed in image with proper `JAVA_HOME` and `PATH` configuration.

### Error 2: Oracle Client Missing

```
DatabaseError: DPI-1047: Cannot locate a 64-bit Oracle Client library:
"libclntsh.so: cannot open shared object file: No such file or directory"
```

**Solution:** Oracle Instant Client 21c installed with `LD_LIBRARY_PATH` configured and `ldconfig` executed.

### Error 3: Missing libaio Runtime Library (DPI-1047)

```
DatabaseError: DPI-1047: Cannot locate a 64-bit Oracle Client library:
"libaio.so.1: cannot open shared object file: No such file or directory"
```

**Root Cause:** Oracle Instant Client requires `libaio1` runtime library, but only `libaio-dev` was installed

**Solution:**

- Installed both `libaio1` (runtime library) and `libaio-dev` (development headers)
- `libaio1` provides the `libaio.so.1` shared library required by Oracle Instant Client at runtime

### Error 4: Oracle Client Path Not Found (DPI-1047) - Air-Gapped Deployment

```
DatabaseError: DPI-1047: Cannot locate a 64-bit Oracle Client library:
"/opt/oracle/lib/libclntsh.so: cannot open shared object file"
```

**Root Cause:** cx_Oracle looking for libraries at `/opt/oracle/lib/` but files installed at `/opt/oracle/instantclient_21_13/`

**Solution:**

- Created symbolic links from instantclient directory to `/opt/oracle/lib/`
- Added `/opt/oracle/lib` to `LD_LIBRARY_PATH`
- Runtime initialization script ensures environment variables set on container start

### Error 5: H2O Version Mismatch

```
H2OResponseError: Server error java.lang.IllegalArgumentException:
Error: Found version 3.36.1.2, but running version 3.36.1.2
```

**Root Cause:** Cached h2o data from previous version persisting between container restarts

**Solution:**

- Clean h2o cache during image build
- Runtime initialization script removes h2o cache on every container start
- Prevents version conflicts in air-gapped environment

## Architecture

### Build Environment: Internet-Connected

- Downloads all dependencies (Python packages, Java, Oracle client)
- Builds complete Docker image
- Pushes to Harbor registry

### Deployment Environment: Air-Gapped

- Pulls pre-built image from Harbor
- Image contains everything needed (no internet required)
- Ready to use in Kubernetes/Airflow

## Key Components

### 1. Dockerfile.jupyter

**What it does:**

- Installs system dependencies (build tools, libraries)
- Installs **Java JRE (OpenJDK 11)** for h2o
- Downloads and installs **Oracle Instant Client 21c** for cx_Oracle/oracledb
- Installs all Python packages from requirements files
- Configures environment variables
- Verifies installations during build

**Critical configurations:**

```dockerfile
# Java for h2o
ENV JAVA_HOME=/usr/lib/jvm/java-11-openjdk-amd64
ENV PATH=$JAVA_HOME/bin:$PATH

# Oracle Instant Client for cx_Oracle/oracledb
ENV ORACLE_HOME=/opt/oracle
ENV LD_LIBRARY_PATH=$ORACLE_HOME/instantclient_21_13:$ORACLE_HOME/lib:$LD_LIBRARY_PATH
ENV PATH=$ORACLE_HOME/instantclient_21_13:$PATH

# Symbolic links for Oracle library compatibility
RUN mkdir -p /opt/oracle/lib && \
    ln -s /opt/oracle/instantclient_21_13/libclntsh.so /opt/oracle/lib/libclntsh.so && \
    ln -s /opt/oracle/instantclient_21_13/libclntsh.so.21.1 /opt/oracle/lib/libclntsh.so.21.1

# Runtime initialization script
# Cleans h2o cache and sets environment variables on container start
CMD ["/bin/bash", "-c", "/usr/local/bin/init-runtime.sh && start-notebook.sh"]
```

### 2. build-jupyter-image.sh

**What it does:**

- Loads configuration from `utils/.env.local`
- Logs into Harbor registry
- Pulls base image (vtzkwl-bigdata-harbor01.vodacomtz.corp/mlops/jupyter:1.9.1)
- Builds custom image with selected stage (default: **standard**)
- Pushes to Harbor with timestamped tag

**Usage:**

```bash
cd utils/custom-builds
./build-jupyter-image.sh
```

### 3. Requirements Files

#### All Stages Include (Minimal, Standard, Full):

- **h2o 3.36.1.2** - AutoML framework
- **cx_Oracle 8.3.0** - Legacy Oracle driver
- **oracledb 2.1.1** - Modern Oracle driver
- **pandas, numpy, scikit-learn** - Core data science
- **matplotlib, seaborn** - Visualization
- **minio** - Object storage
- **jupyterlab-git** - Jupyter extension

#### Standard Build (Recommended - Default):

Everything in minimal, PLUS:

- **xgboost, lightgbm, catboost** - Gradient boosting
- **scipy** - Scientific computing
- **statsmodels** - Statistical models
- **plotly** - Interactive visualization
- **MLflow** - Experiment tracking
- **kubernetes** - K8s client

#### Full Build:

Everything in standard, PLUS:

- **TensorFlow, PyTorch** - Deep learning
- **DVC, Great Expectations** - MLOps tools
- **Polars, PyArrow** - Fast data processing
- **Prophet, tsfresh** - Time series

## Build Process Flow

```
1. Run build-jupyter-image.sh
   ↓
2. Load .env.local configuration
   ↓
3. Login to Harbor
   ↓
4. Pull base image (jupyter:1.9.1)
   ↓
5. Build Dockerfile:
   a. Install system packages (wget, unzip, libaio1, etc.)
   b. Install Java JRE (OpenJDK 11)
   c. Download Oracle Instant Client
   d. Configure LD_LIBRARY_PATH and ldconfig
   e. Install Python packages
   f. Verify all imports work
   ↓
6. Tag image: cv-standard-YYYYMMDD-HHMMSS
   ↓
7. Push to Harbor
   ↓
8. Image ready for air-gapped deployment
```

## Configuration

### Environment File: utils/.env.local

```bash
HARBOR_URL=vtzkwl-bigdata-harbor01.vodacomtz.corp
HARBOR_PROJECT=mlops
HARBOR_USER=admin
HARBOR_ADMIN_PASSWORD=your-password
JUPYTER_VERSION=1.9.1
BUILD_STAGE=standard
```

## Usage in Air-Gapped Environment

### Kubernetes/Airflow Example

```python
from airflow.providers.cncf.kubernetes.operators.pod import KubernetesPodOperator

# h2o AutoML task
h2o_task = KubernetesPodOperator(
    task_id='h2o_automl',
    name='h2o-job',
    namespace='airflow',
    image='vtzkwl-bigdata-harbor01.vodacomtz.corp/mlops/jupyter:cv-standard-20250109-120000',
    cmds=['python', '-c'],
    arguments=['''
import h2o
h2o.init()
# Your h2o code here
    '''],
)

# Oracle database task
oracle_task = KubernetesPodOperator(
    task_id='oracle_query',
    name='oracle-job',
    namespace='airflow',
    image='vtzkwl-bigdata-harbor01.vodacomtz.corp/mlops/jupyter:cv-standard-20250109-120000',
    cmds=['python', '-c'],
    arguments=['''
import oracledb
connection = oracledb.connect(
    user="user",
    password="pass",
    dsn="host:port/service"
)
# Your Oracle code here
    '''],
)
```

## Verification

During build, the Dockerfile automatically verifies:

- ✅ Java is accessible and working
- ✅ cx_Oracle imports successfully
- ✅ oracledb imports successfully
- ✅ h2o imports successfully

Build will **FAIL** if any critical component is missing, ensuring robust deployment.

## Troubleshooting

### Oracle Instant Client Download Fails

If wget fails to download Oracle client:

1. Manually download from: https://www.oracle.com/database/technologies/instant-client/downloads.html
2. Get file: `instantclient-basic-linux.x64-21.13.0.0.0dbru.zip`
3. Place in `utils/custom-builds/`
4. Update Dockerfile line 35-49:
   ```dockerfile
   # Replace wget with COPY
   COPY instantclient-basic-linux.x64-21.13.0.0.0dbru.zip /tmp/oracle.zip
   RUN mkdir -p /opt/oracle && \
       cd /opt/oracle && \
       unzip /tmp/oracle.zip && \
       rm /tmp/oracle.zip && \
       echo /opt/oracle/instantclient_21_13 > /etc/ld.so.conf.d/oracle-instantclient.conf && \
       ldconfig
   ```

### Missing libaio Library Error

**Symptoms:** cx_Oracle fails with "libaio.so.1: cannot open shared object file" when trying to connect to Oracle database

**Cause:** Oracle Instant Client requires the `libaio1` runtime library, which provides `libaio.so.1`

**Fix Applied:** Added `libaio1` package installation in Dockerfile (see Error 3 above)

**Manual verification in running container:**

```bash
# Check if libaio is installed
dpkg -l | grep libaio
# Should show: libaio1 and libaio-dev

# Check if library file exists
ls -l /lib/x86_64-linux-gnu/libaio.so*
# Should show: libaio.so.1

# Test Oracle connection
python -c "import cx_Oracle; print('cx_Oracle loaded successfully')"
```

### Oracle DPI-1047 Error in Air-Gapped Environment

**Symptoms:** Image builds successfully but cx_Oracle fails with DPI-1047 when running in Kubernetes/Airflow

**Cause:** Library path mismatch - cx_Oracle expects `/opt/oracle/lib/libclntsh.so`

**Fix Applied:** Symbolic links and dual path configuration in Dockerfile (see Error 4 above)

**Manual verification in running container:**

```bash
# Check if libraries exist
ls -l /opt/oracle/instantclient_21_13/libclntsh.so*
ls -l /opt/oracle/lib/libclntsh.so*

# Check environment variables
echo $LD_LIBRARY_PATH
echo $ORACLE_HOME

# Test import
python -c "import cx_Oracle; print(cx_Oracle.version)"
```

### H2O Version Conflict in Air-Gapped Environment

**Symptoms:** H2O starts but throws version mismatch error (e.g., found 3.36.1.2 but running 3.36.1.2)

**Cause:** Persistent h2o cache directory containing old version metadata

**Fix Applied:** Runtime initialization script cleans cache on every container start

**Manual fix if needed:**

```bash
# In running container or notebook
rm -rf ~/.h2o
rm -rf /tmp/h2o-*

# Then restart h2o
import h2o
h2o.init()
```

### Build Fails on Package Installation

Check internet connectivity and PyPI access. All packages are downloaded from PyPI during build.

### Image Too Large

Standard build: ~4-5GB (acceptable for enterprise ML workloads)

To reduce size:

- Use minimal build (2-3GB)
- Remove unused packages from requirements file

## File Structure

```
utils/custom-builds/
├── Dockerfile.jupyter                # Main build file with Java & Oracle
├── build-jupyter-image.sh            # Build & push script
├── requirements.minimal.txt          # ~2-3GB image
├── requirements.standard.txt         # ~4-5GB image (DEFAULT)
├── requirements.full.txt             # ~8-10GB image
├── README.md                         # Complete documentation
├── IMPLEMENTATION-SUMMARY.md         # This file
└── utils/.env.template               # Configuration template
```

## Security Considerations

- Base image from trusted Harbor registry
- All packages pinned to specific versions
- No credentials stored in image
- Oracle client downloaded from official Oracle source
- Java JRE from official Debian repositories

## Maintenance

### Updating Packages

1. Edit appropriate requirements file
2. Update version number
3. Rebuild image
4. Test in non-production first
5. Deploy to production

### Adding New Libraries

1. Add to requirements file with pinned version
2. Rebuild image
3. New image automatically includes the library

## Success Criteria

✅ **Java JRE installed and accessible** → Fixes H2OStartupError
✅ **Oracle Instant Client installed with libclntsh.so** → Fixes initial DPI-1047
✅ **libaio1 runtime library installed** → Fixes libaio.so.1 missing error
✅ **Oracle library paths configured with symlinks** → Fixes air-gapped DPI-1047
✅ **Runtime init script cleans h2o cache** → Fixes version mismatch errors
✅ **h2o imports successfully** → AutoML ready
✅ **cx_Oracle and oracledb import successfully** → Oracle DB ready
✅ **All critical packages present** → Full ML/Data Science stack
✅ **Image builds and pushes to Harbor** → Air-gapped deployment ready

## Support

For issues during build or deployment:

1. Check build logs for specific errors
2. Verify Harbor credentials in `.env.local`
3. Ensure base image is accessible
4. Review Dockerfile verification output
5. Consult README.md for detailed troubleshooting
