#!/usr/bin/env bash
# Install or upgrade Prometheus + Grafana (kube-prometheus-stack) in the namespace "monitoring",
# then the store's ServiceMonitor and dashboard. Run on tools: k8s/monitoring/install.sh
# Safe to run again (helm upgrade --install).
set -euo pipefail
cd "$(dirname "$0")"
CHART_VERSION=94.4.1

kubectl create namespace monitoring --dry-run=client -o yaml | kubectl apply -f -

# Grafana admin password: random, kept only in this Secret (never printed or saved to a file)
if ! kubectl -n monitoring get secret grafana-admin >/dev/null 2>&1; then
  kubectl -n monitoring create secret generic grafana-admin \
    --from-literal=admin-user=admin \
    --from-literal=admin-password="$(openssl rand -hex 16)" >/dev/null
  echo "Created secret grafana-admin."
fi

helm repo add prometheus-community https://prometheus-community.github.io/helm-charts --force-update >/dev/null
helm upgrade --install monitoring prometheus-community/kube-prometheus-stack \
  --version "$CHART_VERSION" --namespace monitoring -f values.yaml --wait --timeout 10m

kubectl apply -f servicemonitors.yaml -f dashboard.yaml
kubectl -n monitoring get pods
