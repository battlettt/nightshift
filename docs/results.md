# Results

Every number here comes from a run of the [proving-ground workflow](../.github/workflows/proving-ground.yml) on a GitHub-hosted runner (4 CPUs, 15 GB RAM), with the raw output kept in [`docs/results/`](results/). Each run builds cardsharp from source, stands it up on a fresh two-node kind cluster with Redpanda and KEDA, and then does two things:

1. **Ramp:** k6 raises the offered load from 75 to 600 batches a second (12,000 transactions a second), holds it for a minute, and drops to zero. A sampler records how many scorers KEDA wants and has, how many gateways are ready, and the consumer lag, every 10 seconds.
2. **Chaos:** k6 holds a steady 40 batches a second (800 transactions a second) for six minutes. During it, `chaos/run.sh` force-deletes a scorer pod three times, the broker once, a gateway pod once and a scorer twice more. Then cardsharp's `audit` reads every topic from the start, including everything the ramp wrote, and checks it.

Three runs were made. The first two each found a real problem, and both are fixed.

## Latest run (run 3)

| | |
|---|---|
| **Exactly-once** | `EXACTLY-ONCE HOLDS` across 2,573,120 distinct transactions on 200,822 cards: 0 lost, 0 applied twice, 0 duplicate alerts, 0 alerts without a transaction. ([audit](results/run-3/chaos.txt)) |
| **Peak ingest** | 2,316,660 transactions accepted during the ramp, 0 refused, at up to 12,000 a second offered. Batch latency p50 3.8 ms, p99 230 ms. ([k6](results/run-3/ramp.txt)) |
| **Autoscaling** | Two scorers kept up until the top of the ramp. When lag reached 9,000 records, KEDA scaled them to 12 (one per partition) and lag went from 18,000 to 0 within 21 seconds of the twelfth becoming ready. The gateway's CPU autoscaler went from 2 to 6 replicas on the way up. ([trace](results/run-3/ramp-scaling.csv)) |
| **Broker outage** | Killing the only broker refused about 30 seconds of traffic (23,520 transactions, 8.4% of the chaos run's requests) with 503s and timeouts. Nothing acknowledged was lost: 2,571,960 transactions were acknowledged across both phases and 2,573,120 are stored (the extra 1,160 were written while the client had already given up waiting). |

The broker outage is the honest cost of a single-broker cluster: there is nothing to fail over to. The ingest SLO (99.9% of transactions stored) would page on it, which is the point of having it. A production cluster would run three brokers with `acks=all`, and the gateway already waits for full acknowledgement before answering.

Alert counts in these runs say nothing about detection quality. k6 sends a lot of traffic through a few cards very quickly, which the velocity rules rightly find suspicious. Detection is measured on labelled data in [cardsharp's evaluation](https://github.com/battlettt/cardsharp/blob/main/docs/eval.md).

## What the runs found

### Run 1: KEDA read every crash as load

[Trace](results/run-1/chaos-scaling.csv). At a steady 800 transactions a second, which two scorers handle without lag, KEDA scaled the scorer from 2 to 4, 8 and then 12 replicas during the chaos run. Each killed scorer's partitions move to the survivors, which restore those cards' profiles before scoring, and for 10 to 30 seconds lag climbs into the thousands. KEDA's Kafka scaler cannot tell that from real load.

**Fix:** the ScaledObject now has a 45-second scale-up stabilization window and at most doubles replicas every 30 seconds, so lag has to persist past a rebalance before it adds pods. Scale-down was already slow on purpose (five minutes, one pod a minute) because every change is another rebalance. See [ADR 0002](adr/0002-scale-on-lag-not-cpu.md).

Run 1 also showed the ramp was too gentle to test autoscaling at all: two scorers absorbed 4,000 transactions a second with lag never above 116, so the ramp now goes three times higher and holds at the top.

### Run 2: 316 transactions applied to nothing

[Audit](results/run-2/chaos.txt). The audit read 2,597,971 transactions and found 316 that no card profile had applied. Every example it printed was a card exactly one update behind. Offsets were committed and nothing was waiting to be reprocessed, so those transactions would never be counted.

The cause was in cardsharp's state restore. When a scorer takes over partitions, it rebuilds profiles from the compacted changelog, and it treated one empty one-second poll as "caught up". On a busy broker a slow fetch looks exactly like that. A scorer that picked up partitions mid-chaos sometimes stopped reading the changelog early and resumed those cards from their previous profile, while the input offsets had already moved past the last update.

**Fix** ([cardsharp f3d1ef0](https://github.com/battlettt/cardsharp/commit/f3d1ef0)): the restore now reads Kafka's commit and abort markers, so it knows when it has reached the last stable offset rather than guessing from silence; an empty poll only ever means "wait"; and if a restore cannot finish, the scorer stops instead of scoring on partial state. A new test delays the broker's first fetch by 1.5 seconds and fails on the old code with the same symptom.

Neither problem appeared on a laptop. The first needed a lag-based autoscaler watching the crashes; the second needed a broker slow enough to stall a fetch for a second. That is the argument for running the proving ground somewhere that looks more like production than a developer machine does.

## Reproduce it

```bash
gh workflow run proving-ground.yml -R battlettt/nightshift             # defaults: ramp to 600 batches/s, chaos at 40
gh workflow run proving-ground.yml -R battlettt/nightshift -f ramp_peak=300 -f chaos_rate=60 -f chaos_duration=8m
```

The workflow also runs weekly, so a change in either repository that breaks exactly-once shows up as a red run.
