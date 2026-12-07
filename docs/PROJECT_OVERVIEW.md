# Automated E-Commerce Deployment Platform: project overview

DEPI DevOps graduation project. **EventPlanner**, a marketplace for event services (Angular
frontend, two FastAPI services, MySQL), is built, tested, shipped, scaled and monitored
automatically on AWS:
**a push to GitHub changes the live site with no manual step and no downtime.**

Live site: **https://51-21-89-244.sslip.io**

Contents: [1 Architecture](#1-architecture) · [2 Tools](#2-tools-and-why) ·
[3 Repository](#3-repository-structure) · [4 Kubernetes](#4-what-runs-in-kubernetes) ·
[5 Workflows](#5-workflows) · [6 Problems solved](#6-problems-found-and-how-we-solved-them) ·
[7 Known limits](#7-known-limits-accepted) · [8 Presenting](#8-how-to-present-the-project)

---

## 1. Architecture

```mermaid
flowchart LR
  dev([Developer]) -- git push --> gh[(GitHub<br/>branch deploy)]
  pc([Team PC / WSL]) -- terraform apply --> aws

  subgraph aws[AWS eu-north-1]
    subgraph tools[tools server]
      jenkins[Jenkins in Docker<br/>polls GitHub every 2 min]
      ops[Ansible · kubectl · Helm<br/>nightly backups · Grafana port-forward]
    end
    subgraph app[app server: k3s single-node Kubernetes]
      traefik[Traefik ingress<br/>HTTPS + redirects + security headers]
      cm[cert-manager<br/>Let's Encrypt certificate]
      fe[frontend<br/>Angular + nginx<br/>2-4 pods]
      be[backend<br/>FastAPI<br/>2-4 pods]
      cat[catalog<br/>FastAPI<br/>2-4 pods]
      db[(MySQL 8.4<br/>StatefulSet + 5Gi volume)]
      hpa[HPA autoscalers<br/>+ metrics-server]
      mon[Prometheus + Grafana]
    end
  end

  hub[(Docker Hub<br/>store-backend / catalog / frontend)]
  user([Visitors]) -- HTTPS 443 --> traefik

  gh --> jenkins
  jenkins -- build, test, push --> hub
  jenkins -- kubectl apply + rollout + smoke test --> app
  hub -- pull images --> app
  ops -- ansible-playbook --> app
  cm -. certificate .-> traefik
  traefik --> fe
  fe -- /api --> be
  fe -- /catalog-api --> cat
  be --> db
  cat --> db
  hpa -. scales .-> fe
  hpa -. scales .-> be
  hpa -. scales .-> cat
  mon -. scrape /metrics .-> be
  mon -. scrape /metrics .-> cat
```

| Server | Size | Runs | Created by |
|---|---|---|---|
| tools | m7i.large, 2 vCPU, 8 GB | Jenkins (Docker), Ansible, kubectl, Helm, backups, Grafana port-forward | Hand (exists) |
| app | m7i-flex.large, 2 vCPU, 8 GB, 30 GB disk, fixed Elastic IP | k3s: the store, Traefik, cert-manager, metrics-server, Prometheus, Grafana | Terraform + Ansible |

**Network rules (app security group):** 80 and 443 open to everyone (the site); 22 (SSH) and
6443 (Kubernetes API) only from the tools server; all other inbound traffic is blocked.
Jenkins (8080) and Grafana (3000) are never public: the team reaches them through an SSH
tunnel to tools.

---

## 2. Tools and why

| Tool | Used for | Why this choice |
|---|---|---|
| **Terraform** | app server, security group, Elastic IP (own stack in `terraform/eip`, so the IP survives rebuilds) | Infrastructure as code: create/destroy the server reproducibly |
| **Ansible** | `ansible/site.yml`: base role (updates, automatic security updates, swap, SSH key-only) and k3s role (install, secrets encryption, kubeconfig to tools) | Repeatable server setup, idempotent |
| **Docker** | One image per service, multi-stage builds, non-root users | Same artefact in test and production |
| **Docker Hub** | Image registry, tags `:<build number>` and `:latest` | Free; ECR needs IAM roles our AWS account may block |
| **Jenkins** | CI/CD pipeline (`Jenkinsfile`) | Required by DEPI; polls GitHub (no public webhook needed) |
| **k3s (Kubernetes)** | Runs the store: rolling updates, probes, autoscaling, PodDisruptionBudgets | Real Kubernetes that fits one 8 GB server; EKS costs $0.10/h before servers |
| **kustomize** | `k8s/kustomization.yaml`: one list of manifests, one place for image names/tags | Built into kubectl |
| **HPA + metrics-server** | Scale each service 2-4 pods on CPU | metrics-server comes with k3s |
| **Traefik** | Ingress (comes with k3s): HTTPS, redirects, security headers | No extra install |
| **cert-manager + Let's Encrypt** | Free trusted HTTPS certificate, auto-renewed | Standard Kubernetes way to get certificates |
| **sslip.io** | DNS name `51-21-89-244.sslip.io` → our IP | Certificates need a name; no domain purchase needed |
| **Helm** | Installs kube-prometheus-stack and cert-manager at pinned versions | Standard packaging for these tools |
| **Prometheus + Grafana** | Metrics, the "Store overview" dashboard, built-in Kubernetes dashboards | Required by DEPI |
| **prometheus-fastapi-instrumentator** | `/metrics` in backend and catalog | One line per service |
| **Trivy / npm audit** | Vulnerability scans of images, dependencies and Terraform | Free, covers OS + language packages + IaC |

---

## 3. Repository structure

```
README.md                         Short project README (links here)
Jenkinsfile                       CI/CD pipeline (section 5.1)
docker-compose.yml                Local run of the whole stack; Jenkins also builds the images with it
.env.example                      Variables for the local run (copy to .env)

Backend-main/Backend/             FastAPI backend: users, JWT auth, events, invitations, RSVP, tasks,
  main.py, routers/, auth.py        checkout, orders, uploads, /metrics, /health/live, /health/ready
  tests/                          pytest suite
  Dockerfile                      python:3.13-slim, OS updates, non-root user
services/catalog-service/         FastAPI catalog: categories, vendor services, packages (same layout)
Frontend-main/Frontend/           Angular 20 app
  nginx.conf                      Serves the app, proxies /api and /catalog-api, blocks /metrics
  Dockerfile                      Node build stage → unprivileged nginx
database/init/                    001-004 SQL: schema + seed data, run by MySQL on first start
database/migrations/              The same changes for databases that already exist

terraform/                        main.tf (app server, security group rules), variables, outputs
terraform/eip/                    Fixed public IP, separate state so it survives destroy
ansible/                          site.yml, inventory.ini, ansible.cfg, group_vars/
  roles/base/                     apt updates, unattended-upgrades, swap, SSH hardening
  roles/k3s/                      k3s install + config (secrets encryption), kubeconfig to tools
  inventory/, playbooks/          Teammate's Docker Compose alternative (reference only, not used)

k8s/                              Kubernetes manifests (applied with kubectl apply -k k8s/)
  kustomization.yaml              Manifest list + image names; Jenkins sets the tag per build
  namespace.yaml                  Namespace "store"
  mysql.yaml                      MySQL StatefulSet + headless Service, probes, 5Gi volume
  backend.yaml, catalog.yaml      Deployments + Services: probes, limits, wait-for-mysql, hardening
  frontend.yaml                   Deployment + Service (nginx, startup probe)
  uploads-pvc.yaml                Shared 2Gi volume for uploaded images
  pdb.yaml                        PodDisruptionBudgets (at least 1 pod of each service stays up)
  hpa.yaml                        HorizontalPodAutoscalers, 2-4 pods at 70% CPU
  ingress.yaml                    HTTPS host, redirects, security headers (Traefik middlewares)
  apply.sh                        First install of the store (secrets check, init SQL, admin password)
  tls/                            cert-manager install.sh + Let's Encrypt issuers
  monitoring/                     kube-prometheus-stack values, ServiceMonitor, dashboard, install.sh

scripts/
  db-backup.sh, db-restore.sh     MySQL dump + uploads archive to ~/backups on tools, and restore
  set-admin-password.sh           Replace the seeded admin password with a random one
  rebuild-app.sh                  Everything after terraform apply, in one command
  jenkins-update-kubeconfig.sh    Swap Jenkins' kubeconfig credential after a rebuild
  hpa-demo.sh                     Load test that makes the autoscaler add pods (presentation)

docs/PROJECT_OVERVIEW.md          This file
```

---

## 4. What runs in Kubernetes

Namespace **`store`** (the app):

| Object | Pods | CPU request / limit | Memory request / limit | Health checks | Other |
|---|---|---|---|---|---|
| Deployment **frontend** | 2-4 (HPA) | 50m / 250m | 32Mi / 128Mi | startup, readiness, liveness on `/` | nginx as uid 101 |
| Deployment **backend** | 2-4 (HPA) | 100m / 500m | 160Mi / 512Mi | readiness `/health/ready` (checks DB), liveness `/health/live` | waits for MySQL first; uploads volume |
| Deployment **catalog** | 2-4 (HPA) | 100m / 500m | 160Mi / 512Mi | same as backend | waits for MySQL first |
| StatefulSet **mysql** | 1 | 200m / 1 CPU | 512Mi / 1Gi | startup, readiness, liveness (`mysqladmin ping`) | 5Gi volume, init SQL from ConfigMap |

All app pods: non-root, read-only root filesystem, no privilege escalation, all Linux
capabilities dropped, seccomp `RuntimeDefault`, writable `/tmp` only.
Also in `store`: Services, Ingress `frontend` (HTTPS) and `frontend-by-ip` (redirect),
3 Traefik Middlewares, 3 PodDisruptionBudgets, 3 HPAs, Certificate `store-tls`,
Secret `store-secrets`, ConfigMap `mysql-init`, PVCs for MySQL and uploads.

Other namespaces: **`cert-manager`** (certificates), **`monitoring`** (Prometheus,
Grafana, kube-state-metrics, node-exporter, operator), **`kube-system`** (k3s: Traefik,
CoreDNS, metrics-server, local-path storage).

Pod count: 7 normally (2+2+2+MySQL), up to 13 under load, +1 per service during a deploy.

---

## 5. Workflows

### 5.1 CI/CD: push to the live site (Jenkinsfile, branch `deploy`)
1. **Build frontend**: `docker compose build frontend` (npm ci + production Angular build inside the image).
2. **Test backend** and **Test catalog service**: pytest in a fresh virtualenv (includes a `/metrics` test).
3. **Test database schema**: runs `database/init` on a throwaway MySQL exactly like first start; fails if any script errors or any table is missing.
4. **Build Docker images**: backend and catalog.
5. **Push images**: to Docker Hub as `:<build number>` and `:latest` (credential `dockerhub`).
6. **Deploy to k3s**: `kubectl apply -k k8s/` with this build's tag (credential `k3s-kubeconfig`), then waits for each rollout; **if any fails, all services are rolled back** and the build fails.
7. **Smoke test**: over HTTPS with certificate verification, `/`, `/api/health/ready`, `/catalog-api/health/ready` must return 200, and plain HTTP must redirect to HTTPS.

Builds never run in parallel; the last 20 are kept. Untick `DEPLOY` to build and test only.
Typical build: about 1.5-3 minutes. `main` is kept in sync with `deploy` by merging.

Jenkins runs in Docker on the tools server with the host's `/var/run/docker.sock` mounted,
so builds use the host's Docker Engine. Every docker call in the pipeline goes through
`scripts/jenkins-docker.sh`, which clears inherited Docker context/TLS settings and uses that
socket; a Jenkins that reaches Docker through a `docker` proxy container instead falls back to
`tcp://docker:2375` (or set `JENKINS_DOCKER_HOST`). The first stage, *Check Docker engine*,
fails fast if Docker is unreachable. Access to the Docker socket or API is near-root on the
tools server, so it is never exposed outside it.

### 5.2 Zero-downtime updates
RollingUpdate with `maxUnavailable: 0` and `maxSurge: 1`: a new pod must pass its readiness
probe before an old one is removed. A 10 s preStop pause lets in-flight requests finish.
PodDisruptionBudgets keep at least one pod of each service during node maintenance.
Only changes to MySQL's own manifest restart the database (about 20 s of API errors, measured).

### 5.3 Autoscaling and startup order
Each service has an HPA: min 2, max 4 pods, target 70% of the CPU request. Scale-up takes
15-30 s; scale-down waits until load has been low for 5 minutes. The Deployments have no
`replicas` field, so Jenkins deploys never reset the count. Max 4 keeps every pod (plus the
rolling-update extra) inside the node's 2 vCPU. Backend and catalog have an initContainer
that waits for MySQL; the frontend deliberately does not wait for the APIs, so the site still
loads if the backend is down. `kubectl -n store get hpa -w` shows it live.

### 5.4 Infrastructure (first build or rebuild)
1. tools: `scripts/db-backup.sh`.
2. Team PC (WSL): `terraform apply` in `terraform/eip` (once only) and in `terraform/`.
3. tools: `scripts/rebuild-app.sh <app_private_ip>` runs Ansible (base + k3s), creates
   secrets, `k8s/apply.sh`, restores the newest backup, installs HTTPS and monitoring, and
   swaps the Jenkins credential to the new cluster's kubeconfig. Safe to rerun after a failure.
4. Push to `deploy`: the pipeline deploys to the new server.

### 5.5 Secrets
Created on the cluster with random values (`openssl rand`), never printed, never in git:
`store-secrets` (MySQL passwords, JWT key, admin password) and `grafana-admin`. k3s encrypts
Secrets at rest. Jenkins holds the Docker Hub token and kubeconfig as credentials.
Read the store admin password: `kubectl -n store get secret store-secrets -o jsonpath='{.data.admin-password}' | base64 -d; echo`

### 5.6 Backups
Nightly at 02:00 on tools (cron): `scripts/db-backup.sh` dumps MySQL and archives uploads to
`~/backups` (14 kept, completeness checked). `scripts/db-restore.sh latest` restores.

### 5.7 Monitoring
Prometheus scrapes backend and catalog `/metrics` every 15 s (ServiceMonitor) plus node,
pod and Kubernetes-object metrics; 2 days kept. `/metrics` is blocked from the internet (404).
- Grafana: SSH tunnel with port 3000, then http://localhost:3000, user `admin`, password:
  `kubectl -n monitoring get secret grafana-admin -o jsonpath='{.data.admin-password}' | base64 -d; echo`
- On tools, the `grafana-forward` user service keeps the port-forward running.
- Dashboards: **Store overview** (request rate, 5xx %, p50/p95 latency, status codes, pod
  and node CPU/memory, ready pods); **Kubernetes / Compute Resources / Namespace (Pods)**
  with namespace `store`; **Node Exporter / Nodes**. "From limits" panels show data only for
  namespaces with limits (`store`).

### 5.8 HTTPS
cert-manager gets a Let's Encrypt certificate (HTTP-01 challenge through Traefik) and renews it
~30 days before expiry. HTTP and the bare IP redirect (301) to `https://51-21-89-244.sslip.io`.
Security headers: HSTS, X-Frame-Options DENY, nosniff, referrer policy.

---

## 6. Problems found and how we solved them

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
| 21 | Grafana page kept loading through the SSH tunnel | Nothing listened on port 3000 on tools: the `kubectl port-forward` was not running, so the tunnel accepted the connection but never answered | Always-on `grafana-forward` service on tools (see `k8s/monitoring/README.md`) |
| 22 | Teammate's autoscaling (HPA) change would have reset every service to 1 replica on deploy, and could not fit 5 replicas per service on the node | `kubectl apply` deletes a field removed from the manifest (`replicas`), and 2 vCPU cannot hold 15 pods plus rolling-update surge | Removed `replicas` from the stored last-applied config before deploying, max 4 replicas, frontend no longer waits for the APIs |
| 23 | Grafana "CPU/Memory Utilisation (from limits)" showed No data | Dashboard opened on namespace `cert-manager`, which has no limits | Select namespace `store` |

---

## 7. Known limits (accepted)

- **Single node**: app is one server; a server failure means downtime until `rebuild-app.sh` (~30 min). Multi-node would cost more. Autoscaling adds pods, not servers.
- **Debian OS CVEs** in the Python base images with no fix released yet; each build installs fixes as they appear.
- **11 dev-only npm advisories** (build tools, not shipped); need the Angular 21 upgrade.
- **Let's Encrypt limit**: 5 identical certificates per week; use `letsencrypt-staging` for frequent rebuild tests.
- **MySQL** is a single pod with default container security settings (changing them restarts the database).
- **Payments** are a sandbox (`card_sandbox`/`cash`); no real payment provider.

---

## 8. How to present the project

### 8.1 Suggested split (one part per team member)

| Part | Topic | Shows |
|---|---|---|
| 1 | The app and the goal | Live site, features, architecture diagram |
| 2 | Infrastructure as code | Terraform + Ansible, the security group, the rebuild script |
| 3 | CI/CD | Jenkinsfile stages, a live push, rollback on failure |
| 4 | Kubernetes | Zero-downtime rollout, probes, autoscaling demo, hardening |
| 5 | Security and monitoring | HTTPS, secrets, scans, Grafana dashboards, the problems we solved |

### 8.2 Slide outline (12-14 slides, about 15 minutes)

1. **Title**: project name, team, live URL.
2. **The problem**: manual deployments are slow, risky and cause downtime.
3. **The app**: EventPlanner in one screenshot; three services + MySQL.
4. **Architecture**: the diagram from section 1.
5. **Tools and why**: the table from section 2, one line each.
6. **Infrastructure as code**: Terraform (server, firewall, fixed IP) → Ansible (hardening, k3s); "rebuild in one command".
7. **CI/CD pipeline**: the 7 stages as a strip; the schema test story (problem 5) as the "why tests matter" example.
8. **Kubernetes**: rolling update with `maxUnavailable: 0`, probes, PDBs, HPA 2-4 pods.
9. **Security**: HTTPS, random secrets, non-root read-only containers, closed ports, Trivy before/after (1 critical + 26 high → 0 in the frontend image).
10. **Monitoring**: Grafana screenshot of Store overview + pod CPU during the load test.
11. **Live demo** (section 8.3).
12. **Problems we solved**: pick 4-5 from section 6 (5, 6, 7, 16, 22 tell the best stories).
13. **Limits and next steps**: single node → multi-node/EKS, real payments, Angular 21, alerting.
14. **Questions**.

### 8.3 Live demo script (about 5 minutes)

Before starting, open these tabs: the site, Jenkins (localhost:8080), Grafana Store overview
(localhost:3000), Grafana Namespace (Pods) with `namespace=store`, and a terminal on tools.

1. **HTTPS**: open `http://51.21.89.244`; it redirects to `https://51-21-89-244.sslip.io` with a padlock.
2. **Change**: edit a visible text in the frontend (e.g. a heading), commit, push to `deploy`.
3. **Pipeline**: in Jenkins open the new build (it starts within 2 minutes) and narrate the stages.
4. **No downtime**: while "Deploy to k3s" runs, on tools:
   `watch -n1 kubectl -n store get pods`
   New pods appear, become Ready, then old ones go; keep refreshing the site: it never fails.
5. **Result**: the change is live; the smoke test lines at the end of the Jenkins log.
6. **Autoscaling**: `scripts/hpa-demo.sh 180` on tools; replicas go from 2 up (to 4); show the new pods in Grafana Namespace (Pods).
7. **Monitoring**: Store overview shows the request rate and latency of the traffic just made.

Optional: show a rollback by pushing a frontend change that breaks the readiness probe in a
test branch first; only do this if it was rehearsed.

### 8.4 Before the day

- [ ] Run `scripts/hpa-demo.sh` once (not yet tested; if replicas stay at 2, use `WORKERS=16`).
- [ ] Rehearse the full demo once; time it.
- [ ] Record the backup video of the full demo (screen recording of steps 1-7). If the live demo fails, play it.
- [ ] Take screenshots for the slides: site, Jenkins stage view, Grafana dashboards, `kubectl get pods,hpa`.
- [ ] Check the certificate: `kubectl -n store get certificate` (READY True).
- [ ] Check `main` contains `deploy` (graders see `main` first).
- [ ] Do the Stage 8 rebuild rehearsal (section 5.4) at least one day before, not on the day.

### 8.5 Likely questions

| Question | Short answer |
|---|---|
| Why k3s and not EKS? | Same Kubernetes API, fits one server; EKS control plane alone costs $0.10/h. |
| Why Docker Hub and not ECR? | Free, and our AWS account may block the IAM roles ECR needs. |
| Why does Jenkins poll instead of a webhook? | Jenkins is not public (SSH tunnel only), so GitHub cannot reach it. |
| What if a deploy is broken? | Readiness probes keep the old pods serving; the pipeline rolls every service back and fails. |
| Where are the passwords? | Random, only in Kubernetes Secrets (encrypted at rest) and Jenkins credentials; never in git. |
| What if the server dies? | Nightly backups on tools; `terraform apply` + `scripts/rebuild-app.sh` restores everything. |
| Does autoscaling add servers? | No, pods on the one node (2-4 per service); adding nodes is the next step. |
| How is HTTPS free without a domain? | sslip.io resolves the name to our IP; Let's Encrypt issues for it; cert-manager renews it. |
| How do you know the database schema works? | The pipeline builds a throwaway MySQL from `database/init` on every build and checks all 18 tables. |
