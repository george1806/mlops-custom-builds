# Custom Airflow Image with OAuth and Data Science Support

This directory contains the build configuration for a custom Airflow image that extends the base Harbor image with OAuth dependencies for Keycloak integration, comprehensive data science libraries, and Oracle database support.

## Files

- **Dockerfile**: Extends the Harbor Airflow base image with OAuth, ML libraries, and Oracle support
- **build-custom-image.sh**: Build and push script for the custom image
- **requirements.airflow.txt**: Python data science and ML dependencies
- **webserver_config.py**: Flask AppBuilder webserver configuration for OAuth
- **README.md**: This documentation file

## Dependencies Added

### OAuth/Authentication
- `flask-oauthlib==0.9.6`: Flask OAuth library for OAuth provider integration
- `authlib==1.2.1`: Modern OAuth/OIDC library
- `requests-oauthlib==1.1.0`: OAuth for HTTP requests (pinned for compatibility)

### Data Science & ML Libraries
- Core: pandas, numpy, scipy, scikit-learn
- ML Frameworks: xgboost, lightgbm, catboost, h2o
- Visualization: matplotlib, seaborn, plotly
- Statistical: statsmodels

### Database & Storage
- Oracle: cx_Oracle, oracledb (with Instant Client 21.13)
- Object Storage: minio
- Additional: SQLAlchemy, psycopg2, pyarrow

### System Components
- Java 17 (OpenJDK) for h2o support
- Oracle Instant Client 21.13 for database connectivity

## Build Process

1. **Base Image**: Uses `${HARBOR_URL}/${HARBOR_PROJECT}/airflow:${AIRFLOW_TAG}` from environment
2. **System Packages**: Installs build tools, Java 17, Oracle Instant Client
3. **Python Dependencies**: Installs OAuth and data science libraries
4. **Configuration**: Copies webserver config for OAuth integration
5. **Target Image**: Creates `${HARBOR_URL}/${HARBOR_PROJECT}/airflow:${AIRFLOW_TAG}-oauth-v2`

## Environment Variables Required

The build script reads from `../.env.local`:
- `HARBOR_URL`: Harbor registry URL
- `HARBOR_PROJECT`: Harbor project name
- `HARBOR_USER`: Harbor username
- `HARBOR_ADMIN_PASSWORD`: Harbor password
- `AIRFLOW_TAG`: Base Airflow version tag

## Usage

```bash
# Ensure .env.local is configured in apps/airflow/
cd apps/airflow/img-prep

# Build and push custom image
./build-custom-image.sh
```

### Build Features
- Automatic Harbor registry login
- Docker legacy builder for insecure registry support
- Build date and metadata labels
- Dependency verification steps
- Error handling with automatic cleanup

### Advanced Options

**Offline Build** (when Oracle client download fails):
1. Download Oracle Instant Client manually from Oracle website
2. Place `instantclient-basic-linux.x64-21.13.0.0.0dbru.zip` in `img-prep/` directory
3. Uncomment offline build section in Dockerfile

**Custom Oracle Client Version**:
```bash
# Edit Dockerfile and change ORACLE_CLIENT_VERSION build arg
docker build --build-arg ORACLE_CLIENT_VERSION=19_21 ...
```

## Integration

After building, update `values/airflow-values.yaml`:

```yaml
images:
  airflow:
    repository: ${HARBOR_URL}/${HARBOR_PROJECT}/airflow
    tag: "${AIRFLOW_TAG}-oauth-v2"
    pullPolicy: Always
```

## Verification

The build includes comprehensive verification:
- OAuth dependencies import check
- Data science libraries version check
- Java runtime verification
- Oracle client library verification
- h2o initialization test

## Image Metadata

Labels added to the image:
- `build-date`: Build timestamp
- `base-image`: Source base image
- `oauth-enabled`: OAuth support flag
- `java.version`: OpenJDK version
- `oracle.client`: Oracle client version
- `includes`: Summary of included components

## Troubleshooting

**Build fails on Oracle Client download**:
- Use offline build method (see Advanced Options)
- Check network connectivity and proxy settings

**Docker BuildKit errors**:
- Script automatically disables BuildKit for insecure registry support
- Ensure Docker daemon allows insecure registries in configuration

**Push fails**:
- Verify Harbor credentials in `.env.local`
- Check Harbor project permissions
- Ensure registry is accessible from build machine