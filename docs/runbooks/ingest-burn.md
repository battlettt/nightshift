# Runbook: ingest budget burn

**Alerts:** `CardsharpIngestBudgetBurnFast` (page), `CardsharpIngestBudgetBurnSlow` (ticket)
**SLO:** 99.9% of transactions sent to the gateway are stored in Kafka.

## What it means

The gateway is answering `503 not stored, retry`, because Kafka did not acknowledge the write within the gateway's 2 second budget. Terminals retry, so purchases are delayed rather than lost, but each retry can land twice (that is handled downstream, see [cardsharp ADR 0005](https://github.com/battlettt/cardsharp/blob/main/docs/adr/0005-idempotent-consumer-for-client-retries.md)).

## Check

1. Which reason? `cardsharp_gateway_rejected_total` by `reason`. `kafka_timeout` is a slow broker; `kafka_error` is an unreachable or refusing one.
2. Broker health: `kubectl -n redpanda get pod redpanda-0` and `kubectl -n redpanda exec redpanda-0 -- rpk cluster health`.
3. Disk: `kubectl -n redpanda exec redpanda-0 -- df -h /var/lib/redpanda/data`. A full disk makes Redpanda refuse writes.
4. Is it every gateway pod or one? `sum by (pod) (rate(cardsharp_gateway_rejected_total[5m]))`. One pod alone is usually a network problem on its node.

## Mitigate

- Broker restarting: wait for `rpk cluster health` to report healthy. The gateway recovers on its own.
- Disk full: lower retention on `cardsharp.txns` temporarily (`rpk topic alter-config cardsharp.txns --set retention.ms=...`). Never on `cardsharp.card-state`: that is compacted state, not history.
