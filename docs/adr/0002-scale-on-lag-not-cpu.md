# ADR 0002: Scale the scorer on Kafka lag, not CPU

**Status:** accepted

## Context

The usual Kubernetes autoscaler watches CPU. A stream processor's real question is different: is it keeping up with the log? A scorer can sit at low CPU while falling behind, because most of its time goes to waiting on transaction commits, and it can run hot while comfortably caught up.

## Decision

KEDA's Kafka scaler watches the `cardsharp-scorer` consumer group's lag on `cardsharp.txns` and targets 1,500 records of lag per replica, between 2 and 12 replicas. Twelve is the partition count: Kafka gives each partition to one consumer in a group, so a thirteenth replica would own nothing (`allowIdleConsumers: false` enforces that).

Scale-up waits for lag to persist for 45 seconds and at most doubles the replica count every 30 seconds. This was added after the first proving-ground run (see [results](../results.md)): killing a scorer moves its partitions to the survivors, lag jumps for 10 to 30 seconds while they restore state, and without the window KEDA took that for load and went from 2 to 12 replicas at a load two replicas handle easily.

Scale-down is deliberately slow: a 5 minute stabilization window and at most one pod a minute. Every change in replica count is a consumer-group rebalance, and every rebalance means the replicas that gained partitions must rebuild those cards' profiles from the changelog before they score again. Scaling up fast and down slowly avoids paying that repeatedly.

The gateway is stateless and CPU-bound on JSON validation, so it uses a plain CPU-based HPA.

## Consequences

- Capacity is capped by partitions, not pods. Raising it means adding partitions to `cardsharp.txns` and `cardsharp.card-state` together, which reshuffles which card lives on which partition. That is a planned migration, not an autoscaling event.
- The minimum of 2 replicas keeps a warm standby: when a scorer dies, its partitions move to a pod that is already running.
