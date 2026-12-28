# S3-compatible object storage for Artifact bytes

Status: Accepted
Date: 2026-12-28
Supersedes: ADR 0008

## Context

ADR 0008 introduced content-addressed local filesystem storage (`CONTEXLA_ARTIFACTS_PATH`)
for Artifact bytes. While the identity, immutability, provenance, and verification
contract from ADR 0008 are retained, the local filesystem backend prevents multi-node
access in Distributed topologies.

## Decision

Artifact bytes are stored in an S3-compatible object store. The platform uses
`ExAws.S3` with per-request configuration supplied via five environment variables:
`CONTEXLA_ARTIFACTS_ENDPOINT`, `CONTEXLA_ARTIFACTS_BUCKET`, `CONTEXLA_ARTIFACTS_REGION`,
`CONTEXLA_ARTIFACTS_ACCESS_KEY_ID`, `CONTEXLA_ARTIFACTS_SECRET_ACCESS_KEY`.

For local development, SeaweedFS Community Edition (bundled in `compose.yaml` under the
`storage` profile) serves this role. For production, any S3-compatible endpoint works
(AWS S3, Cloudflare R2, Backblaze B2, MinIO, SeaweedFS, etc.).

The `Artifacts.Storage` module is a small internal S3 client, not a pluggable provider
framework. The platform does not expose Artifact storage as a Connection type or allow
Applications to swap the backend.

Externally provisioned buckets are supported: if `PutBucket` returns a 403 (permission
denied) the platform assumes the bucket is managed externally and proceeds. Connectivity
is verified separately via a `ListObjects` probe.

## Consequences

- Both Standalone and Distributed topologies use the same S3-based backend without a
  shared filesystem.
- Artifact bytes require both PostgreSQL (metadata) and S3 (bytes) to be backed up and
  restored together for consistency.
- The `CONTEXLA_ARTIFACTS_PATH` environment variable is obsolete and must be removed
  from deployment configurations, CI pipelines, and documentation.
- SeaweedFS-specific configuration stays in `./seaweedfs/`; no provider-specific
  platform code is introduced.
- Platform startup without S3 configured remains valid; Artifact operations fail
  explicitly when storage is unconfigured.
