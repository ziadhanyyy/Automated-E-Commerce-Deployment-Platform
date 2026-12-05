#!/usr/bin/env bash
# Autoscaling demo: send internal load at the backend and watch the HPA add pods (2 -> up to 4).
# Run on tools:  scripts/hpa-demo.sh [seconds]      (default 180)
# Traffic stays inside the cluster (backend:8000/health/ready, which also queries MySQL);
# the load pod is deleted at the end. Pods scale back to 2 about 5 minutes after the load stops.
# Not yet tested: run once before presenting; if replicas stay at 2, raise WORKERS (e.g. 16).
set -euo pipefail
SECS=${1:-180}
WORKERS=${WORKERS:-8}
cleanup() { kubectl -n store delete pod hpa-load --now --ignore-not-found >/dev/null; }
trap cleanup EXIT

kubectl -n store run hpa-load --image=busybox:1.36 --restart=Never --overrides="$(cat <<JSON
{"spec":{"securityContext":{"runAsNonRoot":true,"runAsUser":100,"seccompProfile":{"type":"RuntimeDefault"}},
 "containers":[{"name":"hpa-load","image":"busybox:1.36",
  "command":["sh","-c","for i in \$(seq 1 $WORKERS); do (while true; do wget -q -O /dev/null http://backend:8000/health/ready; done) & done; sleep $SECS"],
  "securityContext":{"allowPrivilegeEscalation":false,"readOnlyRootFilesystem":true,"capabilities":{"drop":["ALL"]}},
  "resources":{"requests":{"cpu":"50m","memory":"16Mi"},"limits":{"cpu":"500m","memory":"64Mi"}}}]}}
JSON
)" >/dev/null
echo "Load running for ${SECS}s with $WORKERS workers. Watching the backend autoscaler (Ctrl+C stops and cleans up):"
end=$((SECONDS + SECS))
while [ $SECONDS -lt $end ]; do
  kubectl -n store get hpa backend-hpa --no-headers | awk -v t="$(date +%T)" '{print t, "cpu", $4, " replicas", $7}'
  sleep 10
done
kubectl -n store get pods -l app=backend
