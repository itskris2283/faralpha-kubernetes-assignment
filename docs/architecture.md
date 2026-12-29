# System Architecture

This document describes the Kubernetes architecture of the FarAlpha Flask + MongoDB assignment deployed in the `faralpha` namespace on Minikube.

## Architecture Diagram

```mermaid
flowchart TB
    User["Local Windows User / Client"]
    NodePort["Service: flask-service (NodePort :30080 -> :5000)"]
    HPA["HorizontalPodAutoscaler: flask-hpa (CPU 70%, 2-5 replicas)"]
    Metrics["Metrics Server (kube-system)"]
    CoreDNS["CoreDNS (kube-system)"]

    subgraph NS["Namespace: faralpha"]
        Deploy["Deployment: flask-app"]
        Pod1["Pod: flask-app-1 (:5000)"]
        Pod2["Pod: flask-app-2 (:5000)"]
        PodN["Pod: flask-app-N (HPA scaled)"]
        Secret["Secret: mongodb-secret"]

        MongoSvc["Service: mongodb (ClusterIP :27017)"]
        MongoHeadless["Service: mongodb-headless (ClusterIP None)"]
        STS["StatefulSet: mongodb (replicas: 1)"]
        MongoPod["Pod: mongodb-0 (:27017)"]
        ConfigMap["ConfigMap: mongodb-init-script"]
        PVC["PersistentVolumeClaim: mongodb-pvc (1Gi, RWO)"]
    end

    PV["PersistentVolume: faralpha-mongodb-pv (1Gi, Retain, hostPath)"]

    User -->|"minikube service --url / port-forward"| NodePort
    NodePort --> Pod1
    NodePort --> Pod2
    NodePort -.-> PodN

    Deploy --> Pod1
    Deploy --> Pod2
    Deploy -.-> PodN

    HPA -->|"scales replicas"| Deploy
    Metrics -->|"CPU metrics"| HPA
    Pod1 -.->|"DNS lookup: mongodb.faralpha.svc.cluster.local"| CoreDNS
    Pod1 -->|"MONGODB_URI (Secret)"| MongoSvc
    Pod2 -->|"MONGODB_URI (Secret)"| MongoSvc
    Secret -.->|"env: secretKeyRef"| Pod1
    Secret -.->|"env: secretKeyRef"| Pod2
    Secret -.->|"root & app credentials"| MongoPod

    MongoSvc --> MongoPod
    MongoHeadless -.->|"Stable DNS identity"| MongoPod
    STS --> MongoPod
    ConfigMap -.->|"init-mongo.js on empty /data/db"| MongoPod
    MongoPod -->|"mounts /data/db"| PVC
    PVC -->|"binds"| PV
```

## Component Responsibilities

- **`flask-app` Deployment (`k8s/flask-deployment.yaml`)**: Manages stateless Gunicorn/Flask replicas (minimum 2, maximum 5 under HPA). Injects `MONGODB_URI` from `mongodb-secret`, defines `200m`/`250M` requests and `500m`/`500M` limits, and configures `/healthz` (liveness) and `/readyz` (readiness) probes.
- **`flask-service` Service (`k8s/flask-service.yaml`)**: `NodePort` Service (port `5000`, targetPort `5000`, nodePort `30080`) that load-balances requests across ready `flask-app` pods and allows access from the local Windows host via `minikube service flask-service -n faralpha --url` or `port-forward`.
- **`flask-hpa` HPA (`k8s/flask-hpa.yaml`)**: `autoscaling/v2` HorizontalPodAutoscaler monitoring `flask-app` CPU utilization via Metrics Server and scaling between `2` and `5` replicas around a `70%` target average CPU utilization (relative to the `200m` CPU request, i.e., `~140m`).
- **`mongodb` StatefulSet (`k8s/mongodb-statefulset.yaml`)**: Runs `mongo:7.0` with `--auth` enabled and `--wiredTigerCacheSizeGB 0.25` (to remain safely inside the `500M` memory limit). Uses `mongosh` readiness and liveness probes authenticating against `flask_db`.
- **`mongodb` & `mongodb-headless` Services (`k8s/mongodb-service.yaml`)**:
  - `mongodb` (`ClusterIP`) provides an internal-only virtual IP and stable DNS name (`mongodb.faralpha.svc.cluster.local:27017`) for Flask.
  - `mongodb-headless` (`clusterIP: None`) serves as the StatefulSet's governing service, providing predictable pod DNS (`mongodb-0.mongodb-headless.faralpha.svc.cluster.local`).
- **`mongodb-init-script` ConfigMap (`k8s/mongodb-init-configmap.yaml`)**: Mounted at `/docker-entrypoint-initdb.d`. On first initialization of an empty `/data/db`, creates the `flask_app` user with `readWrite` permissions scoped exclusively to `flask_db`.
- **`mongodb-secret` Secret**: Stores `MONGO_INITDB_ROOT_USERNAME`, `MONGO_INITDB_ROOT_PASSWORD`, `MONGO_APP_USERNAME`, `MONGO_APP_PASSWORD`, and `MONGODB_URI`. Generated dynamically by `scripts/deploy.ps1` and never committed to Git.
- **`faralpha-mongodb-pv` & `mongodb-pvc`**: Explicit `1Gi` `ReadWriteOnce` PersistentVolume (`Retain` reclaim policy, `hostPath: /data/faralpha-mongodb` on the Minikube node) bound to `mongodb-pvc` in `faralpha` and mounted at `/data/db`.

## Request Flow & Service Discovery

1. A client sends an HTTP request (`GET /`, `POST /data`, or `GET /data`) through `flask-service`.
2. `kube-proxy` routes the connection to one of the ready `flask-app` pods.
3. On `/data` or `/readyz`, Flask uses its reusable `MongoClient` configured with `MONGODB_URI` pointing to `mongodb.faralpha.svc.cluster.local:27017`.
4. CoreDNS resolves `mongodb.faralpha.svc.cluster.local` to the `mongodb` ClusterIP, which forwards traffic to `mongodb-0:27017`.
5. MongoDB authenticates the `flask_app` user against `authSource=flask_db` using SCRAM before executing reads or inserts on `flask_db.data`.

## Failure Recovery & Scaling Behavior

- **Flask pod crash or deletion**: The ReplicaSet controller immediately schedules a replacement pod. While the new pod starts, `/readyz` keeps it out of `flask-service` endpoints until it can connect to MongoDB; existing healthy replicas continue serving requests.
- **MongoDB pod deletion**: The StatefulSet controller recreates `mongodb-0` and re-attaches `mongodb-pvc` (which remains bound to `faralpha-mongodb-pv`). Existing `/data/db` data and users are preserved, and `/docker-entrypoint-initdb.d` initialization scripts are skipped because `/data/db` is non-empty.
- **CPU utilization increase / decrease**: When average CPU across `flask-app` pods exceeds `70%` of the `200m` request (`~140m`), HPA calculates `desiredReplicas = ceil(currentReplicas * currentCPU / targetCPU)` and scales up (capped at `5`). After load stops, Kubernetes waits for the stabilization window (default 5 minutes for scale-down) before scaling back to `2` replicas.
- **Invalid DB credentials or temporary DB outage**: `app.py` catches `PyMongoError`, logs only the exception class name (never credentials), returns HTTP `503` on `/data` and `/readyz`, and marks failing Flask pods `NotReady` until database connectivity recovers.

## Security Boundaries & Limitations

- MongoDB is never exposed outside the cluster (ClusterIP only).
- Flask runs as a non-root user (`appuser`) inside a minimal `python:3.12-slim` image with no debug mode and no hardcoded secrets.
- Flask authenticates as `flask_app` (`readWrite` on `flask_db` only), not as the `admin` root user.
- **Important Limitations**:
  - A single-replica MongoDB StatefulSet (`replicas: 1`) is **not** a highly available replica set; database downtime occurs briefly during `mongodb-0` restarts.
  - `hostPath` storage is tied to the single Minikube node and is suitable only for local learning/testing, not multi-node production clusters.
  - Kubernetes Secrets are base64-encoded rather than encrypted by default unless `EncryptionConfiguration` or an external secret store is configured.
