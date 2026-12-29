## One-time bootstrap
`kubectl apply -f bootstrap/root-app.yaml` 
1. [x] That's the last kubectl apply you'll ever run for this cluster.
 
## What Happens Next (Automatically)
ArgoCD picks up root-app.yaml
- └─► reads argocd/ folder
- └─► Wave 0: deploys MetalLB
- └─► Wave 1: deploys IP Pool + cert-manager (parallel)
- └─► Wave 2: deploys ingress-nginx → gets IP 94.130.107.251
- └─► Wave 3: deploys ClusterIssuer + triggers wildcard cert DNS01 challenge
- └─► cert-manager writes TXT record to Cloud DNS
- └─► Let's Encrypt validates → issues *.marafis.com + marafis.com
- └─► Secret wildcard-tls created in ingress-nginx namespace
- └─► Wave 4: deploys website → live at marafis.com with HTTPS ✅

## Verify cert issuance
``
kubectl get certificate -n ingress-nginx
``
``
kubectl describe certificate wildcard-tls -n ingress-nginx
``
 Look for: Status: True, Reason: Ready

## Adding a New App in the Future

1. Create your app folder
`mkdir myapp/`
// deployment.yaml + service.yaml + ingress.yaml (rules only, no tls:)

 2. Create one ArgoCD app file
`cp argocd/website-app.yaml argocd/myapp-app.yaml`
 Edit: name, path, namespace

 3. Push
`git push`

 Done. HTTPS at myapp.marafis.com in ~60 seconds.`


# newapp/ingress.yaml — this is ALL you need for HTTPS
spec:
ingressClassName: nginx
rules:
- host: app1.marafis.com   # HTTPS automatic, no tls: block needed
---

# Applications managed by this repository

| Argo CD Application | Wave | Manifests | Namespace | prune | Notes |
|---|---|---|---|---|---|
| `root-app` | - | `infra/argocd` | argocd | **true** | prunes Application objects, never workloads |
| `metallb` | -3 | Helm 0.14.9 | metallb-system | true | |
| `ip-pool` | -2 | `infra/metallb` | metallb-system | true | |
| `cert-manager` | -2 | Helm v1.14.5 | cert-manager | true | |
| `ingress-nginx` | -1 | Helm 4.15.1 | ingress-nginx | true | `default-ssl-certificate` = `ingress-nginx/wildcard-tls` |
| `cluster-issuer` | -1 | `infra/cluster-issuer` | cert-manager | true | Cloud DNS DNS01 |
| `postgres` | 0 | `infra/postgres` | website | true | Strapi database |
| `strapi` | 2 | `infra/strapi` | website | true | |
| `wildcard-cert` | 3 | `infra/wildcard-cert` | ingress-nginx | true | also mail cert sync |
| `website` | 4 | `infra/frontend` | website | true | |
| `roundcube-app` | 4 | `infra/email-ui-roundcube` | website | true | |
| `marafis-monitoring` | **6** | `infra/monitoring` | **monitoring** | **false** | Prometheus + Grafana (replaces the NII-hosted stack) |
| `marafis-social` | **10** | `infra/social` | **social** | **false** | n8n, PostgreSQL, SVG renderer |
| `marafis-social-ollama` | **12** | `infra/social-ollama` | social | **false** | optional local LLM |
| `coinpilot` | **14** | `infra/coinpilot` | **coinpilot** | **false** | monitor/dashboard/trader + isolated PostgreSQL; no public ingress; trader gate off until cutover |
| `nii-bootstrap` | 100 | NII repo | argocd | false | **being retired** - see `infra/nii-retirement/` |

## Conventions for new applications

1. **Manifests live here; code lives in its own repository.** `marafis-social` keeps application
   source and workflows; this repository keeps the manifests that deploy it (matching how `strapi`
   and `website` already work).
2. **One Application per component**, added to `infra/argocd/` - `root-app` discovers it
   automatically, so no bootstrap change is needed.
3. **`prune: false` for anything stateful.** With `prune: true`, deleting a PVC manifest from git
   deletes the volume. This is what makes the NII applications hard to retire.
4. **`sync-wave` numbers** encode order: negative before the ingress/TLS chain, `0-4` application
   stack, `6` monitoring, `10+` application platforms, `100` external bootstraps.
5. **Ingress: rules only, no `tls:` block** - ingress-nginx serves the shared wildcard certificate.
   Never specify a `secretName` that no Certificate creates.
6. **Pin every image.** No `:latest` in any manifest added from now on.
7. **No secrets in git.** Workloads reference a Kubernetes Secret by name; the Secret is created out
   of band and documented in the owning repository's `docs/SECRETS.md`.
8. **Pod Security**: new namespaces set `pod-security.kubernetes.io/enforce: restricted`, and every
   workload must declare `runAsNonRoot`, `seccompProfile` and `drop: [ALL]`.

## Non-managed directories

- `infra/nii-retirement/` - retirement procedure and scripts. **Not applied by Argo CD** (outside
  every Application path).
- `infra/monitoring/cutover/` - the Grafana ingress for the monitoring cutover. Not applied:
  Argo CD's directory source is non-recursive, so subdirectories are inert until promoted.
- `infra/host-services/` - the mail server runs on the host via Docker Compose, not in Kubernetes.
