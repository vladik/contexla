# Standalone and Distributed deployment topologies

Status: Accepted
Date: 2026-12-24

## Context

Contexla must serve two distinct deployment scenarios with different infrastructure
expectations and operational complexity:

**Simple deployments.** Most organisations — especially early adopters — want a
single-server install that is entirely self-contained. They do not want to provision
a managed database, object storage, or a load balancer before seeing the product
work. The analogy is WordPress: 90% of sites run on a shared hosting account; that
must be possible even though larger deployments use CI/CD, read replicas, and CDNs.

**Scaled deployments.** Larger organisations and those with high-volume pipelines
eventually need multiple worker nodes, shared external storage, and isolation between
web traffic and background processing.

The key design tension is that most platform components (Guardian circuit breakers,
connector sessions, Oban queue limits) carry assumptions that differ between single-
node and multi-node operation. Naming these topologies explicitly avoids accidental
drift where operators configure a "scaled" system that behaves like a single-node one,
or vice versa.

Naming options considered:

| Name pair | Rejected because |
|---|---|
| Solo / Team | Implies team size; a single-person engineering team may still run a Distributed topology |
| Standard / Enterprise | Feature-gates a tier; both topologies have the same features |
| Standalone / Distributed | Describes physical arrangement; maps to Sitecore topology terminology which is familiar to the target market |

## Decision

Contexla supports two named deployment topologies:

**Topology: Standalone**
One server hosts all platform processes (web, worker, scheduler), PostgreSQL, and an
S3-compatible object store. All in-process state is correct by definition. No BEAM
clustering is configured.

**Topology: Distributed**
Multiple servers share one external PostgreSQL database and one external S3-compatible
object store. Nodes are BEAM-clustered via `DNS_CLUSTER_QUERY`. Node roles are
separated using `CONTEXLA_NODE_ROLE` (`web`, `worker`, or `all`).

**Topology is a deployment-time architectural decision, not a runtime switch.**
There is no migration path that moves a live Standalone install into a Distributed
install without a planned maintenance window and infrastructure changes.

The full component behaviour for each topology, infrastructure prerequisites, and
the operator setup flow are documented in `docs/architecture/topology.md`.

## Consequences

- Operators choose a topology during initial installation and provision infrastructure
  accordingly. The installer wizard will surface this choice as the first question.

- Component behaviour differences are deliberate and documented rather than
  incidental. Guard (circuit breaker) and Sessions (connector session cache) remain
  per-node ETS state in both topologies; this is intentional and acceptable because
  each node independently discovers and recovers from connection failures.

- Oban's `Cron` plugin uses `Oban.Peers.Postgres` advisory locking, so duplicate
  cron execution is prevented automatically when nodes share a PostgreSQL instance.
  Oban queue concurrency limits are **per-node** in both topologies; operators must
  account for this when sizing nodes in Distributed mode.

- Phoenix PubSub uses the `:pg` adapter which propagates across connected BEAM nodes
  automatically. No PubSub configuration change is needed for Distributed; correct
  behaviour requires that DNS clustering is active.

- Storage in Standalone topology requires a locally installed S3-compatible service
  (MinIO or SeaweedFS). The storage connector is already S3-API generic via the
  custom `endpoint` field. No code change is needed; the installation guide covers
  the local service setup.

- Applications that use the storage connector (e.g. Website Health screenshot uploads)
  will not function until a storage connection is configured. This is documented in
  the installer setup flow as a conditional step based on which applications are
  installed.

- Future topology variants (e.g. a read-replica or edge-worker configuration) should
  be introduced as named topologies rather than environment variable combinations.
