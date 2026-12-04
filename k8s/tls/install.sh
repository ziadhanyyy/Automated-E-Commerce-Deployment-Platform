#!/usr/bin/env bash
# Install cert-manager and the Let's Encrypt issuers. Run on the tools server after k8s/apply.sh.
# The certificate itself is requested by the "frontend" ingress (k8s/ingress.yaml) and renewed
# automatically ~30 days before it expires.
set -euo pipefail
cd "$(dirname "$0")"

helm repo add jetstack https://charts.jetstack.io >/dev/null 2>&1 || true
helm repo update jetstack >/dev/null
helm upgrade --install cert-manager jetstack/cert-manager --version v1.21.3 \
  --namespace cert-manager --create-namespace \
  --set crds.enabled=true \
  --set resources.requests.cpu=10m --set resources.requests.memory=64Mi \
  --set webhook.resources.requests.cpu=10m --set webhook.resources.requests.memory=32Mi \
  --set cainjector.resources.requests.cpu=10m --set cainjector.resources.requests.memory=64Mi \
  --wait

kubectl apply -f issuers.yaml
# Re-apply the ingress so cert-manager sees it (no-op if nothing changed).
kubectl apply -k ..
kubectl -n store wait certificate/store-tls --for=condition=Ready --timeout=5m
kubectl -n store get certificate store-tls
