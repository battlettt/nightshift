# ADR 0001: Terraform bootstraps, Argo CD runs

**Status:** accepted

## Context

The platform has two kinds of things in it: the cluster itself, and everything that runs on it (a broker, monitoring, autoscaling, tracing, the application). Both could be managed by Terraform through the Helm and Kubernetes providers. That is common, and it works until someone runs `kubectl edit` during an incident: Terraform only notices drift when somebody next runs `plan`, and nobody does that at 3am.

## Decision

Terraform creates exactly two things: the kind cluster and Argo CD, plus one root Application that points at `apps/` in this repository. Everything else is a file in `apps/`, and Argo CD keeps the cluster matching git continuously, with `selfHeal` on. Ordering is explicit with sync waves: monitoring and KEDA first (wave -2, because later things use their CRDs), then Redpanda and tracing (wave -1), then cardsharp (wave 0).

## Consequences

- A change to the platform is a pull request. Rolling back is a revert.
- A manual edit in the cluster is reverted within a minute. That is the point, and it is also a surprise for anyone who did not know; the README says so.
- Terraform state stays tiny and rarely changes, so its lack of a remote backend matters little for a laptop cluster. A shared environment would need one.
- One exception to "git is the truth": KEDA owns the scorer's replica count, so the cardsharp Application tells Argo CD to ignore `spec.replicas` on that Deployment. Without it, the two controllers would fight forever.
