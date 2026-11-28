# Runbook: freshness budget burn

**Alerts:** `CardsharpFreshnessBudgetBurnFast` (page), `CardsharpFreshnessBudgetBurnSlow` (ticket)
**SLO:** 99% of transactions are scored within 500 ms of reaching the gateway.

## What it means

Fraud decisions are arriving late. A decision that lands after the payment network has already approved the purchase is worth much less, so this burns budget even though nothing is "down".

## Check, in this order

1. **Lag.** Grafana, *Consumer lag* panel, or:
   ```
   kubectl -n cardsharp exec deploy/cardsharp-console -- wget -qO- localhost:8083/metrics | grep consumer_lag
   ```
   Rising lag means the scorers cannot keep up. Go to step 2. Flat lag with high latency means each batch is slow. Go to step 3.
2. **Replicas vs partitions.** *Scorer replicas and partitions* panel. KEDA stops at 12 replicas because `cardsharp.txns` has 12 partitions; a 13th scorer would own nothing.
   - Fewer than 12 and lag rising: check KEDA is scaling: `kubectl -n cardsharp get scaledobject,hpa`.
   - Already 12: the ceiling is the partition count. Adding partitions to `cardsharp.txns` **and** `cardsharp.card-state` together is a planned change (the scorer refuses to start if they differ). Do not do it mid-incident.
3. **Transaction commits.** *Kafka transaction commit and aborts* panel. Commit p99 above about 200 ms points at the broker (`kubectl -n redpanda logs redpanda-0`, disk, CPU throttling). A high abort rate points at rebalancing: see [scorer-lag.md](scorer-lag.md).
4. **Restores.** A spike in *State restore after rebalance* right before the burn means pods were churning (deploys, OOM kills, node pressure). `kubectl -n cardsharp get events --sort-by=.lastTimestamp | tail -30`.

## Mitigate

- Pin the scorer replica count up while you investigate: `kubectl -n cardsharp patch scaledobject cardsharp-scorer --type merge -p '{"spec":{"minReplicaCount":12}}'`. Revert after.
- Turn the simulator off if it is running in this environment: `kubectl -n cardsharp scale deploy/cardsharp-simulator --replicas=0`.
