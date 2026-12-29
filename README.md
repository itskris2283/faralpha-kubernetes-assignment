# FarAlpha Kubernetes Internship Assignment

A simple, production-styled Python Flask REST API backed by an authenticated MongoDB StatefulSet on Kubernetes (Minikube), featuring persistent storage, Kubernetes Secrets, DNS-based service discovery, resource requests/limits, and CPU-based Horizontal Pod Autoscaling.

---

## 1. Project Overview & Objectives

This repository implements Part 2 of the FarAlpha Kubernetes internship assignment:

- **Flask REST API** (`app.py`) exposing `/` and `/data` (`GET` and `POST`), plus `/healthz` and `/readyz` Kubernetes probe endpoints.
- **Docker Containerization** using a lightweight `python:3.12-slim` image running Gunicorn as a non-root user (`faralpha-flask:1.0.0`).
- **Authenticated MongoDB StatefulSet** (`mongo:7.0`) initialized with a root administrator and a least-privilege `flask_app` user (`readWrite` on `flask_db` only).
- **Persistent Storage** via explicit `PersistentVolume` (`1Gi`, `Retain`) and `PersistentVolumeClaim` (`1Gi`) mounted at `/data/db`.
- **Kubernetes Networking** isolating MongoDB behind an internal `ClusterIP` Service while exposing Flask via a `NodePort` Service (`30080`).
- **Resource Management & HPA** enforcing `200m`/`250M` requests and `500m`/`500M` limits on both workloads, and autoscaling Flask between `2` and `5` replicas at `70%` CPU utilization.

---

## 2. Architecture Diagram

See [docs/architecture.md](docs/architecture.md) for detailed failure-recovery flows and component responsibilities.

```mermaid
flowchart LR
    Client["Local Windows / Host Client"] -->|"minikube service --url / port-forward"| FlaskSvc["Service: flask-service (NodePort :30080 -> :5000)"]
    FlaskSvc --> FlaskPods["Deployment: flask-app (2 to 5 replicas)"]
    HPA["HPA: flask-hpa (CPU 70%)"] -->|"scales"| FlaskPods
    Metrics["Metrics Server"] -->|"CPU metrics"| HPA
    FlaskPods -->|"MONGODB_URI (Secret) + CoreDNS"| MongoSvc["Service: mongodb (ClusterIP :27017)"]
    MongoSvc --> MongoPod["StatefulSet: mongodb-0 (mongo:7.0, --auth)"]
    MongoPod -->|"/data/db"| PVC["PVC: mongodb-pvc (1Gi)"]
    PVC --> PV["PV: faralpha-mongodb-pv (1Gi, Retain)"]
```

---

## 3. Technology Stack & Dependency Versions

| Component | Version | Notes |
|---|---|---|
| Python | `3.12-slim` | Official lightweight Debian-based image |
| Flask | `3.1.0` | Updated from PDF's `2.0.2` for Python 3.12 compatibility |
| Werkzeug | `3.1.3` | Compatible with Flask `3.1.0` |
| PyMongo | `4.10.1` | Updated from `3.12.0` for MongoDB 7.0 & Python 3.12 support |
| Gunicorn | `23.0.0` | Lightweight WSGI server (`2` workers, `6` threads) |
| MongoDB | `mongo:7.0` | Explicitly versioned official image with SCRAM auth |
| Kubernetes / Minikube | `v1.37.0` | Local single-node Minikube cluster (Docker driver) |
| Dev/Test Tools | `pytest==8.3.4`, `requests==2.32.3` | Kept separate in `requirements-dev.txt` |

> **Dependency update note**: The assignment PDF lists `Flask==2.0.2`, `Werkzeug==2.0.3`, and `pymongo==3.12.0` as starter examples. Those versions target older Python/MongoDB releases and exhibit compatibility issues on Python 3.12. All original API routes and JSON contracts are preserved identically on the updated versions, verified by unit and integration tests.

---

## 4. Directory Structure

```text
faralpha_assignment/
|-- app.py                          # Single-file Flask REST API + /healthz + /readyz
|-- requirements.txt                # Minimal production dependencies
|-- requirements-dev.txt            # Test-only dependencies (pytest, requests)
|-- Dockerfile                      # Non-root python:3.12-slim Gunicorn image
|-- .dockerignore                   # Excludes git, secrets, docs, tests, k8s manifests
|-- .gitignore                      # Excludes real secrets, caches, venvs
|-- .env.example                    # Example environment variable template
|-- README.md                       # Complete deployment & interview guide
|-- k8s/
|   |-- namespace.yaml              # Dedicated 'faralpha' namespace
|   |-- secret.example.yaml         # Secret placeholder template (never commit real secrets)
|   |-- mongodb-init-configmap.yaml # JS init script creating least-privilege flask_app user
|   |-- mongodb-pv.yaml             # 1Gi hostPath PersistentVolume (Retain)
|   |-- mongodb-pvc.yaml            # 1Gi ReadWriteOnce PersistentVolumeClaim
|   |-- mongodb-service.yaml        # Governing headless Service + internal ClusterIP Service
|   |-- mongodb-statefulset.yaml    # Authenticated MongoDB 7.0 StatefulSet
|   |-- flask-deployment.yaml       # Stateless Flask Deployment (replicas: 2)
|   |-- flask-service.yaml          # NodePort Service (port 5000, nodePort 30080)
|   |-- flask-hpa.yaml              # autoscaling/v2 HPA (min 2, max 5, CPU 70%)
|-- scripts/
|   |-- deploy.ps1                  # Idempotent build, Secret generation & k8s deploy
|   |-- smoke-test.ps1              # Automated API endpoint verification
|   |-- test-persistence.ps1        # StatefulSet pod deletion persistence test
|   |-- test-autoscaling.ps1        # Bounded in-cluster HTTP load & HPA observer
|   |-- cleanup.ps1                 # Safe workload removal preserving PV/PVC by default
|-- tests/
|   |-- test_app.py                 # 13 pytest unit tests with mocked DB boundary
|-- docs/
|   |-- architecture.md             # Detailed architecture & failure recovery flows
|   |-- testing-results.md          # Complete test matrix and HPA observations
|   |-- evidence/                   # Genuine captured command outputs
|-- .github/workflows/ci.yml        # Optional GitHub Actions unit test + YAML + build CI
```

---

## 5. Prerequisites & Virtual Environment

Install the following on your machine before starting:

- **Docker Desktop** (or Docker Engine on Linux/macOS)
- **Minikube** and **kubectl** (or `minikube kubectl --`)
- **Python 3.10+** (for local runs or unit tests; Docker can also run everything without local Python)

### Why Use a Virtual Environment? (Part 1 Concept)

A Python virtual environment (`python -m venv venv`) isolates a project's package versions from the system Python and from other projects. This prevents version conflicts (e.g., one project needing Flask 2.x and another needing Flask 3.x), keeps `requirements.txt` reproducible, and avoids requiring administrator permissions to install packages.

---

## 6. Local Setup (Part 1 Quick Reference)

1. Create and activate a virtual environment:
   ```powershell
   # Windows PowerShell
   python -m venv venv
   .\venv\Scripts\Activate.ps1
   pip install -r requirements.txt
   ```
   ```bash
   # Linux / macOS
   python3 -m venv venv
   source venv/bin/activate
   pip install -r requirements.txt
   ```
2. Start a temporary local MongoDB container and run Flask:
   ```powershell
   docker run -d -p 27017:27017 --name local-mongo mongo:7.0
   $env:MONGODB_URI = "mongodb://localhost:27017/"
   python app.py
   ```
3. Run unit tests locally (or inside the built Docker image without creating a local venv):
   ```powershell
   pip install -r requirements-dev.txt
   pytest -v tests/
   ```

---

## 7. Docker Build, Tagging & Registry Push

Build the versioned application image locally (never use `:latest` in Kubernetes manifests):

```powershell
docker build -t faralpha-flask:1.0.0 .
```

To push to Docker Hub or GitHub Container Registry (`ghcr.io`), tag with your registry namespace and push after authenticating:

```powershell
# Docker Hub example
docker tag faralpha-flask:1.0.0 <DOCKERHUB_USERNAME>/faralpha-flask:1.0.0
docker login
docker push <DOCKERHUB_USERNAME>/faralpha-flask:1.0.0

# GHCR example
docker tag faralpha-flask:1.0.0 ghcr.io/<GITHUB_USERNAME>/faralpha-flask:1.0.0
docker push ghcr.io/<GITHUB_USERNAME>/faralpha-flask:1.0.0
```

For local Minikube development, pushing to a remote registry is not required—load the local image directly into Minikube:

```powershell
minikube image load faralpha-flask:1.0.0
```

---

## 8. Kubernetes Deployment on Minikube (Part 2)

### Automated Deployment (Recommended on Windows)

Run the idempotent PowerShell script from the repository root:

```powershell
powershell -ExecutionPolicy Bypass -File .\scripts\deploy.ps1
```

> **Note for custom Windows storage setups**: If your `MINIKUBE_HOME` or binaries are in non-default directories (e.g., `D:\Kubernetes\data` and `D:\Kubernetes\bin`), ensure they are set in your environment. `scripts/deploy.ps1` automatically checks those paths if present, while remaining portable for standard installations.

### Manual Step-by-Step Deployment

1. **Verify Minikube and Metrics Server**:
   ```powershell
   minikube status
   minikube addons enable metrics-server
   minikube kubectl -- get pods -n kube-system
   ```
2. **Load the Flask image into Minikube**:
   ```powershell
   minikube image load faralpha-flask:1.0.0
   ```
3. **Create the `faralpha` namespace**:
   ```powershell
   minikube kubectl -- apply -f k8s/namespace.yaml
   ```
4. **Create the Kubernetes Secret (`mongodb-secret`) without committing credentials**:
   ```powershell
   # Generate random passwords and create Secret directly in the cluster
   $rootPass = -join ((48..57)+(65..90)+(97..122) | Get-Random -Count 24 | ForEach-Object {[char]$_})
   $appPass  = -join ((48..57)+(65..90)+(97..122) | Get-Random -Count 24 | ForEach-Object {[char]$_})
   $uri = "mongodb://flask_app:${appPass}@mongodb.faralpha.svc.cluster.local:27017/flask_db?authSource=flask_db"

   minikube kubectl -- create secret generic mongodb-secret -n faralpha `
     --from-literal="MONGO_INITDB_ROOT_USERNAME=mongoadmin" `
     --from-literal="MONGO_INITDB_ROOT_PASSWORD=$rootPass" `
     --from-literal="MONGO_APP_USERNAME=flask_app" `
     --from-literal="MONGO_APP_PASSWORD=$appPass" `
     --from-literal="MONGODB_URI=$uri"
   ```
   > **Security Note**: Kubernetes Secrets are **base64-encoded, not encrypted** by default. In production, enable etcd `EncryptionConfiguration` at rest and/or integrate an external secret manager (Vault, Cloud KMS, or External Secrets Operator).

5. **Deploy MongoDB storage, config, services, and StatefulSet**:
   ```powershell
   minikube kubectl -- apply -f k8s/mongodb-init-configmap.yaml
   minikube kubectl -- apply -f k8s/mongodb-pv.yaml
   minikube kubectl -- apply -f k8s/mongodb-pvc.yaml
   minikube kubectl -- apply -f k8s/mongodb-service.yaml
   minikube kubectl -- apply -f k8s/mongodb-statefulset.yaml
   minikube kubectl -- rollout status statefulset/mongodb -n faralpha --timeout=180s
   ```
6. **Deploy Flask Deployment, NodePort Service, and HPA**:
   ```powershell
   minikube kubectl -- apply -f k8s/flask-deployment.yaml
   minikube kubectl -- apply -f k8s/flask-service.yaml
   minikube kubectl -- apply -f k8s/flask-hpa.yaml
   minikube kubectl -- rollout status deployment/flask-app -n faralpha --timeout=180s
   ```

---

## 9. Accessing the API & Example Requests

Because Minikube uses the Docker driver on Windows, the Minikube node IP (`192.168.49.2`) is not directly routable from Windows. Use one of these two methods (keep the terminal open while testing):

- **Method 1 — Minikube service tunnel (recommended)**:
  ```powershell
  minikube service flask-service -n faralpha --url
  ```
- **Method 2 — `kubectl port-forward` fallback**:
  ```powershell
  minikube kubectl -- port-forward -n faralpha svc/flask-service 5000:5000
  ```

### Example Requests (using the URL printed above, e.g., `http://127.0.0.1:5000`)

```powershell
# 1. GET /
curl.exe http://127.0.0.1:5000/
# Expected (200 OK):
# Welcome to the Flask app! The current time is: 2026-12-29 15:11:35.366457

# 2. POST /data
curl.exe -X POST -H "Content-Type: application/json" -d '{\"sampleKey\":\"sampleValue\"}' http://127.0.0.1:5000/data
# Expected (201 Created):
# {"status":"Data inserted"}

# 3. GET /data
curl.exe http://127.0.0.1:5000/data
# Expected (200 OK, _id excluded):
# [{"sampleKey":"sampleValue"}]
```

---

## 10. Key Kubernetes Concepts Explained

### MongoDB Authentication & Persistence Behavior
- The `mongo:7.0` container starts with `--auth` and `--wiredTigerCacheSizeGB 0.25`.
- On **initial boot when `/data/db` is empty**, `docker-entrypoint.sh` creates the root admin user in the `admin` database (`authSource=admin`) and runs `k8s/mongodb-init-configmap.yaml` (`init-mongo.js`), which creates `flask_app` with `readWrite` privileges scoped exclusively to `flask_db` (`authSource=flask_db`).
- Because `/data/db` is backed by `mongodb-pvc` -> `faralpha-mongodb-pv` (`hostPath: /data/faralpha-mongodb`, `Retain` reclaim policy), deleting and recreating `mongodb-0` preserves all documents and users. On subsequent restarts with non-empty `/data/db`, initialization scripts are skipped—so re-running `deploy.ps1` preserves `mongodb-secret` instead of overwriting passwords.

### Kubernetes DNS Resolution (CoreDNS)
- **CoreDNS** (`kube-system`) watches Kubernetes Services and automatically creates DNS `A`/`SRV` records.
- Because Services provide stable ClusterIPs and DNS names, Flask never hardcodes ephemeral pod IPs (which change whenever pods restart).
- Inside the `faralpha` namespace, CoreDNS resolves:
  - `mongodb` -> short name (same namespace) -> ClusterIP `10.108.142.108`
  - `mongodb.faralpha` -> namespace-qualified name -> `10.108.142.108`
  - `mongodb.faralpha.svc.cluster.local` -> FQDN used in `MONGODB_URI` -> `10.108.142.108`
  - `mongodb-0.mongodb-headless.faralpha.svc.cluster.local` -> StatefulSet pod identity via headless service -> Pod IP `10.244.0.4`

### Resource Requests & Limits
Both `flask-app` and `mongodb` define:
```yaml
resources:
  requests:
    cpu: "200m"
    memory: "250M"
  limits:
    cpu: "500m"
    memory: "500M"
```
- **`200m` / `500m`**: Millicores (`0.2` and `0.5` CPU cores). Exceeding the CPU limit causes Linux CFS **CPU throttling** (not termination).
- **`250M` / `500M`**: Decimal megabytes ($1\text{ M} = 10^6$ bytes, vs binary mebibytes `Mi` where $1\text{ Mi} = 2^{20}$ bytes). Exceeding the memory limit causes the container to be **OOMKilled** (exit code `137`), which is why MongoDB's WiredTiger cache is explicitly capped at `0.25` GB.
- **Scheduling & HPA**: Requests reserve capacity during `kube-scheduler` placement and serve as the denominator for CPU-based HPA percentages.

### Horizontal Pod Autoscaler (HPA) Calculation
- `k8s/flask-hpa.yaml` (`autoscaling/v2`) targets `Deployment/flask-app` with `minReplicas: 2`, `maxReplicas: 5`, and `averageUtilization: 70%`.
- Because `requests.cpu` is `200m`, `70%` corresponds to `140m` average CPU per pod.
- Kubernetes computes:
  $$\text{desiredReplicas} = \left\lceil \text{currentReplicas} \times \frac{\text{currentAverageCPU}}{\text{targetCPU}} \right\rceil$$
  For example, during our load test when 2 pods averaged `~220m` (`110%` of `200m`), HPA computed $\lceil 2 \times 110 / 70 \rceil = \lceil 3.14 \rceil = 4$ replicas, scaling `2 -> 4`. When load stopped (`1–2%`), HPA scaled `4 -> 3 -> 2` after the default 5-minute stabilization window.

---

## 11. Design Choices & Alternatives

| Decision | Why Chosen | Alternative Considered & Why Not Chosen |
|---|---|---|
| **Flask Deployment** | Flask is stateless; replicas are interchangeable and horizontally scalable. | StatefulSet: adds unnecessary ordered startup and per-pod identity overhead. |
| **MongoDB StatefulSet** | Provides stable pod identity (`mongodb-0`), ordered lifecycle, and persistent volume binding. | Deployment: does not guarantee stable pod identity/storage semantics for databases. |
| **MongoDB ClusterIP + Headless** | Keeps database internal-only (`mongodb.faralpha.svc.cluster.local`) while giving StatefulSet a governing DNS domain. | NodePort / LoadBalancer: unnecessarily exposes database ports outside the cluster. |
| **Flask NodePort (`30080`)** | Simple, zero-dependency local exposure supported natively by Minikube. | LoadBalancer / Ingress: requires external cloud LB or Ingress controller setup unnecessary here. |
| **Kubernetes Secret** | Separates credentials from Docker image and YAML manifests. | Hardcoded env vars in Deployment: leaks credentials into Git history. |
| **PV + PVC (`hostPath`, `Retain`)** | Preserves `/data/db` across MongoDB pod deletion/recreation on single-node Minikube. | `emptyDir`: wipes data when the pod restarts. Distributed CSI (e.g., Rook/EBS): overkill for single-node local exercise. |
| **CPU-based HPA (`autoscaling/v2`)** | Automatically responds to real CPU load via Metrics Server. | Manual `kubectl scale`: does not adapt dynamically to traffic spikes. |
| **Explicit Image Tags (`1.0.0`, `7.0`)** | Ensures deterministic, reproducible deployments. | `:latest`: unpredictable across rebuilds/pulls and breaks `IfNotPresent` workflows. |

---

## 12. Testing Methodology & Results Summary

Full test tables, procedures, and captured outputs are documented in [docs/testing-results.md](docs/testing-results.md) and `docs/evidence/`.

- **Unit Tests**: `13/13` passed via `pytest` (mocked DB boundary).
- **API Smoke & Negative Tests**: `GET /` (200), `/healthz` & `/readyz` (200), `POST /data` (201), `GET /data` (200, `_id` excluded), invalid JSON & non-object JSON rejected (400).
- **Authentication & Least Privilege**: Unauthenticated reads and invalid credentials rejected; `flask_app` limited to `readWrite` on `flask_db` (`other_db` and `admin.usersInfo` rejected with code `13`).
- **Persistence**: `persist-5c4a8755` and prior test records survived `kubectl delete pod mongodb-0 -n faralpha`.
- **Self-Healing & Rolling Update**: Deleting a Flask pod triggered automatic replacement (`2/2 Ready`); `kubectl rollout restart` replaced pods without service failure.
- **DNS Resolution**: Resolved `mongodb`, `mongodb.faralpha`, `mongodb.faralpha.svc.cluster.local` (`10.108.142.108`), and `mongodb-0.mongodb-headless.faralpha.svc.cluster.local` (`10.244.0.4`).
- **Autoscaling (HPA)**: Under bounded in-cluster HTTP load (`24` threads for `180s`), CPU reached `110% / 70%` and HPA scaled `2 -> 4` replicas; after load stopped, HPA scaled back down `4 -> 3 -> 2` following the cooldown stabilization window.

---

## 13. Troubleshooting & Known Limitations

### Troubleshooting Tips
- **`ImagePullBackOff` on `faralpha-flask:1.0.0`**: Ensure `minikube image load faralpha-flask:1.0.0` was run and `imagePullPolicy: IfNotPresent` is set.
- **`cpu: <unknown>/70%` in HPA**: Metrics Server needs ~30–60s after pod creation to collect samples, and ignores pods that are `NotReady` (`0/1`). Check `kubectl top pods -n faralpha` and `kubectl describe hpa flask-hpa -n faralpha`.
- **MongoDB authentication failure after re-deploying**: MongoDB only runs `/docker-entrypoint-initdb.d/init-mongo.js` when `/data/db` is empty. Keep existing `mongodb-secret` credentials (as `scripts/deploy.ps1` does) or reset `/data/faralpha-mongodb` only if performing a clean wipe.

### Known Limitations
1. Single-replica MongoDB StatefulSet (`replicas: 1`) is **not** a highly available replica set; brief downtime occurs while `mongodb-0` restarts.
2. `hostPath` storage is local to the Minikube node and does not survive complete cluster deletion (`minikube delete`) or multi-node pod rescheduling.
3. Local GitHub Actions workflow (`.github/workflows/ci.yml`) is included as an optional CI template and was not executed on GitHub's hosted runners during this local evaluation.

---

## 14. Safe Cleanup

Remove assignment workloads while preserving MongoDB persistent data and secrets by default:

```powershell
powershell -ExecutionPolicy Bypass -File .\scripts\cleanup.ps1
```

To also remove `mongodb-pvc`, `mongodb-secret`, `faralpha-mongodb-pv`, and the `faralpha` namespace (requires typing `DELETE` to confirm):

```powershell
powershell -ExecutionPolicy Bypass -File .\scripts\cleanup.ps1 -DeletePersistentData
```
