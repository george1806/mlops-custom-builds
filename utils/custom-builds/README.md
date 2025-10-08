# Custom Jupyter Image Builder for MLOps

This directory contains the configuration and build scripts for creating custom Jupyter notebook images optimized for offline MLOps environments.

## Overview

The custom Jupyter image includes a comprehensive stack of data science and machine learning libraries pre-installed, making it suitable for data scientists working on large-scale ML projects in air-gapped or offline environments.

## Directory Structure

```
utils/custom-builds/
├── Dockerfile.jupyter          # Dockerfile for building custom Jupyter image
├── requirements.minimal.txt    # Minimal package set (~2-3 min build)
├── requirements.standard.txt   # Standard ML package set (~5-8 min build)
├── requirements.full.txt       # Full ML/DL package set (~15-20 min build)
├── build-jupyter-image.sh      # Build and push script with Harbor integration
└── README.md                   # This file
```

## Prerequisites

1. **Harbor Registry Access**: Ensure Harbor is configured and accessible
2. **Environment Configuration**: The build script reads from `utils/.env.local`
3. **Docker**: Docker must be installed and running
4. **Network Access**: For initial build, internet access is needed to pull base image and packages

## Quick Start

### 1. Choose Your Build Stage

The build system supports three stages:

| Stage | Build Time | Image Size | Use Case |
|-------|------------|------------|----------|
| **minimal** | ~2-3 min | ~2-3 GB | Basic data science (Pandas, Scikit-learn, Matplotlib) |
| **standard** | ~5-8 min | ~4-5 GB | Enhanced ML (+ XGBoost, LightGBM, MLflow, Polars) |
| **full** | ~15-20 min | ~8-10 GB | Complete ML/DL (+ TensorFlow, PyTorch, DVC, Great Expectations) |

### 2. Build the Image

**Option 1: Use environment file (recommended)**
```bash
# Edit utils/.env.local and set BUILD_STAGE=minimal (or standard/full)
cd utils/custom-builds
./build-jupyter-image.sh
```

**Option 2: Set BUILD_STAGE at runtime**
```bash
cd utils/custom-builds
BUILD_STAGE=minimal ./build-jupyter-image.sh
BUILD_STAGE=standard ./build-jupyter-image.sh
BUILD_STAGE=full ./build-jupyter-image.sh
```

The script will:
- Load Harbor credentials from `utils/.env.local`
- Pull the base Jupyter image from Harbor
- Install packages from the selected requirements file
- Build and tag the custom image with stage name (e.g., `jupyter:CV-minimal-20251005-123456`)
- Push to Harbor registry

### 3. Use in Airflow DAGs

```python
from airflow.providers.cncf.kubernetes.operators.pod import KubernetesPodOperator

jupyter_task = KubernetesPodOperator(
    task_id='run_jupyter_notebook',
    name='jupyter-mlops-task',
    namespace='airflow',
    image='harbor.local:30002/mlops/jupyter:CV-minimal-20251005-123456',  # Use your built image
    cmds=['papermill'],
    arguments=[
        '/path/to/input.ipynb',
        '/path/to/output.ipynb',
        '-p', 'param1', 'value1'
    ],
    get_logs=True,
)
```

## Adding New Packages

### Method 1: Edit Requirements File (Recommended)

1. Choose the appropriate requirements file based on your needs:
   - `requirements.minimal.txt` - For lightweight packages
   - `requirements.standard.txt` - For common ML libraries
   - `requirements.full.txt` - For deep learning frameworks

2. Add your package with version pinning:
   ```
   new-package==1.2.3
   ```

3. Rebuild the image with the appropriate stage:
   ```bash
   BUILD_STAGE=minimal ./build-jupyter-image.sh  # or standard/full
   ```

### Method 2: Extend the Dockerfile

For system-level dependencies or complex installations:

1. Edit `Dockerfile.jupyter`
2. Add your installation steps in the appropriate section
3. Rebuild the image

## Package Details by Stage

### Minimal Stage
**Core packages for basic data science work**
- Core: Pandas, Scikit-learn
- Visualization: Matplotlib, Seaborn
- Data: OpenPyXL, SQLAlchemy
- Databases: PostgreSQL, SQLAlchemy, Oracle (cx_Oracle, oracledb)
- AutoML: h2o (requires Java JRE)
- Object Storage: MinIO
- Utilities: Papermill, pytest, ipywidgets

### Standard Stage
**Enhanced ML capabilities**
- Everything in Minimal, plus:
- ML Libraries: XGBoost, LightGBM, CatBoost
- MLOps: MLflow
- Advanced Viz: Plotly
- Time Series: statsmodels
- Kubernetes: kubernetes client
- Testing: hypothesis

### Full Stage
**Complete ML/DL ecosystem**
- Everything in Standard, plus:
- Deep Learning: TensorFlow, PyTorch, TorchVision
- MLOps: Weights & Biases, DVC, Great Expectations
- Data Processing: Polars, PyArrow
- Advanced Viz: Bokeh
- Time Series: Prophet
- Feature Engineering: featuretools, tsfresh
- Databases: MongoDB, Redis (in addition to PostgreSQL and Oracle)
- API: FastAPI, Uvicorn
- Optional (commented): NLP, Computer Vision libraries

## Air-Gapped Deployment Workflow

The build process and deployment are separated for air-gapped environments:

### On Internet-Connected Environment (Build Server)

1. **Build the custom image** (downloads all dependencies during build):
   ```bash
   cd utils/custom-builds
   BUILD_STAGE=minimal ./build-jupyter-image.sh
   ```

2. **Image is pushed to Harbor** automatically by the build script:
   - Harbor URL: `vtzkwl-bigdata-harbor01.vodacomtz.corp`
   - Project: `mlops`
   - Tag: `cv-minimal-YYYYMMDD-HHMMSS`

### On Air-Gapped Environment (Production)

1. **Pull the pre-built image from Harbor**:
   ```bash
   docker pull vtzkwl-bigdata-harbor01.vodacomtz.corp/mlops/jupyter:cv-minimal-20250109-120000
   ```

2. **Use in your Kubernetes/Airflow environment** - the image contains everything:
   - h2o + Java JRE
   - cx_Oracle + oracledb + Oracle Instant Client
   - All Python packages
   - Jupyter Lab with extensions

### What Gets Built Into the Image

During the build on the internet-connected machine, the Dockerfile:

1. **Installs Java JRE** (OpenJDK 11) - for h2o
2. **Downloads and installs Oracle Instant Client** (21c) - for cx_Oracle/oracledb
3. **Installs all Python packages from PyPI**:
   - Packages from requirements files
   - h2o, cx_Oracle, oracledb
   - Jupyter Lab extensions
4. **Configures environment variables** for Java and Oracle

The final image is completely self-contained and ready for air-gapped use.

### Build Requirements (Internet-Connected Machine Only)

- Docker with internet access
- Access to Harbor registry
- Sufficient disk space (~10GB for full build)

## Configuration Options

Environment variables (set in `utils/.env.local` or override at runtime):

| Variable | Description | Default |
|----------|-------------|---------|
| `HARBOR_URL` | Harbor registry URL | `harbor.local:30002` |
| `HARBOR_PROJECT` | Harbor project name | `mlops` |
| `HARBOR_USER` | Harbor username | `admin` |
| `HARBOR_ADMIN_PASSWORD` | Harbor password | Required |
| `JUPYTER_VERSION` | Base Jupyter image version | `1.9.1` |
| `BUILD_STAGE` | Build stage to use | `minimal` |
| `CUSTOM_TAG` | Custom tag for built image | `CV-{BUILD_STAGE}-YYYYMMDD-HHMMSS` |
| `PULL_BASE_IMAGE` | Pull base image before build | `true` |

## Advanced Usage

### Custom Build Tag

```bash
CUSTOM_TAG=v1.0.0 BUILD_STAGE=standard ./build-jupyter-image.sh
```

### Skip Base Image Pull

```bash
PULL_BASE_IMAGE=false BUILD_STAGE=minimal ./build-jupyter-image.sh
```

### Use Specific Jupyter Base Version

```bash
JUPYTER_VERSION=1.9.1 BUILD_STAGE=full ./build-jupyter-image.sh
```

### Progressive Builds

Build incrementally as your needs grow:

```bash
# Start with minimal
BUILD_STAGE=minimal ./build-jupyter-image.sh

# Later upgrade to standard when you need ML libs
BUILD_STAGE=standard ./build-jupyter-image.sh

# Finally build full when you need DL frameworks
BUILD_STAGE=full ./build-jupyter-image.sh
```

## Troubleshooting

### Build Fails Due to Package Conflicts

1. Check for incompatible version constraints in the requirements file
2. Try a lower stage first (e.g., minimal instead of full)
3. Use `pip-compile` to resolve dependencies:
   ```bash
   pip-compile requirements.minimal.txt
   ```

### h2o Installation Fails

1. **Check Java is installed:**
   ```bash
   docker run --rm <your-image> java -version
   # Should show OpenJDK 11
   ```

2. **Verify h2o package:**
   ```bash
   docker run --rm <your-image> python -c "import h2o; print(h2o.__version__)"
   ```

3. **Common issue:** Java not in PATH
   - Verify `JAVA_HOME` environment variable in Dockerfile

### Oracle Instant Client Issues

1. **cx_Oracle import fails:**
   ```bash
   # Check Oracle client installation
   docker run --rm <your-image> ls -la /opt/oracle/instantclient_21_13

   # Check LD_LIBRARY_PATH
   docker run --rm <your-image> echo $LD_LIBRARY_PATH
   ```

2. **Missing Oracle Instant Client in offline build:**
   - Ensure `offline-packages/oracle-client/instantclient-basic-linux*.zip` exists
   - Download manually from Oracle website (requires account)
   - See `offline-packages/oracle-client/README.txt` after running prepare script

3. **Version mismatch:**
   - If using different Oracle client version, update Dockerfile paths:
     ```dockerfile
     ENV LD_LIBRARY_PATH=$ORACLE_HOME/instantclient_XX_X:$LD_LIBRARY_PATH
     ```

### Oracle Instant Client Download Fails During Build

If wget cannot download Oracle Instant Client automatically:

1. **Download manually** (requires Oracle account):
   - Visit: https://www.oracle.com/database/technologies/instant-client/downloads.html
   - Download: `instantclient-basic-linux.x64-21.13.0.0.0dbru.zip`

2. **Modify Dockerfile to use local file:**
   ```dockerfile
   # Replace the wget RUN command with:
   COPY instantclient-basic-linux.x64-21.13.0.0.0dbru.zip /tmp/
   RUN mkdir -p /opt/oracle && \
       cd /opt/oracle && \
       unzip /tmp/instantclient-basic-linux.x64-21.13.0.0.0dbru.zip && \
       rm /tmp/instantclient-basic-linux.x64-21.13.0.0.0dbru.zip
   ```

3. **Rebuild the image**

### Image Too Large

1. Remove unused packages from requirements files
2. Use multi-stage builds if needed
3. Clean pip cache in Dockerfile (already done with `--no-cache-dir`)
4. Consider using `minimal` stage instead of `full`

### Harbor Push Fails

1. Verify Harbor credentials in `utils/.env.local`
2. Check network connectivity to Harbor
3. Ensure project exists in Harbor:
   ```bash
   curl -k -u admin:password https://vtzkwl-bigdata-harbor01.vodacomtz.corp/api/v2.0/projects
   ```

### Cannot Pull Base Image

1. For offline environments, ensure base image is pre-loaded:
   ```bash
   docker images | grep jupyter
   # Should show: vtzkwl-bigdata-harbor01.vodacomtz.corp/mlops/jupyter:1.9.1
   ```

2. If missing, load from tar:
   ```bash
   docker load -i jupyter-base.tar
   ```

3. Or disable pull:
   ```bash
   PULL_BASE_IMAGE=false ./build-jupyter-image.sh
   ```

## Maintenance

### Regular Updates

1. Review and update package versions quarterly
2. Test compatibility with new versions
3. Document any breaking changes
4. Maintain version tags for rollback capability

### Security Scanning

```bash
# Scan image for vulnerabilities
docker scan harbor.local:30002/mlops/jupyter-mlops:latest
```

## Integration with Airflow

The custom image is designed to work seamlessly with Airflow's KubernetesPodOperator. See examples in `apps/airflow/dags/` for real-world usage patterns.

## Support

For issues or questions:
1. Check Harbor image registry for available versions
2. Review build logs for errors
3. Consult Airflow documentation for KubernetesPodOperator usage

## License

Same as parent project.
