# Guestbook + Prometheus + Grafana (Pulumi)

This project extends the [Pulumi Kubernetes Guestbook](https://github.com/pulumi/examples/tree/master/kubernetes-ts-guestbook) with Prometheus (metrics collection) and Grafana (visualization).

Everything is deployed with **Pulumi TypeScript**. I use Pulumi's Helm provider to install the [`kube-prometheus-stack`](https://github.com/prometheus-community/helm-charts/tree/main/charts/kube-prometheus-stack) chart — a local Helm CLI is not required.

**Short guide (run + teardown only):** [QUICKSTART.md](QUICKSTART.md)

---

## Quick start

### One command (clean start)

After clone, from the repository root:

```bash
chmod +x start.sh scripts/*.sh   # once, or: bash scripts/setup-permissions.sh
./start.sh
```

Or without chmod:

```bash
bash start.sh
bash start.sh --help    # list all flags
```

`start.sh` → `scripts/up.sh --yes`, which automatically:

1. runs prerequisite check (`--skip-check` to disable)
2. starts **minikube** if no Kubernetes cluster is reachable (`--no-start-minikube` to disable)
3. `npm install` → `build` → `pulumi up` → wait for pods → port-forward

Common flags:

| Flag | Effect |
| --- | --- |
| `./start.sh --verify` | After deploy, query Prometheus via PromQL (see below) |
| `./start.sh --skip-check` | Skip prerequisite check |
| `./start.sh --no-start-minikube` | If kubectl has no cluster — fail instead of running `minikube start` (ignored when a cluster is already reachable) |
| `./start.sh --port-forward-only` | Access only (stack already deployed) |
| `./start.sh --background` | Port-forward in background |

#### What `./start.sh --verify` does

After `pulumi up` and before port-forward to Guestbook/Grafana, runs `scripts/verify.sh`:

1. Finds the Prometheus service in namespace `monitoring`
2. Opens a temporary port-forward to Prometheus on `localhost:9090`
3. Waits for the Prometheus API, then retries PromQL `kube_pod_info{namespace="guestbook"}` for up to **3 minutes** (scrape lag after deploy is normal)
4. Passes if at least one time series is returned (expected: 5 pods)

This confirms that Prometheus collects Guestbook workload metrics — not HTTP request rates from the app itself.

Same check manually (while the stack is running):

```bash
./scripts/verify.sh
```

#### When `--no-start-minikube` matters

`./start.sh` calls `kubectl cluster-info` first:

- **Cluster already works** (corporate k8s, EKS, kind, running minikube) → uses it, **minikube is never started**
- **Cluster unreachable** + minikube installed → auto-starts minikube (default)
- **Cluster unreachable** + `--no-start-minikube` → exits with an error (for CI or when you must not touch minikube)

Optional: run the read-only check alone first:

```bash
bash scripts/check-prerequisites.sh
```

Open in browser:

- Guestbook: <http://localhost:8080>
- Grafana: <http://localhost:3000> (`admin` / `admin123`)
- Dashboard: **Guestbook Kubernetes Overview**

### Other commands

| Command | When to use |
| --- | --- |
| `./start.sh --help` | List all entry-point flags |
| `./scripts/check-prerequisites.sh` | Read-only check (no minikube start) |
| `./start.sh --verify` | Deploy + PromQL check (`kube_pod_info{namespace="guestbook"}`) |
| `./start.sh --port-forward-only` | Stack already deployed, need access only |
| `./start.sh --skip-check` | Deploy without prerequisite check |
| `./start.sh --no-start-minikube` | Fail if cluster down (only when kubectl has no cluster) |
| `./scripts/clean.sh` | Full cleanup before a fresh run |
| `./scripts/port-forward.sh --stop` | Stop background port-forward |
| `./scripts/send-guestbook-messages.sh` | Post test messages while port-forward is running |

**Note:** On minikube Docker driver, use port-forward (not `localhost:32000`).

### Send test messages to Guestbook

While `./start.sh` or `./scripts/port-forward.sh` is running, open a **second terminal** and run:

```bash
./scripts/send-guestbook-messages.sh
```

Default behaviour: every **5 seconds** for **60 seconds**, posts:

```text
I'm testing this guestbook 1
I'm testing this guestbook 2
I'm testing this guestbook 3
...
```

Messages appear on <http://localhost:8080> after a **browser refresh** (the UI does not auto-reload).

The script reads the current list from **redis-leader** (not the HTTP GET path, which reads redis-replica) so it will not wipe existing messages when replication is catching up.

**Note:** Guestbook UI reads from redis-replica. Master and replica must both run **Redis 6.x** (`redis:6.0-alpine` + `pulumi/guestbook-redis-replica`). Redis 7 on the master breaks replication and the GUI stays empty.

Options:

```bash
./scripts/send-guestbook-messages.sh --duration 120 --interval 3
./scripts/send-guestbook-messages.sh --url http://127.0.0.1:8080
GUESTBOOK_URL=http://localhost:8080 ./scripts/send-guestbook-messages.sh --duration 30
```

| Option | Default | Description |
| --- | --- | --- |
| `--duration` | `60` | Total run time in seconds |
| `--interval` | `5` | Seconds between messages |
| `--url` | `http://localhost:8080` | Guestbook base URL |

Useful to generate light traffic while checking CPU/memory panels in Grafana during a demo.

### Manual port-forward

1. Start port-forwarding in a dedicated terminal:

```bash
./scripts/port-forward.sh
```

1. Open the applications:

| Application | URL | Credentials |
| --- | --- | --- |
| Guestbook | <http://localhost:8080> | — |
| Grafana | <http://localhost:3000> | `admin` / `admin123` |

1. Open the monitoring dashboard in Grafana:
   - Navigate to **Dashboards**
   - Select **Guestbook Kubernetes Overview**

**Note:** On minikube with the Docker driver, NodePort URLs such as `http://localhost:32000` are typically not reachable from the host. Port-forwarding is the supported local access method.

---

## What gets deployed

Two namespaces:

- **`guestbook`** — Redis (master + replica) and PHP frontend (3 replicas)
- **`monitoring`** — Prometheus, Grafana, Alertmanager, kube-state-metrics, node-exporter

```text
Guestbook pods  →  kube-state-metrics / cAdvisor  →  Prometheus  →  Grafana
```

### Monitoring approach

The stock Guestbook images do not expose a Prometheus `/metrics` endpoint, so I did not add ServiceMonitors or scrape annotations that would imply HTTP metrics exist.

Instead, I monitor workload health through standard Kubernetes metrics:

- CPU and memory per pod (cAdvisor via kubelet)
- Restarts, readiness, and replica counts (kube-state-metrics)

This satisfies the assignment requirement for *"simple metrics, such as resource usage"*. HTTP request rates would require additional instrumentation (sidecar exporter, OpenTelemetry, or changes to the application code).

---

## Requirements checklist

| Requirement | Implementation |
| --- | --- |
| Prometheus + Grafana via Pulumi | `monitoring.ts` |
| Guestbook monitoring | kube-state-metrics + cAdvisor queries on `guestbook` namespace |
| Grafana exposed (NodePort) | port `32000` (+ port-forward for minikube) |
| Pulumi outputs (URL, credentials) | `pulumi stack output grafanaAccessUrl` etc. |
| Grafana dashboard (stretch goal) | **Guestbook Kubernetes Overview** |

---

## Prerequisites

1. Install the following tools:
   - Node.js (LTS) and npm
   - [Pulumi CLI](https://www.pulumi.com/docs/install/)
   - kubectl
   - Kubernetes access via existing cluster **or** [minikube](https://minikube.sigs.k8s.io/) (auto-started by `./start.sh` when needed)
2. Helm CLI is not required — Pulumi installs the chart.

Optional but recommended: **python3** and **curl** (used by `clean.sh`, `verify.sh`, `check-prerequisites.sh`, and `send-guestbook-messages.sh`).

### How to check prerequisites

Run the preflight script from the project root (read-only — does not deploy or start minikube):

```bash
bash scripts/check-prerequisites.sh
```

It prints `[OK]`, `[WARN]`, `[FAIL]` for each item and a final **VERDICT**:

| Verdict | Meaning |
| --- | --- |
| `READY` | Safe to run `./start.sh` |
| `READY WITH WARNINGS` | Can proceed; review warnings (e.g. leftover namespaces) |
| `NOT READY` | Fix blockers first (missing tools, no cluster) |

What it checks:

- **Tools:** Node.js, npm, Pulumi, kubectl, python3, curl (+ minikube if present)
- **Project files:** `Pulumi.yaml`, `package.json`, `start.sh`, scripts
- **Permissions:** executable bits on shell scripts
- **Cluster:** `kubectl cluster-info`, Ready nodes
- **State:** existing Pulumi stack, namespaces `guestbook`/`monitoring`, ports 8080/3000

The same check runs automatically when you invoke `./start.sh` (skip with `./start.sh --skip-check`).

**This is not an automated test suite** — there are no unit tests or CI test jobs in this repo. Validation is:

| When | What | Command |
| --- | --- | --- |
| Before deploy | Preflight / prerequisites | `bash scripts/check-prerequisites.sh` |
| After deploy | PromQL metrics smoke test | `./start.sh --verify` or `./scripts/verify.sh` |
| Manual | Prometheus UI, Grafana dashboard | See [Verify metrics collection](#verify-metrics-collection) |

### Script permissions

After `git clone` or extracting a zip archive, shell scripts are not executable by default. Run once from the project root:

```bash
chmod +x start.sh scripts/*.sh
```

Or:

```bash
bash scripts/setup-permissions.sh
```

Or run via bash without chmod:

```bash
bash start.sh
```

`./start.sh` sets executable bits on `start.sh` and `scripts/*.sh` automatically when invoked (via `scripts/up.sh`).

All scripts automatically configure the environment for the project directory they belong to:

- resolve `PROJECT_ROOT` from script location (works from any cwd)
- add `~/.pulumi/bin` to `PATH` if present
- load `nvm` if `node` is not in `PATH`
- set `PULUMI_CONFIG_PASSPHRASE=""` when empty (Enter at stack init)

No manual `export` commands are required before running scripts.

### minikube setup

`./start.sh` starts minikube automatically when kubectl cannot reach a cluster and minikube is installed.

Recommended resources (also used by auto-start):

```bash
minikube start --driver=docker --cpus=4 --memory=8192 --kubernetes-version=v1.31.6
kubectl get nodes
```

1. Confirm the node status is **Ready**.

Override auto-start defaults via environment variables:

```bash
export MINIKUBE_CPUS=4
export MINIKUBE_MEMORY_MB=8192
export MINIKUBE_DRIVER=docker
export MINIKUBE_K8S_VERSION=v1.31.6
./start.sh
```

### minikube recreation

If the cluster must be recreated:

```bash
minikube delete --all --purge
minikube start --driver=docker --cpus=4 --memory=8192
```

---

## Clean start from zero

1. Optional — read-only check (does not start minikube):

```bash
cd guestbook-monitoring-pulumi
bash scripts/check-prerequisites.sh
```

1. Set permissions, clean, and deploy (auto-starts minikube only if kubectl has no cluster):

```bash
chmod +x start.sh scripts/*.sh
./scripts/clean.sh
./start.sh
```

If `pulumi destroy` fails, run `./scripts/clean.sh` again or check cluster connectivity.

1. Verify metrics (optional):

```bash
./start.sh --verify          # during deploy
# or in another terminal after deploy:
./scripts/verify.sh
```

1. Tear down when finished:

```bash
./scripts/port-forward.sh --stop
./scripts/clean.sh
```

---

## Deployment

1. Clone the repository and enter the project directory:

```bash
git clone <repo-url>
cd guestbook-monitoring-pulumi
```

1. Install dependencies and compile TypeScript:

```bash
npm install
npm run build
```

1. Initialize Pulumi (optional: local state without Pulumi Cloud):

```bash
pulumi login --local
pulumi stack init dev
```

1. Deploy the stack:

```bash
pulumi up
```

The first deployment takes approximately **10–20 minutes** (Prometheus Operator, CRDs, Helm chart).

### npm scripts

```bash
npm run build     # compile TypeScript
npm run preview   # pulumi preview
npm run up        # pulumi up
npm run destroy   # pulumi destroy
```

### Post-deploy verification

1. Check Guestbook pods:

```bash
kubectl get pods -n guestbook
```

Expected: 5 pods in **Running** state (3× frontend, redis-master pod, redis-replica pod). Redis Service for writes: `redis-leader`.

1. Check monitoring pods:

```bash
kubectl get pods -n monitoring
```

Expected: Prometheus, Grafana, Alertmanager, kube-state-metrics, and node-exporter pods running.

---

## Access Guestbook

### Option A — port-forward script (Guestbook + Grafana)

1. Run the helper script in a dedicated terminal:

```bash
./scripts/port-forward.sh
```

1. Open <http://localhost:8080>

### Option B — manual port-forward

1. Forward the frontend service:

```bash
kubectl port-forward -n guestbook svc/frontend 8080:80
```

1. Open <http://localhost:8080>

**Note:** The port-forward process must remain running. Closing the terminal stops access.

---

## Access Grafana

### Credentials

Demo credentials (not for production use):

```text
admin / admin123
```

### Retrieve connection details from Pulumi

```bash
pulumi stack output grafanaUsername
pulumi stack output grafanaPassword
pulumi stack output grafanaServiceName
pulumi stack output grafanaAccessHint
```

### Open Grafana (minikube)

1. Start port-forward to the Grafana service:

```bash
kubectl port-forward -n monitoring svc/$(pulumi stack output grafanaServiceName) 3000:80
```

1. Open <http://localhost:3000>
2. Log in with `admin` / `admin123`

Alternatively, use `./scripts/port-forward.sh` to expose both Guestbook and Grafana.

---

## Verify metrics collection

### Step 1 — Prometheus UI

1. List Prometheus services:

```bash
kubectl get svc -n monitoring | grep prometheus
```

1. Port-forward the Prometheus service (replace the name if your Helm release hash differs):

```bash
kubectl port-forward -n monitoring svc/kube-prometheus-stack-ac8c-prometheus 9090:9090
```

1. Open <http://localhost:9090/targets>
2. Confirm that key targets are **UP** (kube-state-metrics, kubelet, node-exporter)

### Step 2 — PromQL queries for Guestbook

Run the following queries in **Prometheus → Graph** or **Grafana → Explore**:

1. Pod inventory (expected: 5 time series):

```promql
kube_pod_info{namespace="guestbook"}
```

1. CPU usage per pod:

```promql
sum(rate(container_cpu_usage_seconds_total{namespace="guestbook", pod!="", cpu="total"}[5m])) by (pod)
```

1. Memory usage per pod:

```promql
sum(container_memory_working_set_bytes{namespace="guestbook", pod!=""}) by (pod)
```

1. Container restart count:

```promql
kube_pod_container_status_restarts_total{namespace="guestbook"}
```

1. Available deployment replicas:

```promql
kube_deployment_status_replicas_available{namespace="guestbook"}
```

If `kube_pod_info{namespace="guestbook"}` returns data, Prometheus is successfully collecting Guestbook workload metrics.

### Step 3 — Grafana dashboard

1. Log in to Grafana (see [Access Grafana](#access-grafana))
2. Navigate to **Dashboards**
3. Open **Guestbook Kubernetes Overview**

The dashboard contains six panels: CPU, memory, restarts, replicas, pods by component, and pod ready status.

**Manual import fallback:**

1. In Grafana, go to **Dashboards → New → Import**
2. Upload `dashboards/guestbook-overview.json`
3. Select the **Prometheus** datasource

---

## Pulumi outputs

Run `pulumi stack output` after deployment:

| Output | Description |
| --- | --- |
| `grafanaAccessUrl` | `http://localhost:32000` (NodePort; use port-forward on minikube) |
| `grafanaUsername` | `admin` |
| `grafanaPassword` | `admin123` |
| `grafanaServiceName` | Grafana Service name (includes Helm release hash) |
| `grafanaAccessHint` | Local access instructions |
| `grafanaDashboardTitle` | `Guestbook Kubernetes Overview` |
| `guestbookNamespace` | `guestbook` |
| `monitoringNamespace` | `monitoring` |
| `frontendServiceName` | `frontend` |
| `frontendAccessHint` | Local Guestbook access instructions |

---

## Troubleshooting

### Guestbook GUI empty after posting messages

Guestbook **reads** from `redis-replica` and **writes** to `redis-leader`. If replication is broken, the UI shows nothing even though writes succeed.

Check replication:

```bash
POD=$(kubectl get pods -n guestbook -l component=redis-replica -o jsonpath='{.items[0].metadata.name}')
kubectl exec -n guestbook "$POD" -c redis-replica -- redis-cli INFO replication | grep master_link_status
# expected: master_link_status:up
```

Common cause: Redis version mismatch (`redis:7-alpine` master + Redis 6 replica). This project pins the master to `redis:6.0-alpine`. After changing it, run:

```bash
pulumi up --yes
kubectl rollout restart deployment -n guestbook -l component=redis-master
kubectl rollout restart deployment -n guestbook -l component=redis-replica
kubectl rollout restart deployment -n guestbook -l component=frontend
```

Verify data on both nodes:

```bash
MASTER=$(kubectl get pods -n guestbook -l component=redis-master -o jsonpath='{.items[0].metadata.name}')
REPLICA=$(kubectl get pods -n guestbook -l component=redis-replica -o jsonpath='{.items[0].metadata.name}')
kubectl exec -n guestbook "$MASTER" -c redis-master -- redis-cli GET messages
kubectl exec -n guestbook "$REPLICA" -c redis-replica -- redis-cli GET messages
```

Then refresh <http://localhost:8080>.

### Guestbook messages fail to post (`send-guestbook-messages.sh` or web UI)

The PHP frontend writes to the Kubernetes Service **`redis-leader`** (not `redis-master`). If posting returns HTML/JSON errors, confirm the service exists:

```bash
kubectl get svc -n guestbook redis-leader
```

After upgrading from an older revision, run `pulumi up` (or `./start.sh`), then restart frontend pods so they pick up the new DNS name:

```bash
kubectl rollout restart deployment -n guestbook -l component=frontend
kubectl rollout restart deployment -n guestbook -l component=redis-replica
```

Then retry:

```bash
./scripts/send-guestbook-messages.sh
```

### Connection refused on localhost:8080 or localhost:3000

1. Confirm port-forward is running (`./scripts/port-forward.sh` or manual `kubectl port-forward`)
2. Keep the terminal session open while accessing the applications
3. Restart port-forward after Grafana pod restarts

### Grafana dashboard shows "No data"

1. After a fresh deploy, metrics can take 1–3 minutes to appear; `./scripts/verify.sh` retries automatically
2. Verify PromQL queries return data in Prometheus UI (Step 2 above)
3. Check the Grafana datasource URL:

```bash
kubectl exec -n monitoring deploy/$(kubectl get deploy -n monitoring -l app.kubernetes.io/name=grafana -o jsonpath='{.items[0].metadata.name}') -c grafana -- grep url /etc/grafana/provisioning/datasources/datasource.yaml
```

1. The URL must reference the actual Prometheus service name (with Helm hash), e.g. `kube-prometheus-stack-ac8c-prometheus`
2. If stale ConfigMaps exist from a failed upgrade, remove them and restart Grafana:

```bash
kubectl delete configmap -n monitoring \
  kube-prometheus-stack-grafana-datasource \
  kube-prometheus-stack-grafana-config-dashboards \
  kube-prometheus-stack-grafana \
  kube-prometheus-stack-grafana-overview \
  --ignore-not-found

kubectl rollout restart deployment -n monitoring -l app.kubernetes.io/name=grafana
```

### minikube API server unavailable

1. Delete the existing cluster:

```bash
minikube delete --all --purge
```

1. Recreate with adequate resources:

```bash
minikube start --driver=docker --cpus=4 --memory=8192
```

---

## Cleanup

```bash
./scripts/port-forward.sh --stop
./scripts/clean.sh
```

Or manually:

```bash
pulumi destroy
pulumi stack rm dev
```

---

## Local artifacts (not in git)

These files are created during local runs and are listed in `.gitignore`:

| Path | Created by |
| --- | --- |
| `node_modules/` | `npm install` |
| `bin/` | `npm run build` |
| `Pulumi.dev.yaml` | `pulumi stack init dev` |
| `.port-forward.pid` | `scripts/port-forward.sh --background` |

After clone, only source files and `package-lock.json` are present — run `./start.sh` to install dependencies and deploy.

---

## Project layout

```text
guestbook-monitoring-pulumi/
├── QUICKSTART.md      # short run + teardown guide
├── start.sh           # repository entry point (./start.sh --help for flags)
├── Pulumi.yaml        # Pulumi project definition
├── package.json
├── package-lock.json
├── tsconfig.json
├── index.ts           # stack entry point and outputs
├── guestbook.ts       # Guestbook application
├── monitoring.ts      # Prometheus + Grafana (Helm)
├── dashboard.ts       # Grafana dashboard ConfigMap
├── dashboards/        # dashboard JSON for manual import
├── scripts/
│   ├── check-prerequisites.sh  # preflight check + verdict
│   ├── up.sh              # deploy + port-forward orchestrator
│   ├── clean.sh           # full cleanup
│   ├── deploy.sh          # npm install, build, pulumi up
│   ├── port-forward.sh    # local access
│   ├── verify.sh          # PromQL verification
│   ├── send-guestbook-messages.sh  # post test messages to Guestbook
│   ├── setup-permissions.sh
│   └── lib/common.sh
└── README.md
```

---

## Production considerations

This project is a coding exercise. A production deployment would additionally include:

- Grafana credentials stored in Kubernetes Secrets
- Ingress with TLS instead of NodePort
- Persistent storage for Prometheus
- Resource requests and limits on all workloads
- Alerting rules aligned with SLOs

The Helm chart version is pinned in `monitoring.ts` (`69.8.2`) for reproducible deployments.

---

## Possible future improvements

Realistic next steps if this project were extended beyond the assignment scope:

### Production hardening

| Improvement | Why |
| --- | --- |
| Grafana password via Pulumi `Config` secret | Today hardcoded in `monitoring.ts` (`admin123`) |
| Ingress + cert-manager instead of NodePort | Stable URL and TLS; NodePort is demo-only |
| Prometheus persistent volume | Metrics survive pod restarts; required for incident history |
| Resource limits on monitoring stack pods | Guestbook has requests/limits; Helm values for Prometheus/Grafana do not yet |
| NetworkPolicies | Restrict traffic between `guestbook` and `monitoring` namespaces |
| Pin container images by digest | Reproducible deploys beyond Helm chart version pin |

### Monitoring and observability

| Improvement | Why |
| --- | --- |
| `PrometheusRule` alerts | Alert on pod restarts, unavailable replicas, high CPU/memory in `guestbook` |
| HTTP / application metrics | Stock Guestbook has no `/metrics`; would need instrumentation, sidecar exporter, or OpenTelemetry |
| ServiceMonitor for Redis | Optional deeper Redis metrics (memory, connections) beyond kube-state-metrics |
| Log aggregation (Loki + Grafana) | Correlate metrics with application logs during incidents |
| Recording rules | Pre-aggregate heavy PromQL queries used in the dashboard |

### Developer experience and automation

| Improvement | Why |
| --- | --- |
| Shell script tests (e.g. Bats) | `check-prerequisites.sh` and `verify.sh` are manual smoke tests today — no automated regression coverage |
| CI pipeline (`pulumi preview` + `npm run build`) | Catch TypeScript and infra drift on every push |
| Remote Pulumi backend | Replace `pulumi login --local` with S3/GCS/Pulumi Cloud for team state |
| Multi-stack layout (`dev` / `staging` / `prod`) | Separate config and outputs per environment |
| `kind` profile alongside minikube | Faster CI-friendly local cluster without VM overhead |

### Already in scope of this repo

These are intentionally out of scope for a coding exercise but are covered by existing scripts:

- One-command deploy: `./start.sh`
- Preflight check: `scripts/check-prerequisites.sh`
- Post-deploy metrics smoke test: `./start.sh --verify`
- Auto-start minikube when no cluster is reachable

---

## References

- [Pulumi Guestbook example](https://github.com/pulumi/examples/tree/master/kubernetes-ts-guestbook)
- [kube-prometheus-stack chart](https://github.com/prometheus-community/helm-charts/tree/main/charts/kube-prometheus-stack)
- [Prometheus Operator docs](https://prometheus-operator.dev/)
