#!/usr/bin/env bash
# NII retirement - ordered, guarded, and deliberately manual.
#
# This script does NOT delete anything unless every gate passes AND the operator
# passes --execute. Run it first with no arguments to see the plan.
#
#   ./retire-nii.sh                 # dry run: prints what would happen
#   ./retire-nii.sh --execute       # performs steps 1-10 (never the namespace)
set -euo pipefail

EXECUTE=0
[ "${1:-}" = "--execute" ] && EXECUTE=1

NS=nii
say() { printf '\n== %s\n' "$*"; }
run() {
  if [ "$EXECUTE" -eq 1 ]; then
    echo "   \$ $*"
    "$@"
  else
    echo "   [dry-run] $*"
  fi
}

say "preflight"
kubectl version --client >/dev/null
CTX="$(kubectl config current-context)"
echo "   context: $CTX"
read -r -p "   Type the context name to confirm: " CONFIRM_CTX
[ "$CONFIRM_CTX" = "$CTX" ] || { echo "context mismatch - aborting" >&2; exit 1; }

if [ "$EXECUTE" -eq 1 ]; then
  [ "${NII_BACKUP_VERIFIED:-}" = "yes" ] || {
    echo "refusing to execute: export NII_BACKUP_VERIFIED=yes after restoring the dump" >&2; exit 1; }
  [ "${NII_MONITORING_VERIFIED:-}" = "yes" ] || {
    echo "refusing to execute: export NII_MONITORING_VERIFIED=yes after verifying marafis-monitoring" >&2; exit 1; }
fi

say "0. confirm monitoring replacement is healthy"
kubectl -n monitoring get pods
kubectl -n monitoring get pvc
echo "   grafana.marafis.com must still be answering (old instance owns the hostname)"

say "1. disable auto-sync (CRITICAL: selfHeal recreates anything you delete)"
run kubectl -n argocd patch application nii-infrastructure --type merge -p '{"spec":{"syncPolicy":{"automated":null}}}'
run kubectl -n argocd patch application nii-strimzi-operator --type merge -p '{"spec":{"syncPolicy":{"automated":null}}}'

say "2. scale producers to zero"
run kubectl -n "$NS" scale deployment alert-simulator --replicas=0
run kubectl -n "$NS" scale deployment alert-consumer --replicas=0

say "3. delete stateless NII workloads (no persistent data)"
for d in nii-ollama nii-qdrant nii-redis; do
  run kubectl -n "$NS" delete deployment "$d" --ignore-not-found
done

say "4. delete Kafka topics then the cluster CR (operator removes brokers)"
for t in network-alerts processed-incidents alerts-dead-letter; do
  run kubectl -n "$NS" delete kafkatopic "$t" --ignore-not-found
done
run kubectl -n "$NS" delete kafka kafka-cluster --ignore-not-found

say "5. delete PostgreSQL workload - PVC and data remain"
run kubectl -n "$NS" delete statefulset nii-postgresql --ignore-not-found
run kubectl -n "$NS" delete job nii-postgresql-init --ignore-not-found
echo "   the data PVC is deleted later, individually, after the retention decision"

say "6. delete NII-only config, secrets, services"
for s in nii-postgresql-credentials nii-qdrant-api-key; do
  run kubectl -n "$NS" delete secret "$s" --ignore-not-found
done
for c in nii-kafka-metrics; do
  run kubectl -n "$NS" delete configmap "$c" --ignore-not-found
done
# NOTE: prometheus/grafana objects are PROTECTED - they are deliberately absent here.

say "7. delete NII Applications (no finalizer: they never deleted their children anyway)"
run kubectl -n argocd delete application nii-infrastructure --ignore-not-found
run kubectl -n argocd delete application nii-strimzi-operator --ignore-not-found

say "8. list orphaned PVCs - DELETE EACH ONE EXPLICITLY, ONLY AFTER BACKUP SIGN-OFF"
kubectl -n "$NS" get pvc -o wide
echo "   Kafka PVCs survive Kafka deletion (KafkaNodePool has no deleteClaim)."

say "9. remove the bootstrap reference LAST (root-app has prune:true and will remove the Application)"
echo "   edit infra/argocd/nii-bootstrap.yaml out of the repository, commit, let root-app prune"

say "10. cluster-scoped cleanup - only when no Kafka CR remains"
if kubectl get crd kafkas.kafka.strimzi.io >/dev/null 2>&1; then
  if kubectl get kafka -A --no-headers 2>/dev/null | grep -q .; then
    echo "   REFUSING: Kafka CRs still exist; deleting Strimzi CRDs would cascade and hang"
  else
    run kubectl -n kube-system delete daemonset nii-node-labeler --ignore-not-found
    run kubectl -n kube-system delete serviceaccount node-labeler-sa --ignore-not-found
    run kubectl delete clusterrolebinding node-labeler-crb --ignore-not-found
    echo "   node labels nii/role are intentionally LEFT IN PLACE"
  fi
else
  echo "   Strimzi CRDs already gone"
fi

say "11. namespace - MANUAL, only after the monitoring cutover is complete"
echo "   kubectl -n $NS get all        # must show only Prometheus/Grafana"
echo "   kubectl -n argocd get applications | grep -i nii   # must be empty"

say "12. verify protected services"
kubectl -n website get pods,pvc
kubectl -n ingress-nginx get pods
for u in https://marafis.com https://cms.marafis.com https://webmail.marafis.com https://grafana.marafis.com; do
  printf '   %-32s ' "$u"; curl -s -o /dev/null -w '%{http_code}\n' -I "$u" || echo "FAILED"
done
echo
echo "done. NII workloads retired; monitoring and protected services must be untouched."