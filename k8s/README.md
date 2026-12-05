# Kubernetes: the store (namespace `store`)

Run on the tools server from the repo root.

## 1. One-time: create the secret (random values, never printed or saved)
```
kubectl create namespace store --dry-run=client -o yaml | kubectl apply -f -
kubectl -n store create secret generic store-secrets \
  --from-literal=mysql-root-password="$(openssl rand -hex 24)" \
  --from-literal=mysql-password="$(openssl rand -hex 24)" \
  --from-literal=secret-key="$(openssl rand -hex 32)"
```
To restore old backups after a rebuild you do NOT need the old passwords:
the dump is loaded as root using the new secret.

## Admin login
The SQL seed creates `admin` / `admin123`; `k8s/apply.sh` replaces it at once with a random
password kept only in the Secret (`scripts/set-admin-password.sh`). Read it with:
```
kubectl -n store get secret store-secrets -o jsonpath='{.data.admin-password}' | base64 -d; echo
```

## 2. Deploy / update manifests
`k8s/apply.sh`  (needs images pushed to Docker Hub)

## 3. Jenkins deploys (one-time setup)
In Jenkins > Manage Jenkins > Credentials, add:
- `dockerhub`: Username with password (your Docker Hub user and an access token)
- `k3s-kubeconfig`: Secret file (the kubeconfig Ansible copied to `~/.kube/config` on tools)

`DEPLOY` is on by default. Each build
pushes `DOCKERHUB_USER/store-<service>:<build number>` (and `:latest`), applies `k8s/`
with that tag, waits for the rollouts (rolls back if one fails) and smoke-tests the site.
Run `k8s/apply.sh` once before the first Jenkins deploy so the Deployments exist.

## HTTPS (Let's Encrypt, no domain needed)
The site is **https://51-21-89-244.sslip.io**. sslip.io is a free public DNS name that
resolves to the IP written inside it, which is enough for a real Let's Encrypt certificate.
- `k8s/tls/install.sh` (once, after `k8s/apply.sh`): installs cert-manager and the
  `letsencrypt-staging` / `letsencrypt-prod` issuers, then waits for the certificate.
- The `frontend` ingress asks for the certificate (secret `store-tls`); cert-manager renews
  it ~30 days before it expires. Check: `kubectl -n store get certificate`
- Plain HTTP and the bare IP redirect (301) to the HTTPS name. Port 443 must be open in the
  app security group (Terraform rule `https`).
- If the Elastic IP changes, put the new name in `k8s/ingress.yaml`.
- Let's Encrypt allows 5 identical certificates per week: when rehearsing destroy/rebuild many
  times, switch the ingress annotation to `letsencrypt-staging` (browser warning, no limit).

## Zero-downtime updates
Deployments use 2 replicas, RollingUpdate (maxUnavailable 0, maxSurge 1), readiness
probes on /health/ready, a 10 s preStop pause and PodDisruptionBudgets. A new version
receives traffic only after it is ready; Jenkins rolls back automatically if it never is.

## Autoscaling (HPA) & startup ordering (`initContainers`)
- **HorizontalPodAutoscalers** (`k8s/hpa.yaml`): `backend`, `catalog`, and `frontend` scale
  between 2 and 4 replicas (fits the 2-vCPU node) at 70% average CPU utilization (`autoscaling/v2`).
  Verify with: `kubectl -n store get hpa`
- **Startup ordering (`initContainers`)**: `backend` and `catalog` wait for `mysql:3306`
  (`wait-for-mysql`) before starting. The frontend deliberately does not wait for the APIs:
  if the backend is down, the site still loads and only API calls fail.
- The Deployments have no `replicas` field: the HPA owns the count, so Jenkins deploys
  don't reset it. Watch scaling: `kubectl -n store get hpa -w`

## Backups (stored on tools in ~/backups, survive destroying app)
- Back up:  `scripts/db-backup.sh`
- Restore:  `scripts/db-restore.sh latest`
- Daily at 02:00 UTC (crontab -e on tools):
  `0 2 * * * cd $HOME/work/Automated-E-Commerce-Deployment-Platform && scripts/db-backup.sh >> $HOME/backups/backup.log 2>&1`

## Rebuild app from scratch (Stage 8 rehearsal / disaster recovery)
1. tools: `scripts/db-backup.sh` (fresh backup in ~/backups)
2. PC (WSL), in `terraform/`: `terraform destroy`, then `terraform apply`; note `app_private_ip`
   (the Elastic IP in `terraform/eip` is not touched, so the public IP and HTTPS name stay)
3. tools, repo root: `scripts/rebuild-app.sh <app_private_ip>`
   Ansible, secrets, store, restore of the newest backup, HTTPS, monitoring and the Jenkins
   credential `k3s-kubeconfig`, in one go. Safe to rerun after fixing a failed step.
4. Push any commit to `deploy` (or Build Now): the pipeline deploys to the new server.
5. Commit the updated `ansible/inventory.ini` (new private IP).
