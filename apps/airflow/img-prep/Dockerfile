# Custom Airflow image with OAuth dependencies for Keycloak integration
# Base image from Harbor registry
# Use build args to pass dynamic values: docker build --build-arg BASE_IMAGE=<image> ...
ARG BASE_IMAGE
FROM ${BASE_IMAGE}

# Switch to root for package installation
USER root

# Install system dependencies for data science, ML, and Oracle support
RUN apt-get update && apt-get install -y \
    build-essential \
    curl \
    git \
    libpq-dev \
    libssl-dev \
    vim \
    wget \
    unzip \
    libaio-dev \
    && rm -rf /var/lib/apt/lists/* && \
    (test -L /lib/x86_64-linux-gnu/libaio.so.1 || ln -s /lib/x86_64-linux-gnu/libaio.so.1t64 /lib/x86_64-linux-gnu/libaio.so.1) && \
    ldconfig

# Install Java JRE for h2o (using Java 17, compatible with h2o)
RUN apt-get update && apt-get install -y \
    openjdk-17-jre-headless \
    && rm -rf /var/lib/apt/lists/*

ENV JAVA_HOME=/usr/lib/jvm/java-17-openjdk-amd64
ENV PATH=$JAVA_HOME/bin:$PATH

# Install Oracle Instant Client for cx_Oracle and oracledb
# Supports both online (wget) and offline (COPY) installation methods
# Set ORACLE_CLIENT_VERSION at build time: --build-arg ORACLE_CLIENT_VERSION=19_21
ARG ORACLE_CLIENT_VERSION=21_13
ENV ORACLE_HOME=/opt/oracle
ENV LD_LIBRARY_PATH=$ORACLE_HOME/instantclient_${ORACLE_CLIENT_VERSION}:$ORACLE_HOME/lib:$LD_LIBRARY_PATH
ENV PATH=$ORACLE_HOME/instantclient_${ORACLE_CLIENT_VERSION}:$PATH

# Copy Oracle client if available locally (for offline/air-gapped builds)
COPY instantclient-basic-linux.x64-*.zip /tmp/ 2>/dev/null || true

# Install Oracle Instant Client (online or offline)
RUN mkdir -p /opt/oracle && \
    cd /opt/oracle && \
    if ls /tmp/instantclient-basic-linux.x64-*.zip 1> /dev/null 2>&1; then \
        echo "📦 Using local Oracle Instant Client for offline build"; \
        cp /tmp/instantclient-basic-linux.x64-*.zip . && \
        unzip instantclient-basic-linux.x64-*.zip && \
        rm instantclient-basic-linux.x64-*.zip; \
    else \
        echo "🌐 Downloading Oracle Instant Client (online build)"; \
        wget --timeout=30 --tries=3 \
        https://download.oracle.com/otn_software/linux/instantclient/2113000/instantclient-basic-linux.x64-21.13.0.0.0dbru.zip || \
        { echo "❌ ERROR: Failed to download Oracle Instant Client."; \
        echo "This is required for cx_Oracle and oracledb."; \
        echo "For offline build: Download from https://www.oracle.com/database/technologies/instant-client/downloads.html"; \
        echo "Place the file in the build directory as: instantclient-basic-linux.x64-21.13.0.0.0dbru.zip"; \
        exit 1; }; \
        unzip instantclient-basic-linux.x64-21.13.0.0.0dbru.zip && \
        rm instantclient-basic-linux.x64-21.13.0.0.0dbru.zip; \
    fi && \
    mkdir -p /opt/oracle/lib && \
    ln -s /opt/oracle/instantclient_${ORACLE_CLIENT_VERSION}/libclntsh.so /opt/oracle/lib/libclntsh.so && \
    ln -s /opt/oracle/instantclient_${ORACLE_CLIENT_VERSION}/libclntsh.so.* /opt/oracle/lib/ && \
    echo /opt/oracle/instantclient_${ORACLE_CLIENT_VERSION} > /etc/ld.so.conf.d/oracle-instantclient.conf && \
    ldconfig && \
    echo "✅ Oracle Instant Client ${ORACLE_CLIENT_VERSION} installed successfully"

# Create runtime initialization script for h2o and Oracle (as root)
# Use ARG to make version dynamic in runtime script
ARG ORACLE_CLIENT_VERSION=21_13
RUN echo '#!/bin/bash' > /usr/local/bin/init-runtime.sh && \
    echo '# Clean h2o cache on container start to prevent version conflicts' >> /usr/local/bin/init-runtime.sh && \
    echo 'rm -rf /home/airflow/.h2o 2>/dev/null || true' >> /usr/local/bin/init-runtime.sh && \
    echo 'rm -rf /tmp/h2o-* 2>/dev/null || true' >> /usr/local/bin/init-runtime.sh && \
    echo "export LD_LIBRARY_PATH=/opt/oracle/instantclient_${ORACLE_CLIENT_VERSION}:/opt/oracle/lib:\$LD_LIBRARY_PATH" >> /usr/local/bin/init-runtime.sh && \
    echo 'export ORACLE_HOME=/opt/oracle' >> /usr/local/bin/init-runtime.sh && \
    chmod +x /usr/local/bin/init-runtime.sh

# Switch to airflow user for pip installs
USER airflow

# Install OAuth dependencies for Keycloak integration (PRESERVED)
# Note: flask-oauthlib requires requests-oauthlib<1.2.0
RUN pip install --no-cache-dir \
    requests-oauthlib==1.1.0 \
    flask-oauthlib==0.9.6 \
    authlib==1.2.1

# Copy requirements file for data science packages
COPY --chown=airflow:root requirements.airflow.txt /tmp/requirements.airflow.txt

# Install data science and ML packages from requirements file
RUN pip install --no-cache-dir -r /tmp/requirements.airflow.txt && \
    rm -rf /home/airflow/.h2o 2>/dev/null || true

# Verify OAuth dependencies are installed correctly (PRESERVED)
RUN python -c "import flask_oauthlib; print('flask-oauthlib installed')" && \
    python -c "import authlib; print('authlib installed')" && \
    python -c "import requests_oauthlib; print('requests-oauthlib installed')" && \
    echo "All OAuth dependencies installed successfully"

# Verify data science packages are installed correctly
RUN echo "Verifying data science installations..." && \
    java -version && \
    python -c "import sys; print(f'Python: {sys.version}')" && \
    python -c "import pandas; print(f'pandas: {pandas.__version__}')" && \
    python -c "import numpy; print(f'numpy: {numpy.__version__}')" && \
    python -c "import sklearn; print(f'scikit-learn: {sklearn.__version__}')" && \
    python -c "import cx_Oracle; print(f'cx_Oracle: {cx_Oracle.version}')" && \
    python -c "import oracledb; print(f'oracledb: {oracledb.__version__}')" && \
    python -c "import h2o; print(f'h2o: {h2o.__version__}')" && \
    echo "✅ All critical components verified successfully!"

# Set working directory
WORKDIR /opt/airflow

# Copy FAB webserver configuration (PRESERVED)
COPY --chown=airflow:root webserver_config.py /opt/airflow/webserver_config.py

# Labels
LABEL maintainer="MLOps Team"
LABEL description="Custom Airflow with OAuth, data science libraries, h2o, and Oracle support for air-gapped deployment"
LABEL oauth-enabled="true"
LABEL java.version="OpenJDK 17"
LABEL oracle.client="21.13"
LABEL includes="OAuth,h2o,cx_Oracle,oracledb,pandas,numpy,scikit-learn,xgboost,lightgbm,catboost,statsmodels,plotly,minio"

# Ensure we're running as airflow user
USER airflow