# Secrets backfill verification

Run these queries against the installation database before executing the Phase 6
cleanup migrations. Every query must return zero rows or zero count. Any
non-zero result indicates unprotected data that must be manually inspected and
migrated before the cleanup can proceed.

> **Type note:** `secret_usages.resource_id` is stored as `text`. All resource
> table primary keys are `uuid`. Each query below casts the uuid with `::text`
> to avoid a type mismatch error.

## 1. Legacy credentials table

All rows must have been drained by migration 20261227000001.

```sql
-- Expected: 0
SELECT COUNT(*) AS remaining_legacy_credentials
FROM platform_credentials;
```

If non-zero: check whether migration 20261227000001 ran successfully.
Rows left here represent credentials that failed to migrate — investigate each
and manually create a Secrets entry or accept the loss of that credential.

## 2. Connection credentials

Every connection that has encrypted credentials in the legacy column must have a
corresponding Secrets entry for the `credentials` slot.

```sql
-- Expected: 0 rows
SELECT c.id, c.name, c.connector_key
FROM connections c
LEFT JOIN secret_usages su
  ON su.resource_kind = 'connection'
  AND su.resource_id = c.id::text
  AND su.slot = 'credentials'
WHERE c.credentials IS NOT NULL
  AND su.id IS NULL;
```

If non-zero: the connection credential migration (20261227000002) did not
process these connections. Check the migration log for errors; re-run the
migration or manually assign a Secret to each listed connection.

## 3. Connection OAuth tokens

```sql
-- Informational only: connections that have never completed an OAuth flow
-- legitimately have no oauth_tokens slot.
SELECT COUNT(*) AS connections_with_oauth_tokens
FROM secret_usages
WHERE resource_kind = 'connection' AND slot = 'oauth_tokens';
```

## 4. Webhook endpoint URLs

After migration, every endpoint URL must either be a placeholder
(`https://secured.local/…`) or have a corresponding Secrets entry.

```sql
-- Expected: 0 rows
SELECT e.id
FROM webhook_endpoints e
LEFT JOIN secret_usages su
  ON su.resource_kind = 'webhook_endpoint'
  AND su.resource_id = e.id::text
  AND su.slot = 'url'
WHERE e.url NOT LIKE 'https://secured.local/%'
  AND e.url IS NOT NULL
  AND su.id IS NULL;
```

## 5. Webhook endpoint signing secrets

```sql
-- Expected: 0 rows
SELECT e.id
FROM webhook_endpoints e
LEFT JOIN secret_usages su
  ON su.resource_kind = 'webhook_endpoint'
  AND su.resource_id = e.id::text
  AND su.slot = 'signing_secret'
WHERE e.signing_secret IS NOT NULL
  AND su.id IS NULL;
```

If non-zero: some endpoints have a signing secret in the legacy column without
a Secrets entry. These endpoints' outgoing webhook calls would fail signature
verification. Manually migrate or disable each listed endpoint.

## 6. Notification recipient addresses (webhook_url only)

The `address` column is shared between email and webhook_url recipients. Email
recipients' addresses are not moved to Secrets. Only webhook_url recipients'
addresses must have a corresponding Secrets entry.

```sql
-- Expected: 0 rows
SELECT r.id, r.channel
FROM notification_recipients r
LEFT JOIN secret_usages su
  ON su.resource_kind = 'notification_recipient'
  AND su.resource_id = r.id::text
  AND su.slot = 'address'
WHERE r.channel = 'webhook_url'
  AND r.address NOT LIKE 'https://secured.local/%'
  AND r.address IS NOT NULL
  AND su.id IS NULL;
```

## 7. Notification recipient signing secrets

```sql
-- Expected: 0 rows
SELECT r.id
FROM notification_recipients r
LEFT JOIN secret_usages su
  ON su.resource_kind = 'notification_recipient'
  AND su.resource_id = r.id::text
  AND su.slot = 'signing_secret'
WHERE r.channel = 'webhook_url'
  AND r.signing_secret IS NOT NULL
  AND su.id IS NULL;
```

## 8. Browsing identity authentication

Identities that have credential configuration (`bearer_token_ref` or
`basic_auth` in their config) must have a Secrets entry for the `authentication`
slot.

```sql
-- Expected: 0 rows
SELECT i.id
FROM browsing_profiles_identity i
LEFT JOIN secret_usages su
  ON su.resource_kind = 'browsing_identity'
  AND su.resource_id = i.id::text
  AND su.slot = 'authentication'
WHERE (i.config ? 'bearer_token_ref' OR i.config ? 'basic_auth')
  AND su.id IS NULL;
```

If non-zero: these identity profiles have credential configuration that is not
backed by a Secrets entry. The browsing execution will fail with a
`credential_resolution_failed` error for affected profiles.

## 9. Disabled sentinel inventory

Review any disabled sentinels before proceeding. These represent credentials
that failed migration and require manual remediation.

```sql
-- Informational: list all disabled sentinels and their assignments
SELECT s.name, s.disabled_at, su.resource_kind, su.resource_id, su.slot
FROM secrets s
JOIN secret_usages su ON su.secret_id = s.id
WHERE s.disabled_at IS NOT NULL
ORDER BY s.disabled_at;
```

For each sentinel: either reassign a valid Secret to the slot, or confirm the
resource can operate without that credential (e.g., the endpoint has been
decommissioned).

## Proceeding with cleanup

Once all queries above return zero rows or counts:

**In a release:**

```
bin/contexla eval "Contexla.Platform.Release.cleanup_migrate()"
```

**During development:**

```
mix ecto.migrate --migrations-path priv/repo/cleanup_migrations
```

Migrations 20261229000001–20261229000004 will run in sequence. Each migration
repeats the relevant subset of these checks and aborts with a descriptive error
if unprotected data is found, so they are safe to run even if this pre-flight
was skipped — they will simply fail rather than proceed.
