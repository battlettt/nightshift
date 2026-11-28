#!/usr/bin/env bash
# Print one CSV row every 10s: how many scorers KEDA wants and has, how many
# gateways are ready, the consumer lag KEDA is reacting to, and gateway CPU.
# Used by the proving-ground workflow to show autoscaling following load.
set -u
NS=${NS:-cardsharp}
echo "t_s,scorers_desired,scorers_ready,gateways_ready,lag_total,lag_per_scorer"
t0=$(date +%s)
while true; do
  now=$(( $(date +%s) - t0 ))
  sc=$(kubectl -n "$NS" get deploy cardsharp-scorer -o jsonpath='{.spec.replicas},{.status.readyReplicas}' 2>/dev/null)
  gw=$(kubectl -n "$NS" get deploy cardsharp-gateway -o jsonpath='{.status.readyReplicas}' 2>/dev/null)
  # KEDA exposes lag to the HPA as an average per replica, e.g. "1234" or "1234500m".
  avg=$(kubectl -n "$NS" get hpa keda-hpa-cardsharp-scorer -o jsonpath='{.status.currentMetrics[0].external.current.averageValue}' 2>/dev/null)
  case "$avg" in *m) avg=$(( ${avg%m} / 1000 ));; *k) avg=$(( ${avg%k} * 1000 ));; "") avg=0;; esac
  ready=${sc#*,}; ready=${ready:-0}
  echo "$now,${sc%,*},$ready,${gw:-0},$(( avg * (ready > 0 ? ready : 1) )),$avg"
  sleep 10
done
