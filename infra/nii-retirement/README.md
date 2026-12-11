# NII retirement

**Status: prepared, not executed.** Nothing in this directory is applied by Argo CD - it sits
outside every Application path (`infra/argocd`, `infra/monitoring`, `infra/social`,
`infra/social-ollama`).

## Why this is a procedure and not a commit

The two NII Argo CD Applications carry **`prune: false`** and **no `resources-finalizer`**:

- Deleting manifests from the NII repository deletes **nothing** in the cluster.
- Deleting an Application **orphans** its resources instead of removing them.
- Both Applications run **`selfHeal: true`**, so any `kubectl delete` performed while auto-sync is on
  is **recreated within seconds**.

Retirement therefore has to be an explicit, ordered, live operation. It cannot be a pull request.

## Hard preconditions

1. `marafis-monitoring` is synced and **verified** - Prometheus targets up, Grafana dashboards
   loading, `grafana.marafis.com` still answering. Monitoring is shared infrastructure and currently
   lives inside the namespace that is being retired.
2. An **`incident_db` backup exists and has been restored once into a scratch database**.
3. A data-retention decision is recorded for `incident_db` (keep / discard).
4. Cluster access is available and the context is the Marafis cluster, not a laptop cluster.

## Do NOT delete

| Resource | Reason |
|---|---|
| namespace `nii` (as a whole) | still hosts Prometheus/Grafana until the cutover is complete |
| `nii-prometheus*`, `grafana`, `nii-grafana*`, `grafana-basic-auth` | shared monitoring (PROTECTED) |
| namespace `website`, `ingress-nginx`, `argocd`, `cert-manager`, `metallb-system` | protected services and platform |
| `postgres` StatefulSet / PVC in `website` | Strapi database (PROTECTED) |
| `wildcard-tls`, `ClusterIssuer`, Cloud DNS secret | shared TLS/DNS |
| mail certificates, the `mailserver-cert-sync` CronJob | mail TLS automation |
| node labels `nii/role=*` | harmless once NII is gone; removing them can strand pods |

## Retirement order

```
0  Preflight + backup                     scripts/backup-nii.sh
1  Disable auto-sync on both NII Applications
2  Scale producers to zero (alert-simulator, alert-consumer)
3  Delete workloads: ollama, qdrant, redis, alert services
4  Delete Kafka CRs  (KafkaTopics -> Kafka), let the operator finalise brokers
5  Delete PostgreSQL workload (data stays on the PVC)
6  Delete NII-only Secrets / ConfigMaps / Services / Ingresses
7  Delete NII Applications (they have no finalizer: resources are already gone)
8  Delete orphaned PVCs individually  (Kafka PVCs survive by design - no deleteClaim)
9  Remove NII bootstrap reference from marafis-infra and let root-app prune it
10 Cluster-scoped cleanup: Strimzi CRDs/ClusterRoles, node-labeler DS/SA/CRB
11 Namespace: only after monitoring cutover is complete
12 Verify protected services
```

Steps 1-10 are scripted in `scripts/retire-nii.sh` **behind explicit confirmation gates**. Step 11
is deliberately left manual.

## Known traps encoded in the script

- **`selfHeal` resurrection**: auto-sync is disabled first, and the script waits for it to take effect.
- **Orphaned Kafka PVCs**: the `KafkaNodePool` has no `deleteClaim`, so deleting the Kafka CR leaves
  40 Gi of volumes behind. They are listed, never deleted implicitly.
- **Strimzi CRD deletion**: deleting a CRD deletes every CR of that type and can hang on finalizers.
  The script refuses to touch CRDs while a Kafka CR still exists.
- **PostSync hook Job**: `nii-postgresql-init` is an Argo hook, so it is never pruned and must be
  deleted explicitly.
- **Argo-injected namespaces**: six NII resources have no `namespace:` field and exist in `nii` only
  because of the Application destination. If anything was ever `kubectl apply`-ed by hand, check the
  `default` namespace too.

## Verification after retirement

```bash
kubectl -n website get pods          # frontend, strapi, postgres, roundcube all Running
kubectl -n website get pvc           # both PVCs Bound, unchanged
kubectl -n monitoring get pods       # prometheus + grafana Running
kubectl -n nii get all               # only monitoring remains
curl -sI https://marafis.com | head -1
curl -sI https://cms.marafis.com | head -1
curl -sI https://webmail.marafis.com | head -1
curl -sI https://grafana.marafis.com | head -1
```
Mail: send and receive a test message; confirm SMTP 25/465/587 and IMAP 143/993 still accept
connections and that `mailserver-cert-sync` still runs hourly.