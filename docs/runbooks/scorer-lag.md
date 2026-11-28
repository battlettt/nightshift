# Runbook: scorer lag and transaction aborts

**Alerts:** `CardsharpScorerFallingBehind`, `CardsharpTransactionAborts` (tickets)

## What it means

Either the scorers are not keeping up with traffic, or they keep starting batches they cannot finish. Aborts are normal in small numbers: every rebalance aborts the batch in flight, and the batch is replayed with no effect on correctness. A steady stream of aborts means the group is rebalancing over and over.

## Check

1. Pods restarting? `kubectl -n cardsharp get pods -l app.kubernetes.io/component=scorer`. OOMKilled means the profile cache outgrew the 384 Mi limit: more cards per partition than expected.
2. Group churn: `kubectl -n redpanda exec redpanda-0 -- rpk group describe cardsharp-scorer`. Members coming and going in a loop usually means pods failing readiness because restores take too long. Look for `partitions assigned` log lines and their `took` field.
3. KEDA thrash: `kubectl -n cardsharp describe hpa keda-hpa-cardsharp-scorer`. Scale-down is limited to one pod a minute after a five minute window because each change triggers a rebalance and a restore.

## Mitigate

- Pin replicas while investigating (see [freshness-burn.md](freshness-burn.md)).
- If restores are slow because the changelog has not compacted: `rpk topic describe cardsharp.card-state -a` and check `min.cleanable.dirty.ratio` is still 0.1.
