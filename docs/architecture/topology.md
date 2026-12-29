# Deployment topologies

Contexla ships as two named deployment topologies: **Standalone** and **Distributed**.
The choice is made once at install time; migrating between topologies requires a
maintenance window and infrastructure changes.

See ADR 0026 for the decision rationale and naming background.

---

## Topology: Standalone

One server runs the platform. PostgreSQL and an S3-compatible object store can be
provided by managed cloud services, local containers, or locally installed software.
No BEAM clustering is configured.

### Infrastructure prerequisites

| Component | Requirement |
|---|---|
| OS | Linux 64-bit (Ubuntu 22.04 / Debian 12 recommended) or Windows Server 2022 |
| PostgreSQL | 15+, managed cloud service or locally installed (`apt install postgresql`, Docker, etc.) |
| Object storage | An S3-compatible endpoint — cloud-hosted (AWS S3, Cloudflare R2, Backblaze B2) or self-hosted (MinIO, SeaweedFS) — or the bundled SeaweedFS container for local development (see note below) |
| Erlang/OTP | Bundled in the release; no separate install required |

**Object storage note.** Platform Artifacts (screenshots, link reports, generated files)
are stored in an S3-compatible object store. The bundled `compose.yaml` starts SeaweedFS
Community Edition via the `storage` profile for local development. Production deployments
provide any S3-compatible endpoint (AWS S3, Cloudflare R2, Backblaze B2, MinIO, SeaweedFS,
etc.) via environment variables. No shared filesystem is required; any node that can reach
the S3 endpoint can read and write Artifacts.

### Environment variables

```text
DATABASE_URL                            postgresql://user:pass@localhost/contexla
SECRET_KEY_BASE                         (generate with: mix phx.gen.secret)
CONTEXLA_ENCRYPTION_KEY                 (generate with: :crypto.strong_rand_bytes(32) |> Base.encode64())
CONTEXLA_ARTIFACTS_ENDPOINT            http://127.0.0.1:18333
CONTEXLA_ARTIFACTS_BUCKET              contexla-artifacts
CONTEXLA_ARTIFACTS_REGION              us-east-1
CONTEXLA_ARTIFACTS_ACCESS_KEY_ID       <key from seaweedfs.json>
CONTEXLA_ARTIFACTS_SECRET_ACCESS_KEY   <secret from cli/examples/seaweedfs.json>
PHX_HOST                               your-domain.example.com
PORT                                   4100
PHX_SERVER                             true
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
| Object storage | S3-compatible endpoint via `CONTEXLA_ARTIFACTS_*` env vars (SeaweedFS bundled for local dev) |
| Artifact store | S3 bucket at configured endpoint |
| Node role | `all` (web + workers on the same process) |

### Installer flow — Standalone

1. **Run the CLI configuration wizard.** From the extracted release directory: `.\contexla.bat config`.
   The wizard validates PostgreSQL and S3 connectivity, provisions the storage bucket,
   and generates `SECRET_KEY_BASE` and `CONTEXLA_ENCRYPTION_KEY`.
2. **Configure environment.** Set all `CONTEXLA_ARTIFACTS_*`, `DATABASE_URL`,
   `SECRET_KEY_BASE`, `CONTEXLA_ENCRYPTION_KEY`, `PHX_HOST`, and `PORT` variables
   on the target host.
3. **Run migrations.** `bin/contexla eval "Contexla.Platform.Release.migrate_all()"`.
4. **Bootstrap admin.** Set `CONTEXLA_ADMIN_EMAIL` and `CONTEXLA_ADMIN_PASSWORD`,
   run `bin/contexla eval "Contexla.Platform.Release.bootstrap_admin()"`.
5. **Run diagnostics.** `bin/contexla eval "Contexla.Platform.Release.diagnostics()"`.
6. **Start the service.** Register as a systemd unit (Linux) or Windows Service.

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
DATABASE_URL                            postgresql://user:pass@db-host/contexla
SECRET_KEY_BASE                         (same value on every node)
CONTEXLA_ENCRYPTION_KEY                 (same value on every node)
CONTEXLA_ARTIFACTS_ENDPOINT            https://s3.amazonaws.com   # or any S3-compatible endpoint
CONTEXLA_ARTIFACTS_BUCKET              contexla-artifacts
CONTEXLA_ARTIFACTS_REGION              us-east-1
CONTEXLA_ARTIFACTS_ACCESS_KEY_ID       <access key>
CONTEXLA_ARTIFACTS_SECRET_ACCESS_KEY   <secret key>
PHX_HOST                               your-domain.example.com
PORT                                   4100
DNS_CLUSTER_QUERY                      nodes.internal.example.com
RELEASE_COOKIE                         (same random string on every node; generate with: openssl rand -hex 32)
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
| Object storage | External S3-compatible endpoint reachable by all nodes via `CONTEXLA_ARTIFACTS_*` env vars |
| Artifact store | S3 bucket; no shared filesystem required — any node with network access to the endpoint can read and write |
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

1. **Run the CLI configuration wizard on the first node.** From the extracted release directory: `.\contexla.bat config`.
   Supply the shared PostgreSQL URL and S3 endpoint. The wizard validates connectivity,
   provisions the bucket, and generates `SECRET_KEY_BASE` and `CONTEXLA_ENCRYPTION_KEY`.
2. **Distribute shared secrets.** Copy `SECRET_KEY_BASE`, `CONTEXLA_ENCRYPTION_KEY`,
   and `RELEASE_COOKIE` to every node's environment. These must be identical on all nodes.
3. **Configure environment on each node.** Set `DATABASE_URL`, all `CONTEXLA_ARTIFACTS_*`
   variables, `PHX_HOST`, `PORT`, `DNS_CLUSTER_QUERY`, and `RELEASE_COOKIE`. Web nodes
   set `PHX_SERVER=true`; worker nodes do not.
4. **Run migrations (once, from any node).** `bin/contexla eval "Contexla.Platform.Release.migrate_all()"`.
5. **Bootstrap admin (once, from any node).** Set `CONTEXLA_ADMIN_EMAIL` and
   `CONTEXLA_ADMIN_PASSWORD`, then run `bin/contexla eval "Contexla.Platform.Release.bootstrap_admin()"`.
6. **Run diagnostics (from each node).** `bin/contexla eval "Contexla.Platform.Release.diagnostics()"`.
7. **Start services.** Register under the host's service manager on each server.
8. **Verify clustering.** Check that `DNS_CLUSTER_QUERY` resolves to all running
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
| Artifacts (platform) | S3-compatible bucket (SeaweedFS bundled for dev) | S3-compatible bucket (cloud or self-hosted) | None — `CONTEXLA_ARTIFACTS_*` env vars abstract the backend |
| Storage connector (apps) | Local MinIO/SeaweedFS | External S3 | None — custom `endpoint` field already supports any S3-compatible service |
| Node role separation | N/A | `CONTEXLA_NODE_ROLE` | Already implemented in `runtime.exs`; installer wizard exposes the choice |
| BEAM clustering | N/A | `DNS_CLUSTER_QUERY` + `RELEASE_COOKIE` | Already implemented; installer must prompt for DNS hostname and explain cookie requirement |
| Global queue concurrency | N/A | Not yet supported | Future: Oban Pro Smart engine; document per-node limits as current behaviour |
