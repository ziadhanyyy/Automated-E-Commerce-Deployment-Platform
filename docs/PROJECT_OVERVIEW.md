# Automated E-Commerce Deployment Platform: project overview

DEPI DevOps project. An event-planning store (Angular frontend, two FastAPI services, MySQL)
is built, tested, shipped and monitored automatically on AWS:
**a push to GitHub changes the live site with no manual step and no downtime.**

Live site: **https://51-21-89-244.sslip.io**

---

## 1. Architecture

```mermaid
flowchart LR
  dev([Developer]) -- git push --> gh[(GitHub<br/>branch deploy)]
  pc([Team PC / WSL]) -- terraform apply --> aws

  subgraph aws[AWS eu-north-1]
    subgraph tools[tools server]
      jenkins[Jenkins in Docker<br/>polls GitHub every 2 min]
      ops[Ansible · kubectl · Helm<br/>nightly DB backup]
    end
    subgraph app[app server: k3s single-node Kubernetes]
      traefik[Traefik ingress<br/>HTTPS, Let's Encrypt via cert-manager]
      fe[frontend<br/>Angular + nginx ×2]
      be[backend<br/>FastAPI ×2]
      cat[catalog<br/>FastAPI ×2]
      db[(MySQL 8.4<br/>StatefulSet + PVC)]
      mon[Prometheus + Grafana]
    end
  end

  hub[(Docker Hub<br/>store-backend / catalog / frontend)]
  user([Visitors]) -- HTTPS 443 --> traefik

  gh --> jenkins
  jenkins -- build, test, push --> hub
  jenkins -- kubectl apply + rollout --> app
  hub -- pull images --> app
  ops -- ansible-playbook --> app
  traefik --> fe
  fe -- /api --> be
  fe -- /catalog-api --> cat
  be --> db
  cat --> db
  mon -. scrape /metrics .-> be
  mon -. scrape /metrics .-> cat
```

| Server | Size | Runs | Created by |
|---|---|---|---|
| tools | m7i.large, 8 GB | Jenkins (Docker), Ansible, kubectl, Helm, backups | Hand (exists) |
| app | m7i-flex.large, 30 GB disk, fixed Elastic IP | k3s: the store, Traefik, cert-manager, Prometheus, Grafana | Terraform + Ansible |

**Network rules (app security group):** 80 and 443 open to everyone (the site); 22 (SSH) and
6443 (Kubernetes API) only from the tools server. Jenkins (8080) and Grafana (3000) are never
public: the team reaches them through an SSH tunnel to tools.

---

## 2. Tools and why

| Tool | Used for | Why this choice |
|---|---|---|
| **Terraform** | app server, security group, Elastic IP (own stack in `terraform/eip`, so the IP survives rebuilds) | Infrastructure as code: create/destroy the server reproducibly |
| **Ansible** | `ansible/site.yml`: base role (updates, automatic security updates, swap, SSH key-only) and k3s role (install, secrets encryption, kubeconfig to tools) | Repeatable server setup, idempotent |
| **Docker** | One image per service, multi-stage builds, non-root users | Same artefact in test and production |
| **Docker Hub** | Image registry, tags `:<build number>` and `:latest` | Free; ECR needs IAM roles our AWS account may block |
| **Jenkins** | CI/CD pipeline (`Jenkinsfile`) | Required by DEPI; polls GitHub (no public webhook needed) |
| **k3s (Kubernetes)** | Runs the store with rolling updates, health probes, PodDisruptionBudgets | Real Kubernetes that fits one 8 GB server; EKS costs $0.10/h before servers |
| **kustomize** | `k8s/kustomization.yaml`: one place for image names/tags | Built into kubectl |
| **Traefik** | Ingress (comes with k3s): HTTPS, redirects, security headers | No extra install |
| **cert-manager + Let's Encrypt** | Free trusted HTTPS certificate, auto-renewed | Standard Kubernetes way to get certificates |
| **sslip.io** | DNS name `51-21-89-244.sslip.io` → our IP | Certificates need a name; no domain purchase needed |
| **Helm** | Installs kube-prometheus-stack and cert-manager at pinned versions | Standard packaging for these tools |
| **Prometheus + Grafana** | Metrics and the "Store overview" dashboard | Required by DEPI |
| **prometheus-fastapi-instrumentator** | `/metrics` in backend and catalog | One line per service |
| **Trivy / npm audit** | Vulnerability scans of images, dependencies and Terraform | Free, covers OS + language packages + IaC |

---

## 3. Repository structure

```
Jenkinsfile                  CI/CD pipeline (see section 4)
docker-compose.yml           Local run of the whole stack (also used by Jenkins to build images)
Backend-main/Backend/        FastAPI backend: users, auth (JWT), orders, checkout, uploads; tests/
services/catalog-service/    FastAPI catalog service; tests/
Frontend-main/Frontend/      Angular 20 app, served by unprivileged nginx (proxies /api and /catalog-api)
database/init/               SQL run by MySQL on first start (schema + seed data)
terraform/                   app server + security group; terraform/eip = fixed IP (separate state)
ansible/                     site.yml, roles base and k3s, inventory.ini
k8s/                         Kubernetes manifests (kustomize), apply.sh, README
k8s/tls/                     cert-manager install + Let's Encrypt issuers
k8s/monitoring/              kube-prometheus-stack values, ServiceMonitor, Grafana dashboard
scripts/                     db-backup, db-restore, set-admin-password, rebuild-app, jenkins-update-kubeconfig
docs/                        this file
```

---

## 4. Workflows

### 4.1 CI/CD: push to the live site (Jenkinsfile, branch `deploy`)
1. **Build frontend**: `docker compose build frontend` (npm ci + production Angular build inside the image).
2. **Test backend** and **Test catalog service**: pytest in a fresh virtualenv (includes a `/metrics` test).
3. **Test database schema**: runs `database/init` on a throwaway MySQL exactly like first start; fails if any script errors or any table is missing.
4. **Build Docker images**: backend and catalog.
5. **Push images**: to Docker Hub as `:<build number>` and `:latest` (credential `dockerhub`).
6. **Deploy to k3s**: `kubectl apply -k k8s/` with this build's tag (credential `k3s-kubeconfig`), then waits for each rollout; **if any fails, all services are rolled back** and the build fails.
7. **Smoke test**: over HTTPS with certificate verification, `/`, `/api/health/ready`, `/catalog-api/health/ready` must return 200, and plain HTTP must redirect to HTTPS.

Builds never run in parallel; the last 20 are kept. Untick `DEPLOY` to build and test only.

### 4.2 Zero-downtime updates
2–4 replicas per service (HorizontalPodAutoscaler on CPU), startup probes, MySQL-first start order, CPU and memory limits, RollingUpdate with `maxUnavailable: 0`, readiness probes on
`/health/ready` (backend also checks the database), a 10 s preStop pause and PodDisruptionBudgets.
A new version gets traffic only once it is ready.

### 4.3 Infrastructure (first build or rebuild)
1. Team PC: `terraform apply` in `terraform/eip` (once) and `terraform/`.
2. tools: `scripts/rebuild-app.sh <app_private_ip>` runs, in order: Ansible (base + k3s), secrets,
   `k8s/apply.sh`, restore of the newest backup, HTTPS install, monitoring install, and updates the
   Jenkins credential with the new cluster's kubeconfig.
3. A push to `deploy` proves the pipeline deploys to the new server.

### 4.4 Secrets
Created on the cluster with random values (`openssl rand`), never printed, never in git:
`store-secrets` (MySQL passwords, JWT key, admin password) and `grafana-admin`. k3s encrypts
Secrets at rest. Jenkins holds the Docker Hub token and kubeconfig as credentials.

### 4.5 Backups
Nightly at 02:00 on tools (cron): `scripts/db-backup.sh` dumps MySQL and archives uploads to
`~/backups` (14 kept, completeness checked). `scripts/db-restore.sh latest` restores.

### 4.6 Monitoring
Prometheus scrapes backend and catalog `/metrics` every 15 s (ServiceMonitor) plus node and pod
metrics. Grafana dashboard **Store overview**: request rate, 5xx error %, p50/p95 latency,
status codes, pod and node CPU/memory, ready pods. `/metrics` is blocked from the internet (404).

### 4.7 HTTPS
cert-manager gets a Let's Encrypt certificate (HTTP-01 challenge through Traefik) and renews it
~30 days before expiry. HTTP and the bare IP redirect (301) to `https://51-21-89-244.sslip.io`.
Security headers: HSTS, X-Frame-Options DENY, nosniff, referrer policy.

---

## 5. Problems found and how we solved them

| # | Problem | Cause | Fix |
|---|---|---|---|
| 1 | Two Jenkins builds ran at once and created a second workspace (`DEPI_DevOps@2`) | No concurrency limit | `disableConcurrentBuilds()` |
| 2 | After enabling deploys, the next build still skipped them | Jenkins applies a changed parameter default only from the following build | Known behaviour; documented, ran one build by hand |
| 3 | Jenkins could not find the Docker Hub credential | Saved with an auto-generated ID | Re-created with ID `dockerhub` |
| 4 | Terraform would not install in WSL | A broken third-party apt source (kubernetes.io) made `apt update` fail | Removed the stale source, installed from HashiCorp's repo |
| 5 | **Signup failed: `Table 'event_planner.admin_settings' doesn't exist`** | `001` created `service_categories` without `description`, `002` inserted into it and failed, so MySQL skipped `003`/`004` (only 11 of 18 tables) | Fixed the SQL, repaired the live DB without data loss (backup first), added the **Test database schema** stage so it cannot happen again |
| 6 | **Anyone could log in as admin with `admin123`** | Seed password is public in the repo | Random password in `store-secrets`, applied by `scripts/set-admin-password.sh` on every install |
| 7 | `python-jose` CRITICAL with no fix (plus `ecdsa` HIGH) | Unmaintained JWT library | Moved both services to PyJWT; existing tokens still valid |
| 8 | `python-multipart` 0.0.6: path traversal + 4 DoS CVEs | Old pin | Upgraded to 0.0.34 |
| 9 | Frontend image: 1 critical + 26 high OS CVEs; backend ran as root | Old base packages; no `USER` | `apk/apt upgrade` at build, non-root users |
| 10 | Pods had default (permissive) security | No securityContext | Non-root, read-only root filesystem, no privilege escalation, all capabilities dropped, seccomp |
| 11 | nginx crashed with the read-only filesystem | It writes temp files under `/tmp/nginx` | emptyDir volumes for `/tmp` and `/tmp/nginx` |
| 12 | `/metrics` would be public through the site | nginx proxied every `/api/*` path | nginx returns 404 for both metrics paths; `server_tokens off` |
| 13 | Uploads were a host folder in docker-compose | `./uploads` bind mount (permissions, mixed with code) | Named volume; PVC in Kubernetes |
| 14 | A Jenkins `sed` that set the image tag broke | Groovy turns `\"` into `"` inside `'''` strings | Rewrote with single quotes |
| 15 | Trivy still reported setuptools in the image | File exists only in a deleted base-image layer | Verified false positive |
| 16 | No HTTPS without buying a domain | Let's Encrypt certificates need a DNS name | sslip.io name + cert-manager |
| 17 | `terraform apply` said "No changes" for the new 443 rule | Local clone not pulled | `git pull origin deploy` first |
| 18 | HTTPS smoke test failed while the site worked | Expected 308, Traefik answers 301 (both permanent) | Accept 301 or 308 |
| 19 | Rebuilding the server needed many manual steps (and a new Jenkins credential) | New cluster = new certificates | `scripts/rebuild-app.sh` + `scripts/jenkins-update-kubeconfig.sh` |
| 20 | A second deployment approach (Docker Compose playbook) was pushed to `main` | Parallel work without a shared plan | Reviewed: kept on `main` for reference, not used (downtime on each deploy, hardcoded passwords) |
| 21 | Grafana page kept loading through the SSH tunnel | Nothing listened on port 3000 on tools: the `kubectl port-forward` was not running, so the tunnel accepted the connection but never answered | Run the port-forward (always-on option: a systemd service, see `k8s/monitoring/README.md`) |
| 22 | Teammate's autoscaling (HPA) change would have reset every service to 1 replica on deploy, and could not fit 5 replicas per service on the node | `kubectl apply` deletes a field removed from the manifest (`replicas`), and 2 vCPU cannot hold 15 pods plus rolling-update surge | Removed `replicas` from the stored last-applied config before deploying, max 4 replicas, frontend no longer waits for the APIs |

---

## 6. Known limits (accepted)

- **Single node**: app is one server; a server failure means downtime until `rebuild-app.sh` (~30 min). Multi-node would cost more.
- **Debian OS CVEs** in the Python base images with no fix released yet; each build installs fixes as they appear.
- **11 dev-only npm advisories** (build tools, not shipped); need the Angular 21 upgrade.
- **Let's Encrypt limit**: 5 identical certificates per week; use `letsencrypt-staging` for frequent rebuild tests.
- **MySQL pod** keeps default security settings (changing them restarts the database).

---

## 7. Demo script (presentation)

1. Open the site over HTTPS; show the padlock and that `http://51.21.89.244` redirects.
2. Make a small visible change, push to `deploy`.
3. In Jenkins (through the tunnel) show the stages running: tests, schema test, push, deploy, smoke test.
4. Keep refreshing the site during the rollout: it never goes down; the change appears.
5. Open Grafana **Store overview** and show the request rate and latency of the traffic just made.
6. Show `kubectl get pods -n store` and the rolled-back case if time allows.
