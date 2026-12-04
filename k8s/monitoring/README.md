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
If the page only keeps loading, the port-forward is not running (the tunnel then accepts the
connection but nothing answers). To keep it always on, install it as a service once (needs sudo):
```
mkdir -p ~/.config/systemd/user
cat > ~/.config/systemd/user/grafana-forward.service <<'UNIT'
[Unit]
Description=Grafana on 127.0.0.1:3000 for the SSH tunnel
[Service]
ExecStart=%h/.local/bin/kubectl -n monitoring port-forward --address 127.0.0.1 svc/monitoring-grafana 3000:80
Restart=always
RestartSec=5
[Install]
WantedBy=default.target
UNIT
sudo loginctl enable-linger "$USER"
systemctl --user daemon-reload && systemctl --user enable --now grafana-forward
```
User `admin`; password:
```
kubectl -n monitoring get secret grafana-admin -o jsonpath='{.data.admin-password}' | base64 -d; echo
```
Dashboards: **Store overview** (the app), plus the chart's built-in ones such as
*Node Exporter / Nodes* and *Kubernetes / Compute Resources / Namespace (Pods)*.

## /metrics
Both FastAPI services expose `/metrics` (prometheus-fastapi-instrumentator). Health probes
are not counted. The public site returns 404 for `/api/metrics` and `/catalog-api/metrics`.
