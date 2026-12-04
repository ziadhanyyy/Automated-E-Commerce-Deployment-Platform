#!/usr/bin/env bash
# Everything after "terraform apply" in one command (Stage 8 rehearsal / disaster recovery).
# Run on the tools server from the repo root:
#     scripts/rebuild-app.sh <app_private_ip from terraform output>
# Before destroying app, take a fresh backup:  scripts/db-backup.sh
#
# Steps (each is safe to run again, so after a failure just fix it and rerun):
#   1 inventory + SSH host key   2 Ansible (base + k3s, writes ~/.kube/config)
#   3 secrets + store (k8s/apply.sh)   4 restore newest backup from ~/backups
#   5 HTTPS (cert-manager)   6 Prometheus + Grafana   7 Jenkins credential k3s-kubeconfig
# Afterwards, push any commit to "deploy" (or press Build Now): Jenkins deploys to the new server.
set -euo pipefail
cd "$(dirname "$0")/.."
IP=${1:?usage: $0 <app_private_ip> [--no-restore]}
RESTORE=yes; [ "${2:-}" = --no-restore ] && RESTORE=no
step() { printf '\n=== %s ===\n' "$*"; }

if [ "$RESTORE" = yes ]; then
  latest=$(ls -1t ~/backups/store-db-*.sql.gz 2>/dev/null | head -1 || true)
  [ -n "$latest" ] || { echo "No backup in ~/backups. Run with --no-restore to start empty." >&2; exit 1; }
  echo "Will restore: $latest"
fi

step "1/7 Inventory and SSH host key for $IP"
sed -i -E "s/^(app ansible_host=)[0-9.]+/\1$IP/" ansible/inventory.ini
grep '^app ' ansible/inventory.ini
ssh-keygen -R "$IP" >/dev/null 2>&1 || true      # a reused IP would have the old server's key
for i in $(seq 1 60); do
  timeout 3 bash -c "</dev/tcp/$IP/22" 2>/dev/null && break
  [ "$i" = 1 ] && echo "Waiting for SSH on $IP..."
  sleep 5
done

step "2/7 Ansible: base setup + k3s"
(cd ansible && ansible-playbook site.yml)
kubectl get nodes

step "3/7 Secrets and the store"
kubectl create namespace store --dry-run=client -o yaml | kubectl apply -f - >/dev/null
if ! kubectl -n store get secret store-secrets >/dev/null 2>&1; then
  kubectl -n store create secret generic store-secrets \
    --from-literal=mysql-root-password="$(openssl rand -hex 24)" \
    --from-literal=mysql-password="$(openssl rand -hex 24)" \
    --from-literal=secret-key="$(openssl rand -hex 32)" >/dev/null
  echo "Created secret store-secrets (random values)."
fi
k8s/apply.sh

if [ "$RESTORE" = yes ]; then
  step "4/7 Restore the newest backup"
  echo yes | scripts/db-restore.sh latest
  scripts/set-admin-password.sh   # the backup holds the old admin hash: set it from the new secret
else
  step "4/7 Restore skipped (--no-restore)"
fi

step "5/7 HTTPS: cert-manager + Let's Encrypt"
k8s/tls/install.sh

step "6/7 Prometheus + Grafana"
k8s/monitoring/install.sh

step "7/7 Jenkins credential k3s-kubeconfig"
scripts/jenkins-update-kubeconfig.sh

step "Done"
host=$(kubectl -n store get ingress frontend -o jsonpath='{.spec.tls[0].hosts[0]}')
curl -s -o /dev/null -w "https://$host/ -> %{http_code}\n" --max-time 10 "https://$host/" || true
echo "Now push a commit to deploy (or Build Now in Jenkins) to prove the pipeline deploys to the new server."
