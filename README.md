# nightshift

**The platform that runs [cardsharp](https://github.com/battlettt/cardsharp): GitOps, lag-based autoscaling, SLOs with burn-rate alerts, tracing, and a proving ground that loads it, kills it and audits it.**

cardsharp is a fraud detector that claims it can be killed mid-batch without losing or double-counting a transaction. nightshift is where that claim has to hold up as a running service: deployed by Argo CD from this repository, scaled by KEDA on Kafka lag, watched by Prometheus and Grafana against two SLOs, traced end to end, and tested every week by a workflow that pushes 2.3 million transactions through it, kills pods and the broker, and reads every topic back to check the books.

| | |
|---|---|
| **Holds** | `EXACTLY-ONCE HOLDS` on 2,573,120 transactions after 5 scorer kills, a broker kill and a gateway kill under load: 0 lost, 0 applied twice, 0 duplicate alerts. ([results](docs/results.md)) |
| **Scales** | 2 scorers absorb 4,000 transactions a second. At 12,000 offered, KEDA takes them to 12 on lag and clears an 18,000-record backlog in 21 seconds. |
| **Found** | Two real bugs the laptop never showed: KEDA mistaking crashes for load, and a state-restore race in cardsharp that left 316 transactions uncounted. Both fixed, both written up. |
| **Explains** | Every alert links a runbook that says what it means, how to confirm it, and what to do. |

## What is in the box

```mermaid
flowchart LR
    tf[Terraform] -->|creates| kind[kind cluster] & argo[Argo CD]
    argo -->|syncs apps/ from git| mon[Prometheus + Grafana<br/>kube-prometheus-stack]
    argo --> keda[KEDA]
    argo --> rp[Redpanda]
    argo --> tr[OTel Collector + Jaeger]
    argo --> cs[cardsharp chart]
    keda -.scales on lag.-> cs
    cs -.metrics.-> mon
    cs -.traces.-> tr
```

**Terraform** does as little as possible: it creates the kind cluster and installs Argo CD with one root Application. From then on **Argo CD** is the only thing that deploys, and git is the source of truth. It syncs `apps/` in waves:
1. Monitoring and KEDA come first, because later pieces use their CRDs.
2. Then Redpanda and tracing.
3. Then cardsharp.

A `kubectl edit` is reverted within a minute. ([ADR 0001](docs/adr/0001-terraform-bootstraps-gitops-runs.md))

**Redpanda** is the Kafka broker, run as a StatefulSet with fsync on. cardsharp's local compose file runs it in dev mode, and its first chaos run showed that can lose acknowledged writes.

**KEDA** scales the scorer on what matters for a stream processor: how far behind the log it is. A scorer waiting on transaction commits can be idle on CPU and still falling behind. The target is 1,500 records of lag per replica, from 2 to 12 replicas. Twelve is the partition count, since a thirteenth consumer would own nothing. Scale-up waits for lag to persist past a rebalance, and scale-down is slow because every change is another rebalance. The stateless gateway uses an ordinary CPU autoscaler. ([ADR 0002](docs/adr/0002-scale-on-lag-not-cpu.md))

**Prometheus and Grafana** scrape every cardsharp service and Redpanda. A 19-panel dashboard covers throughput, end-to-end freshness, lag per partition, transaction aborts, alert mix and rule hits, the dead-letter topic and error budgets. It is generated from [code](scripts/build_dashboard.py), and CI fails if the JSON drifts.

**Two SLOs**, alerted on burn rate rather than thresholds ([ADR 0003](docs/adr/0003-slos-with-burn-rate-alerts.md)):
- **Freshness:** 99% of transactions are scored within 500 ms of reaching the gateway.
- **Ingest:** 99.9% of transactions sent to the gateway are stored.

Each SLO pages when its error budget burns 14.4 times too fast over both an hour and five minutes, and opens a ticket at 6 times over six hours and thirty minutes. That catches a fast outage in minutes and a slow leak in hours, without paging on a blip.

**Runbooks** for every alert, in [`docs/runbooks/`](docs/runbooks): ingest and freshness burn, a scorer falling behind, duplicate alerts, dead letters, and a merchant flagged as compromised.

**OpenTelemetry**: cardsharp propagates trace context through Kafka headers, so one trace follows a transaction from the gateway through the scorer. The collector batches spans, caps its own memory, and forwards them to Jaeger. Swapping Jaeger for another backend is a collector config change.

## The proving ground

[`proving-ground.yml`](.github/workflows/proving-ground.yml) runs weekly and on demand. It builds cardsharp from source and stands up the workload on a fresh kind cluster in GitHub Actions. Then it runs two phases:
1. A **k6 ramp** to 12,000 transactions a second, sampling scorer count, gateway count and lag every 10 seconds.
2. **[`chaos/run.sh`](chaos/run.sh)** holds load while force-deleting scorers, the broker and a gateway. Afterwards cardsharp's audit checks every transaction in Kafka against every card's committed profile.

All of it is uploaded as an artifact, and the runs behind the numbers above are kept in [`docs/results/`](docs/results).

It runs in CI rather than on a laptop on purpose. On an 8 GB laptop, the full platform starved its own control plane: API server timeouts, probes killing healthy pods, a load average of 70 on 6 cores. A measurement taken there measures the laptop. The runner is the same every time.

Both bugs the proving ground found needed conditions a developer machine never produced: an autoscaler reacting to crashes, and a broker slow enough to stall a fetch for a second. The full story is in [docs/results.md](docs/results.md).

## Run it

Locally (needs Docker with about 6 CPUs and 6 GB for the VM, plus kind, Terraform, Helm and kubectl):

```bash
make up        # build cardsharp, create the cluster and Argo CD; Argo CD syncs the rest
make status    # watch Argo CD applications and pods converge
make urls      # Argo CD, Grafana, Jaeger, Prometheus, the cardsharp console
make load      # k6 ramp against the gateway
make chaos     # kill things under load, then audit
make down
```

Or let GitHub do it:

```bash
gh workflow run proving-ground.yml -R battlettt/nightshift
```

## Layout

```
terraform/     kind cluster + Argo CD + the root Application
apps/          Argo CD Applications, one per platform piece (sync waves)
platform/      manifests Argo CD applies directly (Redpanda, Jaeger)
charts/        the cardsharp Helm chart: deployments, KEDA, PDBs, SLO rules, dashboard
loadtest/      k6 scenarios
chaos/         the chaos experiment
scripts/       dashboard generator, scaling sampler
docs/          results, ADRs, runbooks
```

## Limits, honestly

- **One broker.** A broker kill is a 30-second ingest outage. The SLO pages on it, but nothing can fail over. Three brokers with `acks=all` is the production answer.
- **No remote Terraform state.** It holds two resources for a throwaway cluster. A shared environment would need a backend and locking.
- **The proving ground leaves Argo CD, Grafana and tracing out.** They do not fit beside the workload on a 4-CPU runner. The workload, Redpanda, KEDA and the autoscalers are the real thing; the full stack is what `make up` runs.
- **Synthetic load.** k6 traffic tests throughput and correctness, not detection. Detection is evaluated on labelled data in [cardsharp](https://github.com/battlettt/cardsharp/blob/main/docs/eval.md).

## License

MIT
