# marafis-infra — Instructions

This repository is the GitOps control plane for the Marafis k3s cluster. Argo CD runs an
app-of-apps: `infra/bootstrap/root-app.yaml` discovers the Applications in `infra/argocd/`, and
each Application deploys one directory of manifests. Code lives in the owning repositories; this
repository holds the manifests that deploy it.

Read `infra/README.md` first: it holds the authoritative Application table, sync waves, manifest
conventions and the list of non-managed directories. Do not re-derive them.

## Mandatory rules

- All Kubernetes deployments must go through the established GitOps workflow.
- Never use SSH, `kubectl`, kubeconfig or direct Kubernetes API access unless explicitly
  authorized for a specific task.
- Never deploy directly.
- Never sync Argo CD applications.
- Never modify live infrastructure.
- Preserve existing applications and services unless retirement is explicitly approved.
- Never delete PVCs, namespaces, databases or persistent data without explicit approval.
- Treat NII retirement as a separate, controlled operation.
- Keep Marafis Social infrastructure isolated from NII.
- Do not reuse NII credentials, databases, manifests or application resources.
- Preserve secret separation and least privilege.
- Review Argo CD paths, automated sync and pruning settings before recommending merges.
- Never assume that pushing a feature branch deploys it.
- Do not introduce image tags that are mutable when immutable digests are required.
- Document deployment prerequisites and rollback procedures.

## Repository conventions (from `infra/README.md`)

- One Argo CD Application per component, added under `infra/argocd/`; `root-app` discovers it, so
  no bootstrap change is needed.
- `prune: false` for anything stateful — with `prune: true`, removing a PVC manifest deletes the
  volume. This is why the NII applications are hard to retire.
- Sync waves encode order: negative before the ingress/TLS chain, `0–4` the application stack, `6`
  monitoring, `10+` application platforms, `100` external bootstraps.
- Ingresses contain rules only, no `tls:` block; ingress-nginx serves the shared wildcard
  certificate. Never name a `secretName` that no Certificate creates.
- Pin every image; no `:latest`, no floating `edge` tag.
- No secrets in git: workloads reference a Kubernetes Secret by name, created out of band and
  documented in the owning repository's `docs/SECRETS.md`.
- New namespaces set `pod-security.kubernetes.io/enforce: restricted`; workloads declare
  `runAsNonRoot`, `seccompProfile` and `drop: [ALL]`.

## Non-managed paths — never treat as deployable

- `infra/nii-retirement/` — retirement procedure and scripts, outside every Application path.
- `infra/monitoring/cutover/` — Grafana ingress for the monitoring cutover; inert until promoted
  (Argo CD directory sources are non-recursive).
- `infra/host-services/` — the mail server runs on the host via Docker Compose, not in Kubernetes.
- `infra/bootstrap/root-app.yaml` — the one-time bootstrap, already applied. Do not re-apply it
  and do not use it as a precedent for `kubectl`.

## NII retirement

Status: prepared, not executed. It is an explicit, ordered, live operation, not a pull request.
Before touching anything NII-related, read `infra/nii-retirement/README.md` in full.

- Do not run `scripts/retire-nii.sh` or `scripts/backup-nii.sh` without explicit approval.
- Hard preconditions: monitoring cutover verified, `incident_db` backed up and restore-tested,
  retention decision recorded, cluster context confirmed.
- Never delete the `nii` namespace, the NII Prometheus/Grafana resources, the `website` /
  `ingress-nginx` / `argocd` / `cert-manager` / `metallb-system` namespaces, the `postgres`
  StatefulSet or PVC in `website`, `wildcard-tls`, the ClusterIssuer, the Cloud DNS secret, the
  mail certificates or `mailserver-cert-sync`.
- Never delete PVCs, namespaces or persistent data implicitly; the script lists orphaned Kafka
  PVCs but does not remove them.

## Social platform infrastructure

`infra/social/` (namespace `social`) and `infra/social-ollama/` deploy `marafis-social`. Keep them
isolated from all NII resources: separate namespace, separate database, separate secrets, no
shared credentials or manifests. Application-level policy belongs in `marafis-social/AGENTS.md`.

## Change process

1. Inspect `git status` and the current branch; never work on `main`.
2. Read `infra/README.md` and the affected Application and component directory.
3. Check the Application's `path`, `syncPolicy`, `automated.selfHeal` and `prune` before
   recommending a merge, and state what would actually change in the cluster.
4. Prefer `git diff` over rereading manifests.
5. Report prerequisites and rollback (revert the commit, let Argo CD converge) — never `kubectl`.
6. Do not commit, push, merge, sync or deploy without explicit approval.
