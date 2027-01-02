# Architecture decision records

Use ADRs for consequential decisions that are costly to reverse or that future
contributors may otherwise revisit without context.

## Format

Create `NNNN-short-title.md` containing:

```text
# Title

Status: Proposed | Accepted | Superseded
Date: YYYY-MM-DD

## Context
## Decision
## Consequences
```

## Accepted decisions

- [0001 — One organization per installation](0001-one-organization-per-installation.md)
- [0002 — Applications and Application Instances](0002-applications-and-instances.md)
- [0003 — Digital Estate Assessment is the first Application](0003-digital-estate-assessment-first.md)
- [0004 — Applications own their domains](0004-application-owned-domains.md)
- [0005 — Controlled packages for trusted OTP extensions](0005-controlled-trusted-packages.md)
- [0006 — Manual UI and agents share services](0006-manual-and-agent-service-boundary.md)
- [0008 — Immutable content-addressed Artifact storage](0008-content-addressed-artifacts.md)
- [0011 — Independent Application packages](0011-independent-application-packages.md)

- [0012: Shared platform shell and independent UI package](0012-shared-ui-shell-and-components.md)
- [0013: Instance-first navigation and canonical default surfaces](0013-instance-navigation-and-default-surfaces.md)
- [0014: Platform Instance settings and Application configuration](0014-instance-settings-and-application-configuration.md)
- [0015: Agent workspace and Application Operation context](0015-agent-workspace-and-operation-context.md)
- [0016: Shared Application frame and independent starter](0016-application-ui-frame-and-starter.md)
- [0017: Explicit package lifecycle and exact Instance version pinning](0017-explicit-package-lifecycle-and-version-pinning.md)
- [0018: Authoritative Application Operation boundary](0018-authoritative-application-operation-boundary.md)
- [0019: Typed Application runtime services](0019-typed-application-runtime-services.md)
- [0020: Bound audit data and persisted failures](0020-bounded-audit-and-error-data.md)
- [0021: Explicit release installation and operations](0021-explicit-release-operations.md)
- [0022: Administrator operations visibility](0022-admin-operations-console.md)
- [0023: Portfolio-led market development](0023-portfolio-led-market-development.md)
- [0024: Unified Tool execution model](0024-unified-tool-execution-model.md)
- [0025: Repository-shaped module namespaces](0025-repository-shaped-module-namespaces.md)
- [0026: Standalone and Distributed deployment topologies](0026-standalone-distributed-topology.md)
- [0027: Encrypted secret storage and credential consolidation](0027-encrypted-secret-storage.md)
- [0029: Shared outbound Delivery](0029-shared-outbound-delivery.md)

## Superseded decisions

- [0007 — Isolated out-of-process Python Processors](0007-isolated-python-processors.md),
  superseded by 0024 while retaining its dependency-isolation requirements.
- [0009 — Capability contracts and Processor implementations](0009-capability-processor-runtime.md),
  superseded by 0024.
- [0010 — Bundled Application domain and infrastructure execution boundary](0010-bundled-application-domain-execution.md),
  superseded by 0011.

Create additional ADRs when implementation makes choices concrete, for
example:

- umbrella application layout and package boundaries;
- Application migration lifecycle;
- encrypted secret storage;
- external Tool protocol and package lifecycle;
- artifact storage contract.

