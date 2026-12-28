# Backup and restore

PostgreSQL and S3 Artifact storage form one recoverable installation. Backing up
only one side is insufficient: database rows contain Artifact metadata and SHA-256
references to objects stored in the S3 bucket.

## Backup

Artifact metadata and bytes must be captured at a consistent point. The simplest
approach is a maintenance-window backup:

1. Stop traffic and allow running Oban jobs to finish or stop the serving
   process cleanly.
2. Record the Contexla release version and exact Application, Integration,
   Tool package versions. Do not copy secret values into the manifest.
3. Create a PostgreSQL custom-format dump:

   ```powershell
   pg_dump --format=custom --file=contexla.dump $env:DATABASE_URL
   ```

4. Snapshot the S3 bucket. With AWS CLI:

   ```bash
   aws s3 sync s3://$CONTEXLA_ARTIFACTS_BUCKET ./artifact-backup \
     --endpoint-url $CONTEXLA_ARTIFACTS_ENDPOINT
   ```

   With SeaweedFS locally: archive the SeaweedFS data volume (`contexla_seaweedfs`).

5. Hash, encrypt, and move both the database dump and the artifact snapshot to
   approved backup storage, together with the non-secret version manifest.
6. Restart the service and verify readiness.

**Consistency requirement:** orphaned S3 objects (bytes with no metadata row) are
safe and can be cleaned up later. Orphaned metadata rows (database rows pointing to
missing S3 objects) cause download integrity errors. Always back up the database
_at least as recently_ as the S3 snapshot, and prefer capturing both simultaneously.

## Restore

Restore into an empty, isolated installation first:

1. Provision a compatible PostgreSQL server and an empty database.
2. Provision an empty S3 bucket (or SeaweedFS volume) accessible via the same
   endpoint credentials.
3. Restore PostgreSQL with `pg_restore` using the new target connection:

   ```bash
   pg_restore --dbname=$DATABASE_URL contexla.dump
   ```

4. Restore S3 objects from the artifact snapshot:

   ```bash
   aws s3 sync ./artifact-backup s3://$CONTEXLA_ARTIFACTS_BUCKET \
     --endpoint-url $CONTEXLA_ARTIFACTS_ENDPOINT
   ```

5. Install the recorded Contexla release and exact trusted package versions.
6. Configure process-level secrets (`SECRET_KEY_BASE`, `CONTEXLA_ENCRYPTION_KEY`,
   `CONTEXLA_ARTIFACTS_*`). Restore the encryption key from the approved secret
   backup when encrypted Connection data exists; it must not be regenerated for
   an existing database.
7. Run `Contexla.Release.migrate_all()` only when intentionally upgrading the
   restored installation.
8. Run `Contexla.Release.diagnostics()`, start the service without public traffic,
   and verify authentication, Artifacts, Instances, and recent Runs.
9. Record restore duration and evidence before promoting the installation.

Never test restore by overwriting the only production database or S3 bucket.
