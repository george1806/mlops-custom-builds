# Gaps — airflow-custom-build-v0

Review of `utils/airflow-custom-build-v0` against three references: the Jupyter driver
(`utils/jupyter-custom-build`), the Spark executor (`utils/spark-executor-build`), and the
original **working** Keycloak OAuth image (`apps/airflow/img-prep`). This catalogues what is
confirmed good and where the gaps are, so they can be closed before the image is relied on.

Legend — **Severity**: 🟥 high (functional/build-blocking) · 🟧 medium · 🟨 low/info.

---

## Resolution status (2026-06-09)

Direction chosen: **keep the venv isolation + full Jupyter sync** (rebasing Airflow to py3.11 was
rejected — the conflict is a *library* conflict, not a Python-version one, so it would still need
the venv while adding a new base to mirror). Each gap was closed as follows.

| # | Status | What changed |
| --- | --- | --- |
| G1 | ✅ resolved | venv exposed as the default DS interpreter: `ENV MLOPS_PYTHON`/`MLOPS_VENV`, `mlops-python` PATH shim, and the `@task.external_python` contract documented in `data-scientist-guide.md`. Airflow's own `python` is left untouched (core safety). |
| G2 | ✅ validated | Built via `build-airflow-image.sh --dry-run` (see build log). |
| G3 | ✅ resolved | Image is now self-sufficient: installs `apache-airflow-providers-fab` + `authlib` against Airflow's official constraints (`constraints-${AIRFLOW_BASE_TAG}/constraints-3.12.txt`). Verification asserts `authlib` + `flask_appbuilder.AUTH_OAUTH` + `FabAuthManager` and drops the irrelevant `oauthlib` check. |
| G4 | ✅ resolved | The constrained install pins Authlib deterministically to Airflow's tested version (no unpinned drift). |
| G5 | ⏳ partial | Build verifies the Keycloak libs import; a **live Keycloak login** still needs a deployment smoke test. |
| G6 | ✅ resolved | Dead `init-runtime.sh` removed; `ENV` directives already carry the Oracle/Spark config. |

Version sync (requirement #2) was already satisfied — `requirements.*.txt` byte-identical to
Jupyter (all stages) + build-args from shared `utils/.env.local`. (Unrelated: `spark-executor`
`networkx 3.4.2` lags Jupiter's `3.6.1` — the executor's drift, out of v0 scope.)

---

## Confirmed good

- **Version sync to Jupyter.** `requirements.{minimal,standard,full}.txt` are **byte-identical** to
  `jupyter-custom-build` (all three stages). Version-linked packages (pyspark, h2o, pysparkling,
  Spark, Iceberg, hadoop-aws, aws-sdk-bundle, GraphFrames, Trino, setuptools, Java) come via
  `--build-arg` from the **shared `utils/.env.local`** — the same source Jupyter and the Spark
  executor read. So the data-science version set = Jupyter = Spark executor.
- **Venv isolation is the right call.** The synced stack installs into `/opt/mlops-venv`
  (Python 3.11), not Airflow's Python 3.12, which avoids the hard Airflow conflicts catalogued in
  [`incompatibilities.md`](incompatibilities.md) (e.g. `sqlalchemy 2.0.49` vs Airflow's `<2.0`,
  `pandas 2.2.3` vs providers). The original OAuth image hit exactly this — it pinned
  `sqlalchemy==1.4.53` "because Airflow 3.0.2 requires SQLAlchemy <2.0"
  (`apps/airflow/img-prep/requirements.airflow.txt:44`).
- **Keycloak config matches the working image.** `webserver_config.py` is byte-identical to the
  original working `apps/airflow/img-prep/webserver_config.py` (same `AUTH_TYPE = AUTH_OAUTH`,
  Keycloak `OAUTH_PROVIDERS`, role mappings, JMESPath, logout).
- **Auth-manager wiring exists at the deployment layer.**
  `apps/airflow/values/airflow-values.yaml:26` sets
  `auth_manager: …fab_auth_manager.FabAuthManager` — the image does not (and should not) own this.

---

## Gap table

| # | Gap | Severity | Where | Risk |
| --- | --- | --- | --- | --- |
| G1 | DS stack in venv is not importable from Airflow's task Python | 🟥 high | `Dockerfile.airflow` (venv design) | DAGs with inline DS imports break |
| G2 | Image has never been built end-to-end | 🟥 high | whole image | Every assumption below is unproven |
| G3 | OAuth verification asserts more than it installs | 🟥 high | `Dockerfile.airflow:182,205` | Build can fail on a base-image assumption |
| G4 | `authlib` installed unpinned | 🟧 medium | `Dockerfile.airflow:182` | Non-reproducible; can move FAB off its lib |
| G5 | Dropped `flask-oauthlib` + `requests-oauthlib` vs the working image | 🟨 low/info | `Dockerfile.airflow:182` | Deviation from the known-good baseline |
| G6 | `init-runtime.sh` built but never invoked | 🟨 low | `Dockerfile.airflow:137` | Per-start h2o cache purge never runs |

---

## G1 — DS stack isolated in the venv → invisible to Airflow tasks  🟥

**What.** The original working image installed the data-science libraries into **Airflow's own
interpreter**, so a DAG could `import pandas / h2o / cx_Oracle` inline. In v0 the stack lives in
`/opt/mlops-venv` (Python 3.11), separate from Airflow's Python 3.12. A task's default Python
cannot see those packages.

**Impact.** Any DAG doing inline DS imports **fails** unless it targets the venv explicitly —
`ExternalPythonOperator` / `PythonVirtualenvOperator` pointed at `/opt/mlops-venv/bin/python`,
`BashOperator` calling that interpreter, or `spark-submit`. This is a behavioral change from the
image that previously "worked."

**Action.** Decide the DAG execution model:
- "Submit Spark / external-python jobs" → venv is correct, document the operator pattern for DAG
  authors.
- "Inline DS imports in tasks" → the venv breaks them; either install the DS stack into Airflow's
  interpreter (re-introduces the `incompatibilities.md` conflicts) or standardise on the external
  interpreter.

## G2 — Never built end-to-end  🟥

**What.** The venv-in-3.0.2 model is wired but has not been built once. Unconfirmed: python3.11
apt-installs on the `mlops/airflow:3.0.2` base, the venv install of Jupyter's exact pins, the
`pip check` gate, and all of the auth assumptions in G3.

**Action.** Run `./build-airflow-image.sh --dry-run` (builds + verifies locally, no push) and read
the verification output — same approach used to validate the Spark executor.

## G3 — OAuth verification asserts more than the image installs  🟥

**What.** The Dockerfile installs only `authlib` (`:182`), but the verification at `:205` does:

```
import authlib, oauthlib; from flask_appbuilder.security.manager import AUTH_OAUTH
```

`oauthlib` and `flask_appbuilder` are **assumed present in the base image** and are never installed
here. The companion doc `../airflow-custom-build/docs/dependency-divergences.md:53` *infers* the
base ships `Authlib 1.3.1` via FAB — but that is an inference, not a tested fact, and `oauthlib` is
not referenced anywhere.

**Impact.** If the base lacks `apache-airflow-providers-fab` (→ `flask_appbuilder`) or `oauthlib`,
the build dies at the verification step — even though Keycloak-via-Authlib might work regardless,
since FAB's `AUTH_OAUTH` uses **Authlib**, not `oauthlib`.

**Action.** Either confirm the base ships both at build time, or make the image self-sufficient:
`pip install apache-airflow-providers-fab` explicitly and drop the `oauthlib` assertion (it is not
the library FAB actually uses).

## G4 — `authlib` installed unpinned  🟧

**What.** `pip install … authlib` with no version (`:182`). The original pinned `authlib==1.2.1`;
the main variant's doc says "do **not** pin — keep the base's `1.3.1`." Unpinned `pip install` is a
no-op *if* authlib is already present, but on a base without it (or under upgrade semantics) it
pulls **latest**, which can move FAB off the version it was tested with.

**Action.** For a reproducible "synced" image, either drop the install and rely on the base, or pin
to the base's exact authlib version. Clarify the intent in one place.

## G5 — Dropped `flask-oauthlib` + `requests-oauthlib`  🟨

**What.** The original known-good image installed `requests-oauthlib==1.1.0`,
`flask-oauthlib==0.9.6`, `authlib==1.2.1` (`apps/airflow/img-prep/Dockerfile:88-90`). v0 installs
only `authlib`. Dropping the two legacy libs is correct for modern FAB (which uses Authlib), but it
is a deviation from the baseline that demonstrably worked.

**Action.** Treat as a validation item, not a code change — confirm Keycloak login end-to-end on
the built image before declaring parity with the original.

## G6 — `init-runtime.sh` is created but never invoked  🟨

**What.** `Dockerfile.airflow:137` writes `/usr/local/bin/init-runtime.sh` (h2o cache purge +
Oracle/Spark env), but the base ENTRYPOINT/CMD are inherited, so it never runs unless the
deployment sources it. The `ENV` directives cover most config; the per-start h2o cache cleanup does
not happen.

**Action.** Either wire the script into container start (deployment command) or drop it and rely on
the `ENV` directives alone.

---

## Summary

- **Versions:** synced to Jupyter (and the executor where they overlap) — no gap.
- **Auth:** config and deployment wiring are present and match the working original, but rest on
  three unverified base-image assumptions (FAB provider, `flask_appbuilder`, `oauthlib`) and have
  never been built — "wired" is not yet "proven."
- **Priority order to close:** G2 (build it) settles G3 empirically; then resolve G1 (DAG execution
  model), then G4. G5/G6 are validation/cleanup items.
