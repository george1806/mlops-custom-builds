"""Verify python packages installed in the Spark executor image."""

import sys
import importlib

CRITICAL = [
    ("pyspark",      "pyspark",       "__version__"),
    ("h2o",          "h2o",           "__version__"),
    ("numpy",        "numpy",         "__version__"),
    ("pandas",       "pandas",        "__version__"),
    ("sklearn",      "scikit-learn",  "__version__"),
    ("minio",        "minio",         "__version__"),
]

OPTIONAL = [
    ("scipy",        "scipy",         "__version__"),
    ("xgboost",      "xgboost",       "__version__"),
    ("lightgbm",     "lightgbm",      "__version__"),
    ("catboost",     "catboost",      "__version__"),
    ("mlflow",       "mlflow",        "__version__"),
    ("statsmodels",  "statsmodels",   "__version__"),
    ("networkx",     "networkx",      "__version__"),
    ("graphframes",  "graphframes-py", "__version__"),
    ("tensorflow",   "tensorflow",    "__version__"),
    ("torch",        "torch",         "__version__"),
    ("torchvision",  "torchvision",   "__version__"),
    ("polars",       "polars",        "__version__"),
    ("pyarrow",      "pyarrow",       "__version__"),
    ("featuretools", "featuretools",  "__version__"),
    ("tsfresh",      "tsfresh",       "__version__"),
    ("prophet",      "prophet",       "__version__"),
]


def check_package(mod, name, attr):
    """Import one package and return ('ok'|'fail', formatted_line)."""
    try:
        m = importlib.import_module(mod)
        ver = getattr(m, attr, "installed")
        return "ok", f"  ✅ {name}: {ver}"
    except Exception as e:
        return "fail", f"  ❌ {name}: {e}"


def render_report(ok, warn, fail):
    """Print the verification report and exit non-zero if any critical failed."""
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


def main():
    """Run the verification across CRITICAL and OPTIONAL package lists."""
    ok, warn, fail = [], [], []

    for mod, name, attr in CRITICAL:
        status, line = check_package(mod, name, attr)
        (ok if status == "ok" else fail).append(line)

    for mod, name, _attr in OPTIONAL:
        status, _line = check_package(mod, name, _attr)
        if status == "ok":
            ok.append(_line)
        else:
            warn.append(f"  ⚠️  {name}: not installed (optional)")

    render_report(ok, warn, fail)


if __name__ == "__main__":
    main()
