# Testing Results & Verification Report

All automated unit tests and Kubernetes integration tests were executed against the live Minikube cluster (`v1.37.0`, Docker driver, `faralpha` namespace). Raw command outputs are archived under `docs/evidence/`.

## Summary Matrix

| Test ID | Description | Status | Evidence File |
|---|---|---|---|
| Unit | Flask endpoint & error handling unit tests (`pytest`) | **Pass** (13/13) | [unit-test-results.txt](evidence/unit-test-results.txt) |
| Test A | Infrastructure, pod readiness, services, PV/PVC, Metrics Server | **Pass** | [cluster-status.txt](evidence/cluster-status.txt), [deployment-status.txt](evidence/deployment-status.txt), [services.txt](evidence/services.txt), [persistent-storage.txt](evidence/persistent-storage.txt) |
| Test B | Live API functionality (`GET /`, `POST /data`, `GET /data`, probes, 400 validation) | **Pass** | [api-tests.txt](evidence/api-tests.txt) |
| Test C | MongoDB authentication enforcement & least-privilege verification | **Pass** | [authentication-test.txt](evidence/authentication-test.txt) |
| Test D | Database persistence across `mongodb-0` pod deletion & recreation | **Pass** | [persistence-test.txt](evidence/persistence-test.txt) |
| Test E | Flask Deployment self-healing on pod deletion | **Pass** | [self-healing-test.txt](evidence/self-healing-test.txt) |
| Test F | CoreDNS service resolution & authenticated DB ping from Flask pod | **Pass** | [dns-resolution.txt](evidence/dns-resolution.txt) |
| Test G | Resource requests (`200m`/`250M`) and limits (`500m`/`500M`) verification | **Pass** | [resource-configuration.txt](evidence/resource-configuration.txt) |
| Test H | HPA CPU-based scale-up (`2 -> 4`) and scale-down (`4 -> 3 -> 2`) | **Pass** | [autoscaling-observations.txt](evidence/autoscaling-observations.txt) |
| Test I | Controlled rolling update (`kubectl rollout restart deployment/flask-app`) | **Pass** | [rolling-update-test.txt](evidence/rolling-update-test.txt) |

---

## Detailed Test Records

### Unit Tests (`tests/test_app.py`)
- **Command**: `pytest -v /app/tests` inside `faralpha-flask:1.0.0` (mocked `collection` / `db` boundary).
- **Expected**: All 13 unit tests pass (root message, `POST /data` 201, `GET /data` 200 without `_id`, 400 for invalid JSON/non-object JSON, 503 on `PyMongoError`, `/healthz` and `/readyz`).
- **Actual**: `13 passed in 0.78s`.
- **Issues / Corrective Action**: None. Note that unit tests validate application logic with mocked PyMongo objects; real database and cluster behavior are verified separately in Tests A–I.

### Test A: Infrastructure Validation
- **Procedure**: Inspected `minikube status`, `kubectl get nodes`, `kubectl get pods -n kube-system`, `kubectl get deployments,statefulsets,pods,hpa -n faralpha -o wide`, `kubectl get svc,endpoints -n faralpha -o wide`, `kubectl get pv faralpha-mongodb-pv`, and `kubectl get pvc -n faralpha`.
- **Expected**: 1 node `Ready`, `metrics-server` and `coredns` running, 2/2 Flask pods `Running`, 1/1 `mongodb-0` `Running`, PV/PVC `Bound`, internal MongoDB ClusterIP & headless Services, NodePort Flask Service (`30080`), and HPA active.
- **Actual**: All resources healthy and `Bound`; `kubectl top nodes` and `kubectl top pods -n faralpha` report live CPU and memory metrics.
- **Issues / Corrective Action**: In `scripts/deploy.ps1`, `minikube addons list` table formatting caused an initial regex check to re-run `minikube addons enable metrics-server` even when already enabled, briefly restarting `metrics-server`. Updated `scripts/deploy.ps1` to check `kubectl get deployment metrics-server -n kube-system` before running `minikube addons enable`.

### Test B: API Functionality
- **Procedure**: Exposed `flask-service` via `minikube service flask-service -n faralpha --url` (`http://127.0.0.1:55533`) and ran `scripts/smoke-test.ps1` plus `curl.exe` negative validation checks.
- **Expected**: `GET /` returns `200` with dynamic timestamp; `/healthz` and `/readyz` return `200`; `POST /data` returns `201` `{"status":"Data inserted"}`; `GET /data` returns `200` array with inserted record and no `_id`; invalid JSON and JSON arrays return `400`.
- **Actual**: All checks passed (`smoke-25e3eb12` inserted and retrieved; invalid JSON and `[1,2,3]` returned HTTP `400`).

### Test C: MongoDB Authentication & Least Privilege
- **Procedure**: Executed PyMongo verification inside `flask-app-6bc448575d-7lsz5`:
  1. Unauthenticated `find()` on `flask_db.data`.
  2. Connection with invalid credentials.
  3. Authenticated `ping` using `MONGODB_URI` (`authSource=flask_db`).
  4. Inspection of `connectionStatus` roles and attempts to write to `other_db` and run `admin.command("usersInfo")`.
- **Expected**: Unauthenticated and invalid-credential operations fail; valid `flask_app` succeeds only on `flask_db`.
- **Actual**:
  - Unauthenticated read rejected (`code=13, Command find requires authentication`).
  - Invalid credentials rejected (`code=18, Authentication failed.`).
  - Valid `flask_app` ping succeeded (`{'ok': 1.0}`), role `{'role': 'readWrite', 'db': 'flask_db'}`.
  - Write to `other_db` (`code=13`) and `admin.usersInfo` (`code=13`) both rejected.

### Test D: Database Persistence
- **Procedure**: Ran `scripts/test-persistence.ps1`: inserted `persist-5c4a8755`, deleted `pod/mongodb-0`, waited for `mongodb-0` and `flask-app` pods to become `Ready`, then queried `GET /data`.
- **Expected**: `mongodb-0` recreates cleanly with `mongodb-pvc` still `Bound` to `faralpha-mongodb-pv`, and previously inserted records remain present.
- **Actual**: `persist-5c4a8755` (as well as earlier `smoke-c3c0af6d` and `persist-84944c15`) survived pod deletion and recreation.
- **Issues / Corrective Action**: During the first run of `test-persistence.ps1`, querying Flask immediately after `mongodb-0` became `Ready` hit a brief connection close because Flask's `/readyz` probe hadn't yet transitioned back to `Ready`. Updated `scripts/test-persistence.ps1` to wait for `pod -l app=flask-app` readiness after `mongodb-0` recovers.

### Test E: Flask Self-Healing
- **Procedure**: Recorded existing Flask pods (`7lsz5`, `8szq2`), deleted `pod/flask-app-6bc448575d-7lsz5`, waited for Deployment rollout, and called `GET /`.
- **Expected**: ReplicaSet creates a replacement pod automatically and `flask-service` continues serving HTTP `200`.
- **Actual**: Replacement pod `flask-app-6bc448575d-jhfkr` became `1/1 Running` (`2/2` Ready) and `GET /` returned HTTP `200`.

### Test F: Kubernetes DNS Resolution
- **Procedure**: Ran Python `socket.gethostbyname` and PyMongo `ping` inside `flask-app-6bc448575d-7lsz5`.
- **Expected**: Short, namespace-qualified, and FQDN names resolve to `mongodb` ClusterIP (`10.108.142.108`), and headless pod DNS resolves to `mongodb-0` Pod IP (`10.244.0.4`).
- **Actual**:
  - `mongodb` -> `10.108.142.108`
  - `mongodb.faralpha` -> `10.108.142.108`
  - `mongodb.faralpha.svc.cluster.local` -> `10.108.142.108`
  - `mongodb-0.mongodb-headless.faralpha.svc.cluster.local` -> `10.244.0.4`
  - Authenticated `flask_db` ping: `{'ok': 1.0}`.

### Test G: Resource Requests & Limits
- **Procedure**: Queried pod specs via `kubectl get pods -n faralpha -o custom-columns=...` and `kubectl top pods -n faralpha`.
- **Expected**: Both Flask and MongoDB containers specify `200m` CPU / `250M` memory requests and `500m` CPU / `500M` memory limits, and MongoDB stays within its `500M` memory limit.
- **Actual**: All pods show exact `200m`/`250M` requests and `500m`/`500M` limits. Observed resting usage: Flask `4m` CPU / `74Mi` memory; MongoDB `162m` CPU / `82Mi` memory (peaking around `364Mi` under load, never OOM-killed thanks to `--wiredTigerCacheSizeGB 0.25`).

### Test H: Horizontal Pod Autoscaling (HPA)
- **Procedure**: Ran `scripts/test-autoscaling.ps1` with `24` concurrent in-cluster threads sending `GET http://flask-service.faralpha.svc.cluster.local:5000/` for `180s`, then removed the load generator (`faralpha-loadgen`) and observed for `330s`.
- **Issues Encountered & Fix**: In an initial 120s load attempt (32 threads, 4 Gunicorn threads per pod, 5s `mongosh` probe timeout), `mongosh` startup under CPU contention caused a transient `mongodb-0` liveness probe timeout, making Flask `/readyz` flip `0/1` (`NotReady`) so HPA reported `<unknown>/70%` and skipped scaling. Increasing MongoDB probe timeouts to `15s` (with `--norc`) and configuring `flask-app` with `--workers 2 --threads 6` and `5s` probe timeouts resolved the issue cleanly with zero pod restarts.
- **Observed Timeline**:

| Elapsed Time | CPU Utilization (`flask-hpa`) | Current Replicas | Desired Replicas | Observation |
|---|---|---|---|---|
| 0s (Initial) | `1% / 70%` | 2 | 2 | Baseline idle state (`6w6hj`, `9kc85`). |
| ~30s–80s | `<unknown> / 70%` (pods `118m–223m`) | 2 | 2 | `faralpha-loadgen` active; new pods waiting on Metrics Server scrape window. |
| ~95s | `110% / 70%` (`217m`, `223m`) | 2 | 4 | HPA triggers `SuccessfulRescale: New size: 4`; `g9whj` & `x2lbq` created. |
| ~115s | `110% / 70%` | 4 | 4 | All 4 Flask replicas `1/1 Running` serving traffic. |
| ~150s–180s | `68% / 70%` -> `41% / 70%` | 4 | 4 | Load distributed across 4 pods (`79m–95m` each). |
| ~210s (Load stopped) | `2% / 70%` | 4 | 4 | `faralpha-loadgen` deleted; scale-down stabilization window begins. |
| ~450s (Cooldown) | `1% / 70%` | 3 | 3 | HPA scales down `4 -> 3` (`All metrics below target`). |
| ~515s (Cooldown) | `2% / 70%` | 2 | 2 | HPA scales down `3 -> 2` back to `minReplicas: 2`. |

### Test I: Controlled Rolling Update
- **Procedure**: Ran `kubectl rollout restart deployment/flask-app -n faralpha` and `kubectl rollout status deployment/flask-app -n faralpha`, then queried `GET /`.
- **Expected**: Replacement pods become `Ready` before old pods terminate; service remains available.
- **Actual**: Rollout completed cleanly and `GET /` returned HTTP `200`.
