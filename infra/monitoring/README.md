# Monitoring

Replacement for the Prometheus/Grafana stack that currently lives inside the **`nii`**
namespace. Monitoring is shared infrastructure - it scrapes the website, Strapi, the mail host and
every annotated pod - so it has to survive NII retirement untouched.

## What changed from the NII stack

| Aspect | NII (namespace `nii`) | Here (namespace `monitoring`) |
|---|---|---|
| Namespace | `nii` (retired) | `monitoring` (independent) |
| Images | `prom/prometheus:latest`, `grafana/grafana:latest` | pinned `v2.54.1` / `11.3.0` |
| Static scrape targets | `postgresql.nii.svc`, `qdrant.nii.svc`, `redis.nii.svc`, `ollama.nii.svc` - **none of these hostnames ever resolved** | removed; node/cadvisor discovery + annotation-based pod and service discovery |
| Alerts | incl. `KafkaBrokerDown` (`< 3` against a 2-broker cluster), `OllamaDown` (target never resolvable) - permanently firing | generic target-down and memory-pressure rules only |
| Grafana admin password | **plaintext in git** | `grafana-admin` Secret, created out of band |
| `GF_SERVER_ROOT_URL` | `http://grafana.marafis.com` (wrong scheme behind TLS) | `https://grafana.marafis.com` |
| Prometheus retention / PVC | 15d / 20Gi | 7d / 10Gi (halved while both stacks exist; raise after cutover) |
| Ingress | active | **not applied** - see `cutover/grafana-ingress.yaml` |

Kafka/Redis/Qdrant dashboards were not carried over: those components are being retired, so the
panels would have no data source. Two fresh dashboards are provisioned instead.

## Migration and cutover

The two stacks can run side by side: different namespace, different Service names, different PVCs,
different cluster RBAC names. No DNS change is required because `grafana.marafis.com` already
resolves to `94.130.107.251`.

```
Phase 1  Argo CD syncs marafis-monitoring (wave 6)
         -> new Prometheus scrapes nodes/pods; new Grafana serves in-cluster only
         -> VERIFY: kubectl -n monitoring port-forward svc/grafana 3000:3000, open dashboards

Phase 2  Delete the NII Ingress `grafana` in namespace `nii` (it owns the public hostname)
         -> VERIFY: https://grafana.marafis.com no longer served by the old instance

Phase 3  Move cutover/grafana-ingress.yaml to infra/monitoring/grafana-ingress.yaml and commit
         -> Argo CD applies it; the new Grafana takes over grafana.marafis.com
         -> VERIFY: login with the new admin credentials, dashboards load

Phase 4  After NII retirement, raise retention to 15d and the PVC to 20Gi if required
```

Prometheus history is **not** migrated: `local-path` volumes are node-pinned and a PV cannot move
between namespaces. Losing historical series is the accepted cost of leaving NII; the old PVC stays
untouched (and untouched-by-Argo) until the NII retirement step deletes it deliberately.

## Prerequisites

```bash
kubectl -n monitoring create secret generic grafana-admin \
  --from-literal=admin-user=admin \
  --from-literal=admin-password="$(openssl rand -base64 24)"

# only for the cutover ingress (basic auth at the edge)
kubectl -n monitoring create secret generic grafana-basic-auth \
  --from-literal=auth="$(htpasswd -nb admin '<password>')"
```