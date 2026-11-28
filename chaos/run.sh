#!/usr/bin/env bash
# Chaos experiment on the cluster:
#   1. hold a steady k6 load on the gateway,
#   2. while it runs, SIGKILL a scorer pod every 40s, kill the broker once,
#      and kill a gateway pod once,
#   3. when the load ends, run cmd/audit in-cluster to prove that nothing
#      was lost, nothing was applied twice and no alert was duplicated.
# Results go to chaos/results/<timestamp>.txt.
set -euo pipefail
cd "$(dirname "$0")/.."
NS=cardsharp
RATE=${RATE:-40}          # batches/s; x20 transactions per batch
DURATION=${DURATION:-6m}
mkdir -p chaos/results
OUT="chaos/results/$(date +%Y%m%d-%H%M%S).txt"
log() { echo "$(date +%T) $*" | tee -a "$OUT"; }

kubectl -n $NS scale deploy/cardsharp-simulator --replicas=0 >/dev/null 2>&1 || true
log "load: ${RATE} batches/s x 20 txns for ${DURATION}"
PROFILE=steady RATE=$RATE DURATION=$DURATION SUMMARY=chaos/results/k6-summary.json \
  k6 run --quiet loadtest/ingest.js > chaos/results/k6.txt 2>&1 &
K6=$!
sleep 30

kill_one() {
  local pod
  pod=$(kubectl -n "$1" get pods -l "$2" -o jsonpath='{.items[0].metadata.name}')
  kubectl -n "$1" delete pod "$pod" --grace-period=0 --force >/dev/null 2>&1
  log "SIGKILL $pod"
}

for i in 1 2 3; do kill_one $NS app.kubernetes.io/component=scorer; sleep 40; done
kill_one redpanda app=redpanda; sleep 45
kill_one $NS app.kubernetes.io/component=gateway; sleep 30
for i in 1 2; do kill_one $NS app.kubernetes.io/component=scorer; sleep 40; done

log "waiting for k6 to finish"
wait $K6 || log "k6 thresholds breached (see chaos/results/k6.txt)"
cat chaos/results/k6.txt | tee -a "$OUT"

log "auditing"
kubectl -n $NS delete job audit --ignore-not-found >/dev/null
IMAGE=$(kubectl -n $NS get deploy cardsharp-scorer -o jsonpath='{.spec.template.spec.containers[0].image}')
kubectl -n $NS create job audit --image="$IMAGE" -- audit -brokers redpanda-0.redpanda.redpanda.svc.cluster.local:9092 -wait 5m >/dev/null
kubectl -n $NS wait --for=condition=complete --timeout=15m job/audit >/dev/null 2>&1 || true
kubectl -n $NS logs job/audit | tee -a "$OUT"
kubectl -n $NS scale deploy/cardsharp-simulator --replicas=1 >/dev/null 2>&1 || true
log "results in $OUT"
