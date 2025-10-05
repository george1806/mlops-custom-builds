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
- Databases: PostgreSQL, SQLAlchemy, Oracle
- Utilities: Papermill, pytest, ipywidgets

### Standard Stage
**Enhanced ML capabilities**
- Everything in Minimal, plus:
- ML Libraries: XGBoost, LightGBM, CatBoost
- MLOps: MLflow
- Data Processing: Polars, PyArrow, SciPy
- Advanced Viz: Plotly, Bokeh
- Time Series: statsmodels
- Features: featuretools
- API: FastAPI, Uvicorn
- Databases: MongoDB, Redis (in addition to PostgreSQL and Oracle from Minimal)

### Full Stage
**Complete ML/DL ecosystem**
- Everything in Standard, plus:
- Deep Learning: TensorFlow, PyTorch, TorchVision
- MLOps: Weights & Biases, DVC, Great Expectations
- Time Series: Prophet
- Advanced Features: tsfresh
- Optional (commented): NLP, Computer Vision, AutoML libraries

## Offline Environment Considerations

For completely offline deployments:

### 1. Pre-download Base Image

```bash
# On a machine with internet access
docker pull jupyter/scipy-notebook:latest
docker save jupyter/scipy-notebook:latest -o jupyter-base.tar

# Transfer to offline environment
docker load -i jupyter-base.tar
```

### 2. Create Local Package Mirror

```bash
# Download all packages
pip download -r requirements.jupyter.txt -d ./packages

# Transfer packages directory to offline environment
# Then modify Dockerfile to install from local directory:
# COPY packages /tmp/packages
# RUN pip install --no-index --find-links /tmp/packages -r /tmp/requirements.jupyter.txt
```

### 3. Disable Base Image Pull

```bash
PULL_BASE_IMAGE=false ./build-jupyter-image.sh
```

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

### Image Too Large

1. Remove unused packages from `requirements.jupyter.txt`
2. Use multi-stage builds if needed
3. Clean pip cache in Dockerfile (already done with `--no-cache-dir`)

### Harbor Push Fails

1. Verify Harbor credentials in `utils/.env.local`
2. Check network connectivity to Harbor
3. Ensure project exists in Harbor:
   ```bash
   curl -u admin:Harbor12345 https://harbor.local:30002/api/v2.0/projects
   ```

### Cannot Pull Base Image

For offline environments, ensure the base image is pre-loaded (see Offline Environment Considerations above)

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
