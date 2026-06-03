# Quick start

Minimal run and teardown guide. Full documentation: [README.md](README.md).

## Prerequisites

- Node.js, npm, Pulumi CLI, kubectl
- minikube (optional — `./start.sh` starts it if no cluster is reachable)

Check before first run:

```bash
bash scripts/check-prerequisites.sh
```

## Run

```bash
chmod +x start.sh scripts/*.sh   # once after clone
./scripts/clean.sh                 # optional: fresh start
./start.sh
```

First deploy takes ~10–20 minutes. The script installs dependencies, deploys the stack, and opens port-forward.

**URLs** (while `./start.sh` or `./scripts/port-forward.sh` is running):

| App | URL | Login |
| --- | --- | --- |
| Guestbook | http://localhost:8080 | — |
| Grafana | http://localhost:3000 | `admin` / `admin123` |

Dashboard in Grafana: **Guestbook Kubernetes Overview**

Useful flags:

```bash
./start.sh --verify              # deploy + PromQL smoke test
./start.sh --port-forward-only   # access only (stack already up)
./start.sh --help
```

Optional demo traffic (second terminal, refresh Guestbook in browser):

```bash
./scripts/send-guestbook-messages.sh
```

## Teardown

```bash
./scripts/port-forward.sh --stop
./scripts/clean.sh
```

`clean.sh` stops port-forward, runs `pulumi destroy`, and removes Kubernetes namespaces.

## IDE note

TypeScript errors in the editor disappear after `npm install` (creates local `node_modules/`, not committed to git).
