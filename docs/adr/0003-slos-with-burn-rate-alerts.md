# ADR 0003: Two SLOs, alerted on error-budget burn rate

**Status:** accepted

## Context

"Alert when p99 latency is over 500 ms" pages on every brief spike and stays quiet through a slow, steady degradation that hurts more customers in total. Alerts should fire when users are being hurt at a rate that matters, and be quiet otherwise.

## Decision

Two SLOs, chosen from the cardholder's point of view:

| SLO | Target | Measured from |
|---|---|---|
| **Freshness**: a transaction is scored within 500 ms of reaching the gateway | 99% | `cardsharp_e2e_seconds` histogram, written by the scorer only after its Kafka transaction commits |
| **Ingest**: a transaction sent to the gateway is stored | 99.9% | gateway accepted vs rejected-because-of-Kafka counters |

Each is alerted with the multi-window, multi-burn-rate method from the Google SRE Workbook. A **page** needs the budget burning at 14.4 times the sustainable rate over both the last hour and the last 5 minutes (the short window means the page stops as soon as the problem does). A **ticket** needs 6 times over both 6 hours and 30 minutes. Every alert links to a runbook in `docs/runbooks/`.

Alongside the SLOs there are invariant alerts that are not about budgets at all: any duplicate alert pages immediately, because it means exactly-once is broken.

## Consequences

- The freshness clock starts at the gateway and stops at the commit, so it includes Kafka, batching, and the transaction round trip: everything the cardholder waits for. It does not include the terminal's network.
- Validation errors (400s) do not burn the ingest budget: refusing a malformed transaction is the gateway working correctly.
- On a laptop cluster with a 3 day window the budget numbers are illustrative; the rules are the same ones a production deployment would use.
