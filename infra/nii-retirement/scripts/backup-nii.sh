#!/usr/bin/env bash
# NII backup - run BEFORE any deletion. Read-only against the cluster.
# Usage: ./backup-nii.sh [output-dir]
set -euo pipefail

OUT="${1:-./nii-backup-$(date +%Y%m%d-%H%M%S)}"
mkdir -p "$OUT"

echo "== context =="
kubectl config current-context | tee "$OUT/context.txt"

echo "== inventory =="
kubectl -n nii get all,cm,secret,pvc,jobs,kafka,kafkatopic,kafkanodepool \
  -o wide > "$OUT/nii-inventory.txt" 2>&1 || true

echo "== incident_db dump =="
POD="$(kubectl -n nii get pods -l app.kubernetes.io/name=postgresql -o jsonpath='{.items[0].metadata.name}' 2>/dev/null || true)"
if [ -z "${POD:-}" ]; then
  echo "!! no postgresql pod found in nii - locate the database pod manually before proceeding" >&2
else
  kubectl -n nii exec "$POD" -- pg_dump -U postgres -d incident_db -Fc > "$OUT/incident_db.dump"
  echo "   wrote $OUT/incident_db.dump ($(wc -c < "$OUT/incident_db.dump") bytes)"
fi

echo "== verify the dump restores =="
echo "   docker run --rm -e POSTGRES_PASSWORD=scratch -p 55432:5432 -d postgres:16.4-alpine"
echo "   pg_restore -h localhost -p 55432 -U postgres -d postgres --clean --if-exists $OUT/incident_db.dump"
echo "   Do not continue until this restore succeeds."

echo "== pvc inventory (do not delete yet) =="
kubectl -n nii get pvc -o wide | tee "$OUT/nii-pvcs.txt"

echo "done: $OUT"