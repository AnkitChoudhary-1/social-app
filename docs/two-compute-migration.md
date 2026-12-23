# Two-compute deployment and database migration

## Intended layout

- API: existing `social-app-api` Docker app on account `oneuileaker`, Prague,
  currently 512 MiB RAM and 50% CPU. This plan does not resize it.
- Database: new persistent `social-app-db-compute` on account `hexa11121`,
  Prague, using the allocation freed by deleting Code Shelf: 4096 MiB RAM,
  125% CPU, and 15360 MiB disk.
- Media: retain the existing private U3 bucket.
- Existing managed PostgreSQL remains authoritative until the final cutover.

These are two separate accounts and networks. A shared region or the same
`Default` team name does not imply private connectivity.

## Provisioning blocker

On 2026-12-23, creation of the database compute failed with both Debian 13
and Ubuntu 24.04 in Prague:

> The hosting panel could not confirm creation. Check Apps before retrying.

The account's server list remained empty after each failure. Earlier attempts
through the console also failed, including explicit placement on `cz-prg04`.
Resolve the hosting-panel error before creating more instances. Check the app
and server lists before any retry to avoid duplicate hosts.

An administration SSH key named `social-app-admin` is registered on the database
account. Its private key is outside this repository. Never copy it into the app
image, commit it, or use it as the API's database credential.

## Preparation gates

1. Confirm creation, allocated resources, persistent disk paths, and reboot
   behavior. Verify SSH host identity through an independent trusted source.
2. Check the source PostgreSQL major version. At the last inspection it was 17;
   recheck before installing the target and selecting dump/restore tools.
3. Establish and test an authenticated private connection between the accounts,
   or another explicitly reviewed secure transport. Do not assume Altare's
   account-local `.internal` names are reachable across accounts.
4. Do not expose an unrestricted PostgreSQL listener. Require verified TLS
   (`verify-full` with the correct CA and hostname) on any TCP connection outside
   a verified private transport, plus source restrictions and SCRAM authentication.
   If the platform cannot enforce those restrictions, stop and revise the design.
5. Use separate administrative and application database roles. The current API
   runs migrations at startup, so its role needs schema-change privileges until
   migrations are moved to a separate deployment step; do not grant superuser.
6. Keep credentials in approved encrypted platform variables or an equivalent
   secret store. Never print full Docker app JSON, environment values, database
   URLs, dumps, or tokens to tool output. Do not put secrets in command arguments.
7. Configure PostgreSQL startup supervision and verify recovery after a restart
   before importing production data. Confirm the host is persistent rather than
   an expiring Altare Go machine.

## Backup and rehearsal

1. Check database size, extensions, locale, schema migrations, and available disk
   without reading user content. Leave room for data, indexes, WAL, logs, and
   backup/restore workspace; 15 GiB is a fixed capacity, not all usable for data.
2. Take a source platform backup and a consistent logical backup using compatible
   tools. Store the logical backup outside the repo with restrictive permissions
   and encryption at rest. Record backup time and successful exit status without
   logging credentials or data.
3. Restore into an isolated target database. Never restore over the source.
4. Validate schema, constraints, migration records, and row counts in a consistent
   snapshot. Count comparison during ongoing writes is not a final integrity check.
5. Test the API against the restored database in isolation. Disable outbound email
   and production media writes/deletes in the rehearsal environment. A database
   copy still contains real sessions, users, and media references.
6. Verify authentication, token refresh, feed pagination, follows, likes, comments,
   notifications, ownership checks, and read-state transitions. Do not run the
   repository's destructive integration tests against source or restored user data.
7. Configure automated encrypted off-host backups, a retention policy, disk-space
   alerts, and a restore drill. A backup only on the compute's disk is insufficient.
   Define acceptable data loss and restore time with the owner before cutover.

## Final cutover (requires a scheduled write pause)

The application has no live-replication or read-only-maintenance mechanism in this
plan. An initial dump taken while users are writing is only a rehearsal copy.

1. Agree on a maintenance window and obtain approval for pausing the named API.
2. Pause all source writers, including background jobs and other API instances.
   Confirm the source no longer receives application writes.
3. Take a fresh final backup, restore it into a clean target database, and repeat
   the integrity checks. Do not merge rehearsal and final data.
4. Update only the API's database connection secret to the verified target endpoint.
   Retain the API domain and U3 configuration. Reconcile obsolete `PG*` variables
   and document which connection configuration is authoritative without printing it.
5. Start the API, confirm migrations complete, and verify health plus authenticated
   workflows before allowing general writes. Unauthenticated `401` responses alone
   do not establish database or feature correctness.
6. Reopen traffic and monitor errors, connection usage, memory, disk/WAL growth,
   and request latency. Record the actual cutover and backup timestamps.

## Rollback boundary

- Before accepting target writes: switch the API back to the unchanged source
  connection and resume it after checking health.
- After accepting target writes: do not simply switch back. That would lose new
  writes. Pause writers again and reconcile or migrate target changes first.
- Retain the old managed database and backups until verification and the agreed
  retention window are complete. Deleting any old resource requires explicit
  approval naming that resource.

## Completion evidence

- Confirmed API and database compute identities and resources.
- Verified secure network path and PostgreSQL authentication.
- Successful backup and restore drill, with off-host backup scheduling.
- Final schema/migration and consistent row-count checks.
- Authenticated API smoke tests and Flutter connection to the unchanged API URL.
- Monitoring and a documented rollback boundary.

Until these gates are satisfied, describe the migration as pending, not deployed.
