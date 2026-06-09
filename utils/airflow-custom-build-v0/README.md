# Custom Airflow Image — v0 (synced with Jupyter in every case)

The **version-synced** sibling of `utils/airflow-custom-build`. Same image shape — Keycloak OAuth on
the vetted Harbor base `mlops/airflow:3.0.2` (Python 3.12), plus the full Spark/data-science driver
stack in an isolated **Python 3.11 venv** (`/opt/mlops-venv`) — with **one deliberate difference**:

> **v0's `requirements.*.txt` are byte-identical to `utils/jupyter-custom-build`'s (exact pins).**
> The venv stack is therefore identical, version-for-version, to the Jupyter driver. The robust
> sibling instead leaves them unpinned and lets pip resolve current versions.

Both variants put the Spark/DS stack in the py3.11 venv (pyspark 3.5.8 etc. need Python ≤3.11),
and run Airflow core + Keycloak OAuth (Authlib) on the base's Python 3.12. The venv **isolates**
the stack, so Airflow core is not disturbed either way.

## The two variants

| | `utils/airflow-custom-build` | `utils/airflow-custom-build-v0` (this) |
| --- | --- | --- |
| Goal | Don't sync to Jupyter | **Sync with Jupyter** in every case |
| `requirements.*.txt` | Same package *set* as Jupyter, **unpinned** | **Byte-identical** to Jupyter (exact pins) |
| Venv stack versions | Latest compatible (resolved at build) | Exactly Jupyter's pins |
| Base / interpreters | `mlops/airflow:3.0.2` (py3.12) + py3.11 venv | same |
| Image tag prefix | `oauth-v2` | `oauth-v0` |
| Docs | `docs/dependency-divergences.md` (divergence from Jupyter) | `docs/incompatibilities.md` (Jupyter→Airflow incompatibility table) |
| When to use | You want current/maintained versions | You need libraries *identical* to the Jupyter driver |

**`docs/incompatibilities.md`** is the single master table of Jupyter→Airflow version
incompatibilities — i.e. why Jupyter's pins can't go into Airflow's *own* interpreter, which is
exactly why the stack is isolated in the venv. Per package: Jupyter version, needed-in-Airflow,
level, recommendation.

## Layout

| File | Purpose |
| --- | --- |
| `Dockerfile.airflow` | venv recipe (identical to the robust variant) — Spark/DS stack into `/opt/mlops-venv` (py3.11); OAuth (Authlib) on the base py3.12. |
| `build-airflow-image.sh` | Orchestrator — reads `utils/.env.local` + `utils/.env.airflow-v0`. |
| `requirements.{minimal,standard,full}.txt` | **Byte-identical copies of** `utils/jupyter-custom-build/requirements.*.txt`. Keep in sync. |
| `verify_packages.py` | In-build import check, run on the venv python (OAuth verified separately on the base). |
| `webserver_config.py` | Keycloak OIDC → Airflow role mapping (unchanged). |
| `docs/incompatibilities.md` | Master table of every Jupyter↔Airflow version incompatibility + recommendations. |

Shared / inherited:

| File | Purpose |
| --- | --- |
| `utils/.env.local` | Harbor creds + the version-locked Spark/JAR/H2O/Java/Oracle/setuptools build-args. |
| `utils/.env.airflow-v0` | v0 image coordinates (template: `utils/.env.airflow-v0.template`); base `3.0.2`, tag prefix `oauth-v0`. |

## Keeping v0 in sync with Jupyter

The point of v0 is zero drift from the Jupyter driver. Whenever
`utils/jupyter-custom-build/requirements.*.txt` change, copy them over verbatim:

```bash
cp utils/jupyter-custom-build/requirements.{minimal,standard,full}.txt utils/airflow-custom-build-v0/
```

The system-linked versions (Spark, PySpark, the five JARs, H2O, PySparkling, setuptools) already
come from the shared `utils/.env.local`, so they track Jupyter automatically.

## Build

```bash
cp utils/.env.airflow-v0.template utils/.env.airflow-v0   # first-time setup
./utils/airflow-custom-build-v0/build-airflow-image.sh --dry-run
```

Flags (`--dry-run` / `--promote` / `--skip-smoke`) behave exactly as in `utils/airflow-custom-build`.
Because the stack is isolated in the venv, Jupyter's exact pins (which are internally consistent —
they're what the Jupyter image ships) install cleanly and the venv `pip check` gate passes.

## Using the data-science / Spark stack from DAGs

The DS stack (pandas, h2o, pyspark, oracledb, …) lives in the **py3.11 venv**, **not** in Airflow's
own py3.12 — by design, because Jupyter's pins (`sqlalchemy 2.0`, `pandas 2.2`) would break Airflow
core (see `docs/incompatibilities.md`). So a plain `PythonOperator` task **cannot** `import pandas`;
it runs in Airflow's interpreter, which deliberately doesn't carry the stack.

Reach the venv explicitly instead. The image exposes it three ways:

| Handle | Use |
| --- | --- |
| `$MLOPS_PYTHON` (`/opt/mlops-venv/bin/python`) | env var for operators / templates |
| `mlops-python` | shell shim on `PATH` for `BashOperator` |
| `$MLOPS_VENV` (`/opt/mlops-venv`) | the venv root |

```python
import os
from airflow.decorators import task

# Runs the callable in the py3.11 venv — pandas/h2o/pyspark are all importable here.
@task.external_python(python=os.environ["MLOPS_PYTHON"])
def featurize():
    import pandas as pd
    ...
```

Equivalent classic forms: `ExternalPythonOperator(python=os.environ["MLOPS_PYTHON"], ...)`, or a
`BashOperator` calling `mlops-python your_script.py`. The Spark **driver** already uses this venv
(`PYSPARK_PYTHON`), so a `spark-submit` from a DAG matches the 3.11 Spark executor for cloudpickle.

## Docs

- `docs/data-scientist-guide.md` — how DAGs use the DS stack (`@ds_task`), with examples.
- `docs/packaged-versions.md` — packaged libraries + pinned versions (last build reference).
- `docs/incompatibilities.md` — Jupyter↔Airflow version conflict table (why the venv exists).
- `docs/gaps.md` — review gaps and their resolution status.
