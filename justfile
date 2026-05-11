# config-backup — local dev recipes
# Usage: just <recipe>
# Run from ~/development/config-backup/

cluster   := env("CLUSTER", "kind")
namespace := "config-backup"

# Show available recipes
default:
    @just --list

# Apply all manifests to the cluster (no image build needed — uses rclone/rclone:latest)
deploy:
    kubectl apply -f k8s/ --context "kind-{{cluster}}"
    echo "✓ config-backup deployed."

# Create or update the Kubernetes Secrets from .env and gcs-key.json
# Two secrets are used because kubectl does not allow --from-env-file and --from-file together:
#   config-backup-env     — rclone env vars + bucket name (envFrom in CronJob)
#   config-backup-gcs-key — gcs-key.json file (volume mount in CronJob)
secret:
    #!/usr/bin/env bash
    set -euo pipefail
    if [ ! -f .env ]; then
        echo "✗ .env not found. Copy .env.example to .env and fill in your values." >&2; exit 1
    fi
    if [ ! -f gcs-key.json ]; then
        echo "✗ gcs-key.json not found. Download your GCS service account key and place it here." >&2; exit 1
    fi
    kubectl create secret generic config-backup-env \
        --from-env-file=.env \
        -n "{{namespace}}" \
        --context "kind-{{cluster}}" \
        --dry-run=client -o yaml | kubectl apply -f - --context "kind-{{cluster}}"
    echo "✓ Secret config-backup-env created/updated."
    kubectl create secret generic config-backup-gcs-key \
        --from-file=gcs-key.json=./gcs-key.json \
        -n "{{namespace}}" \
        --context "kind-{{cluster}}" \
        --dry-run=client -o yaml | kubectl apply -f - --context "kind-{{cluster}}"
    echo "✓ Secret config-backup-gcs-key created/updated."

# Trigger an immediate backup job (does not wait for the cron schedule)
run-now:
    #!/usr/bin/env bash
    set -euo pipefail
    JOB_NAME="config-backup-manual-$(date +%s)"
    kubectl create job --from=cronjob/config-backup "$JOB_NAME" \
        -n "{{namespace}}" --context "kind-{{cluster}}"
    echo "✓ Job $JOB_NAME created. Run 'just logs' to follow progress."

# Stream logs from the most recently created backup job pod
logs:
    #!/usr/bin/env bash
    set -euo pipefail
    POD=$(kubectl get pod -n "{{namespace}}" --context "kind-{{cluster}}" \
        --sort-by='.metadata.creationTimestamp' \
        -o jsonpath='{.items[-1].metadata.name}' 2>/dev/null)
    if [ -z "$POD" ]; then
        echo "✗ No pods found in namespace {{namespace}}." >&2; exit 1
    fi
    echo "=> Streaming logs from pod: $POD"
    kubectl logs -n "{{namespace}}" --context "kind-{{cluster}}" --follow "$POD"

# Remove all config-backup resources from the cluster
teardown:
    kubectl delete -f k8s/ --context "kind-{{cluster}}" --ignore-not-found
    echo "✓ config-backup removed from cluster."
