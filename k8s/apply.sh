#!/usr/bin/env bash
# Apply the store to the cluster. Run from the repo root on tools:  k8s/apply.sh
set -euo pipefail
cd "$(dirname "$0")/.."

kubectl apply -f k8s/namespace.yaml

if ! kubectl -n store get secret store-secrets >/dev/null 2>&1; then
  echo "Secret store-secrets is missing. Create it first (see k8s/README.md)." >&2
  exit 1
fi

# SQL files from database/init -> ConfigMap (used by MySQL on first start only)
kubectl -n store create configmap mysql-init --from-file=database/init \
  --dry-run=client -o yaml | kubectl apply -f -

kubectl apply -k k8s/
kubectl -n store rollout status statefulset/mysql --timeout=5m
for d in backend catalog frontend; do
  kubectl -n store rollout status deployment/$d --timeout=5m
done
# Replace the seeded admin123 password with the one in store-secrets (generated if missing)
scripts/set-admin-password.sh
kubectl -n store get pods,svc,ingress
