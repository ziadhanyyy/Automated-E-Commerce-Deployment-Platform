# Monitoring: Prometheus + Grafana (namespace `monitoring`)

kube-prometheus-stack, sized for the single k3s node: Alertmanager off, 2 days of data
(max 3 GB), small resource requests. Grafana is **not public** (ClusterIP).

| File | What |
|---|---|
| `values.yaml` | Helm values for the chart |
| `servicemonitors.yaml` | Prometheus scrapes `/metrics` on backend and catalog |
| `dashboard.yaml` | Grafana dashboard "Store overview": request rate, 5xx rate, latency, pods, node |
| `install.sh` | Installs/upgrades everything (safe to run again) |

## Install / upgrade (on tools)
```
k8s/monitoring/install.sh
```

## Open Grafana
On tools:
```
kubectl -n monitoring port-forward svc/monitoring-grafana 3000:80
```
Then open http://localhost:3000 on your PC (your SSH tunnel forwards port 3000).
User `admin`; password:
```
kubectl -n monitoring get secret grafana-admin -o jsonpath='{.data.admin-password}' | base64 -d; echo
```
Dashboards: **Store overview** (the app), plus the chart's built-in ones such as
*Node Exporter / Nodes* and *Kubernetes / Compute Resources / Namespace (Pods)*.

## /metrics
Both FastAPI services expose `/metrics` (prometheus-fastapi-instrumentator). Health probes
are not counted. The public site returns 404 for `/api/metrics` and `/catalog-api/metrics`.
