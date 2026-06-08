"""
Package verification script — runs inside the Docker image during build, on the
Python 3.11 venv (/opt/mlops-venv) that holds the Spark + data-science stack.
Critical packages (hard fail): build fails if any import breaks.
Optional packages (soft warn): missing = WARNING only, build continues.

Mirrors utils/jupyter-custom-build/verify_packages.py. The Keycloak OAuth libs
(Authlib/oauthlib) are NOT checked here — they live in Airflow's separate Python
3.12 and are verified directly in Dockerfile.airflow.
"""

import sys
import importlib

CRITICAL = [
    # (import_name,    display_name,     version_attr)
    # Spark + data-science stack (in the venv).
    ("cx_Oracle", "cx_Oracle", "version"),
    ("oracledb", "oracledb", "__version__"),
    ("h2o", "h2o", "__version__"),
    ("trino", "trino", "__version__"),
    ("pyspark", "pyspark", "__version__"),
    ("numpy", "numpy", "__version__"),
    ("pandas", "pandas", "__version__"),
    ("sklearn", "scikit-learn", "__version__"),
    ("matplotlib", "matplotlib", "__version__"),
    ("seaborn", "seaborn", "__version__"),
    ("minio", "minio", "__version__"),
    ("pytest", "pytest", "__version__"),
    ("jupyterlab_git", "jupyterlab-git", "__version__"),
    ("black", "black", "__version__"),
    ("isort", "isort", "__version__"),
]

OPTIONAL = [
    ("scipy", "scipy", "__version__"),
    ("plotly", "plotly", "__version__"),
    ("xgboost", "xgboost", "__version__"),
    ("lightgbm", "lightgbm", "__version__"),
    ("catboost", "catboost", "__version__"),
    ("mlflow", "mlflow", "__version__"),
    ("statsmodels", "statsmodels", "__version__"),
    ("hypothesis", "hypothesis", "__version__"),
    ("kubernetes", "kubernetes", "__version__"),
    ("jupyter_dash", "jupyter-dash", "__version__"),
    # Graph ML — present in standard/full stages; absent in minimal. Soft-warn so minimal builds pass.
    ("networkx", "networkx", "__version__"),
    # graphframes-py pip package — import name is 'graphframes'. JAR presence verified separately.
    ("graphframes", "graphframes-py", "__version__"),
]

ok, warn, fail = [], [], []

for mod, name, attr in CRITICAL:
    try:
        m = importlib.import_module(mod)
        ver = getattr(m, attr, "installed")
        ok.append(f"  ✅ {name}: {ver}")
    except Exception as e:
        fail.append(f"  ❌ {name}: {e}")

for mod, name, attr in OPTIONAL:
    try:
        m = importlib.import_module(mod)
        ver = getattr(m, attr, "installed")
        ok.append(f"  ✅ {name}: {ver}")
    except Exception as e:
        warn.append(f"  ⚠️  {name}: not installed (optional)")

print(f"\nPython: {sys.version}")
print("\n--- Verified ---")
for line in ok:
    print(line)

if warn:
    print("\n--- Optional (not installed) ---")
    for line in warn:
        print(line)

if fail:
    print("\n--- FAILED ---")
    for line in fail:
        print(line)
    sys.exit(1)

print(f"\n✅ All {len(ok)} packages verified ({len(warn)} optional skipped)")
