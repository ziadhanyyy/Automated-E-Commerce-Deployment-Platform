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
pushes `DOCKERHUB_USER/store-<service>:<build number>` (and `:latest`), runs
`kubectl set image`, waits for the rollouts and checks the site returns HTTP 200.
Run `k8s/apply.sh` once before the first Jenkins deploy so the Deployments exist.

## Zero-downtime updates
Deployments use 2 replicas, RollingUpdate (maxUnavailable 0, maxSurge 1), readiness
probes on /health/ready, a 10 s preStop pause and PodDisruptionBudgets. A new version
receives traffic only after it is ready; Jenkins rolls back automatically if it never is.

## Backups (stored on tools in ~/backups, survive destroying app)
- Back up:  `scripts/db-backup.sh`
- Restore:  `scripts/db-restore.sh latest`
- Daily at 02:00 UTC (crontab -e on tools):
  `0 2 * * * cd $HOME/work/Automated-E-Commerce-Deployment-Platform && scripts/db-backup.sh >> $HOME/backups/backup.log 2>&1`
