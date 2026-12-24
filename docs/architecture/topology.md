# Deployment topologies

Contexla ships as two named deployment topologies: **Standalone** and **Distributed**.
The choice is made once at install time; migrating between topologies requires a
maintenance window and infrastructure changes.

See ADR 0026 for the decision rationale and naming background.

---

## Topology: Standalone

One server hosts everything. PostgreSQL and an S3-compatible object store run on
the same machine (or as local containers). No BEAM clustering is configured.

### Infrastructure prerequisites

| Component | Requirement |
|---|---|
| OS | Linux 64-bit (Ubuntu 22.04 / Debian 12 recommended) or Windows Server 2022 |
| PostgreSQL | 15+ installed locally (e.g. `apt install postgresql`) or via Docker |
| Object storage | A locally-installed S3-compatible service — MinIO or SeaweedFS (see note below) |
| Erlang/OTP | Bundled in the release; no separate install required |

**Object storage note.** The platform's internal artifact store (`CONTEXLA_ARTIFACTS_PATH`)
uses the local filesystem and always works without S3. Applications that upload binary
outputs (e.g. Website Health screenshots) use the storage connector, which requires a
running S3-compatible endpoint. For a Standalone install this means MinIO or SeaweedFS
running on the same host. The installer wizard guides the operator through this setup
as a conditional step depending on which applications are installed.

MinIO and SeaweedFS are both free for commercial self-hosted use. MinIO is the simpler
option for a single-node install; SeaweedFS has better performance for large object
counts but requires more configuration.

### Environment variables

```text
DATABASE_URL                   postgresql://user:pass@localhost/contexla
SECRET_KEY_BASE                (generate with: mix phx.gen.secret)
CREDENTIAL_ENCRYPTION_KEY      (generate with: :crypto.strong_rand_bytes(32) |> Base.encode64())
CONTEXLA_ARTIFACTS_PATH        /srv/contexla/artifacts
PHX_HOST                       your-domain.example.com
PORT                           4100
PHX_SERVER                     true
# Node role — omit or set to "all"
# DNS_CLUSTER_QUERY             do not set
```

### Component behaviour in Standalone

| Component | Behaviour |
|---|---|
| PostgreSQL | Local; single connection pool via `DATABASE_URL` |
| PubSub | In-process `:pg` groups; correct on a single node |
| Oban queues | Basic engine; all queues run on the single node |
| Oban cron | 3 jobs (Scheduler, Retention, CheckWorker); no distributed locking needed |
| Guard (circuit breaker) | ETS table `:connection_guards`; in-process, correct on single node |
| Sessions (connector sessions) | GenServer + ETS; in-process, correct on single node |
| Storage connector | Points to local MinIO/SeaweedFS via custom `endpoint` field |
| Artifact store | Local filesystem at `CONTEXLA_ARTIFACTS_PATH` |
| Node role | `all` (web + workers on the same process) |

### Installer flow — Standalone

1. **Confirm topology.** Select "Standalone" when prompted.
2. **Confirm PostgreSQL.** Either accept the local install option (the installer
   checks for `psql` and creates the database) or supply an existing `DATABASE_URL`.
3. **Configure object storage.** If any of the installed applications require a
   storage connection (the installer detects this), the operator chooses:
   - Install MinIO locally (the installer prints the MinIO setup commands and
     the `mc` alias for the default bucket), or
   - Provide an existing S3-compatible endpoint and credentials.
   - Skip for now (storage-dependent application features will not function until
     a storage connection is added in Settings → Connections).
4. **Generate secrets.** The installer generates `SECRET_KEY_BASE` and
   `CREDENTIAL_ENCRYPTION_KEY` and writes them to a local `.env` file.
5. **Run migrations.** `bin/contexla eval "Contexla.Release.migrate_all()"`.
6. **Bootstrap admin.** Set `CONTEXLA_ADMIN_EMAIL` and `CONTEXLA_ADMIN_PASSWORD`,
   run `bin/contexla eval "Contexla.Release.bootstrap_admin()"`.
7. **Run diagnostics.** `bin/contexla eval "Contexla.Release.diagnostics()"`.
8. **Start the service.** Register as a systemd unit (Linux) or Windows Service.

---

## Topology: Distributed

Multiple servers (nodes) share one external PostgreSQL database and one external
S3-compatible object store. Nodes discover each other via DNS. Node roles are
separated: web nodes handle HTTP/LiveView; worker nodes run Oban queues.

### Infrastructure prerequisites

| Component | Requirement |
|---|---|
| PostgreSQL | 15+, externally managed (RDS, Cloud SQL, managed Postgres, or dedicated VM) |
| Object storage | External S3-compatible service (AWS S3, Cloudflare R2, Backblaze B2, MinIO cluster, etc.) |
| DNS | A DNS record (or Kubernetes headless service) that resolves to all node IPs |
| Erlang cookie | The same `RELEASE_COOKIE` on every node |
| Load balancer | Routes HTTP traffic across web nodes; must support WebSocket upgrades (required for LiveView) |

### Environment variables (all nodes)

```text
DATABASE_URL                   postgresql://user:pass@db-host/contexla
SECRET_KEY_BASE                (same value on every node)
CREDENTIAL_ENCRYPTION_KEY      (same value on every node)
CONTEXLA_ARTIFACTS_PATH        /mnt/shared/artifacts   ← must be shared storage or unused
PHX_HOST                       your-domain.example.com
PORT                           4100
DNS_CLUSTER_QUERY              nodes.internal.example.com
RELEASE_COOKIE                 (same random string on every node; generate with: openssl rand -hex 32)
```

**Web nodes additionally:**
```text
PHX_SERVER                     true
CONTEXLA_NODE_ROLE             web
```

**Worker nodes additionally:**
```text
# PHX_SERVER — do not set
CONTEXLA_NODE_ROLE             worker
```

### Component behaviour in Distributed

| Component | Behaviour |
|---|---|
| PostgreSQL | Shared external; Ecto pool per node (sum of all nodes' pool sizes) |
| PubSub | `:pg` adapter propagates across connected BEAM nodes automatically once `DNS_CLUSTER_QUERY` is active; no additional config required |
| Oban queues | Basic engine; each node processes its own slice of the queue; concurrency limits are **per-node** |
| Oban cron | `Oban.Peers.Postgres` uses PostgreSQL advisory locks to elect one leader; only one node inserts cron jobs at any time — no duplicate firing |
| Guard (circuit breaker) | ETS per-node; each node independently opens/closes its own circuit for each connection; there is no cross-node circuit synchronisation. This is acceptable: each node discovers and recovers from failures independently |
| Sessions (connector sessions) | GenServer + ETS per-node; each node maintains its own session cache for stateful connectors. Multiple nodes may hold parallel sessions to the same upstream system |
| Storage connector | Points to external S3-compatible service; `CONTEXLA_ARTIFACTS_PATH` should point to shared network storage if tools that emit artifacts are running on worker nodes |
| Artifact store | Shared filesystem path (`CONTEXLA_ARTIFACTS_PATH`) or move artifact delivery to the storage connector (future) |
| Node role | `web` or `worker` (or `all` for a small cluster where both run together) |

### Known per-node limits

Oban queue concurrency settings in `config.exs` are per-node:

```elixir
queues: [
  default: 10,
  content_integrity_monitor_default: 5,
  website_health_default: 5,
  content_feeder_default: 5,
  content_feeder_delivery: 5
]
```

With three worker nodes the effective `default` concurrency is 30. If this exceeds
the capacity of an upstream connection or is otherwise undesirable, reduce the per-node
concurrency value or run fewer worker nodes. Global queue concurrency limiting requires
Oban Pro's Smart engine and is a future upgrade path.

### Installer flow — Distributed

1. **Confirm topology.** Select "Distributed" when prompted.
2. **Supply PostgreSQL.** Provide the external `DATABASE_URL`. The installer verifies
   connectivity and reports the PostgreSQL version.
3. **Configure object storage.** Supply bucket, region, endpoint, and credentials
   for the external S3-compatible service. The installer runs a probe write.
4. **Configure DNS clustering.** Supply the `DNS_CLUSTER_QUERY` hostname. The
   installer explains that the same hostname must resolve to every node IP, and that
   the same `RELEASE_COOKIE` value must be set on every node.
5. **Generate shared secrets.** The installer generates `SECRET_KEY_BASE` and
   `CREDENTIAL_ENCRYPTION_KEY` and prints them once. The operator must distribute
   these to every node's environment before starting the cluster.
6. **Run migrations (once, from any node).** `bin/contexla eval "Contexla.Release.migrate_all()"`.
7. **Bootstrap admin (once, from any node).** Same as Standalone.
8. **Run diagnostics (from each node).** `bin/contexla eval "Contexla.Release.diagnostics()"`.
9. **Start services.** Web nodes with `PHX_SERVER=true`; worker nodes without.
   Register under the host's service manager on each server.
10. **Verify clustering.** Check that `DNS_CLUSTER_QUERY` resolves to all running
    nodes and that LiveView sessions survive a node restart.

---

## Component support matrix

| Component | Standalone | Distributed | Work required |
|---|---|---|---|
| PostgreSQL | Local | External shared | None — `DATABASE_URL` already abstracts this |
| PubSub | In-process | Clustered via `:pg` | None — automatic when DNS cluster is active |
| Oban queues | Per-node | Per-node (shared DB) | None; document per-node concurrency caveat |
| Oban cron | Local | Postgres-elected leader | None — `Peers.Postgres` is Oban's default |
| Guard / circuit breaker | Per-node | Per-node (independent) | None; document independent-state behaviour |
| Sessions (connector) | Per-node | Per-node (independent) | None; document parallel-session behaviour |
| Artifacts (platform tools) | Local filesystem | Shared filesystem or volume | Installer must prompt for path; docs cover shared mount |
| Storage connector (apps) | Local MinIO/SeaweedFS | External S3 | None — custom `endpoint` field already supports any S3-compatible service |
| Node role separation | N/A | `CONTEXLA_NODE_ROLE` | Already implemented in `runtime.exs`; installer wizard exposes the choice |
| BEAM clustering | N/A | `DNS_CLUSTER_QUERY` + `RELEASE_COOKIE` | Already implemented; installer must prompt for DNS hostname and explain cookie requirement |
| Global queue concurrency | N/A | Not yet supported | Future: Oban Pro Smart engine; document per-node limits as current behaviour |
