# Runbook: dead letters rising

**Alert:** `CardsharpDeadLettersRising` (ticket)

## What it means

More than 1% of records on `cardsharp.txns` cannot be decoded. The gateway validates everything it accepts, so these come from a producer writing to Kafka directly, most often one sending a schema version the scorer does not know yet.

## Check

Each dead letter keeps its original bytes and two headers: `cs-error` (why it failed) and `cs-source` (topic/partition/offset).
```
kubectl -n redpanda exec redpanda-0 -- rpk topic consume cardsharp.dlq -n 5 -f '%v\n%h\n\n'
```
- `unknown schema version: 3`: a producer shipped ahead of the scorer. Roll the scorer forward or the producer back.
- `not json`: a producer is broken or something is writing to the wrong topic.
- `invalid transaction: ...`: data quality problem upstream.

## Replay

Dead letters are kept for 7 days. Once the scorer can read them, replay with `rpk topic consume cardsharp.dlq | rpk topic produce cardsharp.txns` (keys are preserved). Replays are safe: the scorer skips transaction ids it has already applied.
