# Runbook: duplicate alerts

**Alert:** `CardsharpDuplicateAlerts` (page)

## What it means

The console saw two committed alerts for the same transaction. The scorer writes alerts, card state and offsets in one Kafka transaction and every reader uses `read_committed`, so this should be impossible. If it fires, an invariant is broken and the cause must be found before it is silenced.

## Check

1. Run the audit. It reads every topic from the start and reports exactly what is inconsistent:
   ```
   IMAGE=$(kubectl -n cardsharp get deploy cardsharp-scorer -o jsonpath='{.spec.template.spec.containers[0].image}')
   kubectl -n cardsharp create job audit-$(date +%s) --image=$IMAGE -- audit -brokers redpanda-0.redpanda.redpanda.svc.cluster.local:9092
   ```
2. If the audit reports **retried duplicates** with "applied twice": a client retry was scored twice. The per-card dedupe window is the last 64 transaction ids. A retry older than that would get through: find the producer retrying late.
3. If it reports duplicate alerts with no retried duplicates: something is consuming with `read_uncommitted` or producing outside a transaction. Check recent changes to the scorer's client options.
4. Check whether someone recreated a topic. A topic deleted and recreated mid-transaction aborts that transaction, but a reader that cached old offsets can reread.

## Do not

- Do not restart the scorers to "fix" it. Restarts are safe, but they destroy the in-memory evidence of what happened.
