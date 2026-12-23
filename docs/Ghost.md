---
title: Ghost (Photo Site)
tags: [services, database]
---

# Ghost (Photo Site)

Ghost blog running at `photo.james-hackett.ie` from `jobs/photo-site/photo.hcl`. MySQL runs on a **host volume on hermes** (local SSD, not NAS) for I/O performance. Ghost content (themes, images, uploads) remains on a Synology CSI volume.

A second Ghost site, scrapbook (`scrapbook.james-hackett.ie`, `jobs/scrapbook/scrapbook.hcl`), uses SQLite (`content/data/ghost.db`) on its own Synology CSI volume. It is a private site: visitors get a password page at `/private/`. The password is set in Ghost Admin, not in the repo or Consul KV.

## Job Layout

The `photo` job has two groups:

| Group | Tasks | Placement |
|---|---|---|
| `web` | `website` (Ghost), `analytics` (traffic analytics) | hermes, because of the job-level constraint |
| `db` | `database` (MySQL) | hermes, because the `photo-mysql` host volume exists only there |

Ghost finds MySQL through the `photo-mysql` Consul service. Ghost's env template renders the host and port from that service, so the `db` group can restart on its own and Ghost follows it.

MySQL is in its own group so that a change to Ghost replaces only the `web` group. The database keeps running.

The `web` group uses restart mode `delay`, not `fail`. If Ghost starts before `photo-mysql` is in Consul, the template renders no database host and Ghost fails. The task keeps retrying, and it restarts again when the service registers.

## Storage Layout

| Volume | Type | Location | Contents |
|---|---|---|---|
| `photo` | CSI (Synology) | NAS | Ghost content: themes, images, files |
| `photo-mysql` | Host volume | hermes `/opt/nomad/volumes/photo-mysql` | MySQL data directory |

## Updating Ghost

1. Take a fresh MySQL dump: `nomad job periodic force photo-backup`. Check that the newest `backup.<stamp>.sql.gz` in `/volume1/data/photo-mysql-backup` on dionysus ends with `-- Dump completed`.
2. For scrapbook, copy `content/data/ghost.db` with the SQLite backup API to `/backups/scrapbook-pre-<version>-<stamp>/`.
3. Change the image tag in the job file. `force_pull` is off, because the tags are pinned.
4. Run `nomad job plan`, then `nomad job run`. Ghost runs its database migrations at boot.
5. Check the site version with `curl https://photo.james-hackett.ie/ghost/api/admin/site/`.

A replacement of the `web` group takes photo offline for about 25 seconds (measured 2026-12-23):

- About 18 seconds: Nomad moves the `photo` CSI volume from the old allocation to the new one.
- About 4 seconds: Ghost boots.
- The rest: Traefik picks up the change from Consul. It polls the catalog every 15 seconds.

The wrapper script passes SIGINT and SIGTERM on to Ghost, so a stop takes about 1 second. The `website` task has no `shutdown_delay`, because with one instance it only adds offline time.

## Backups

Daily at 04:00 via the `photo-backup` periodic job. Dumps are written (gzipped) to the NAS at `dionysus.internal:/volume1/data/photo-mysql-backup/` and retained for 7 days.

To trigger a manual backup:
```bash
nomad job periodic force photo-backup
```

To restore from a backup, use the allocation of the `db` group:
```bash
# Get the running allocations; use the one in task group "db"
nomad job status photo

# Copy the dump into the database container and restore
nomad alloc exec -task database <db-alloc-id> \
  sh -c 'mysql -u root -p"$MYSQL_ROOT_PASSWORD" < /tmp/backup.sql'
```

## Migrating MySQL Data (Host Volume)

If hermes needs to be rebuilt or the MySQL data needs to be moved:

1. Dump the database before stopping the job:
```bash
nomad alloc exec -task database <db-alloc-id> \
  sh -c 'mysqldump -u root -p"$MYSQL_ROOT_PASSWORD" --single-transaction --no-tablespaces "$MYSQL_DATABASE"' \
  > /tmp/ghost-mysql-backup.sql
```

2. Stop the job, recreate the host volume directory on the new node, redeploy:
```bash
nomad job stop photo
# provision new host volume directory (run ansible or manually):
# mkdir -p /opt/nomad/volumes/photo-mysql && chown 999:999 /opt/nomad/volumes/photo-mysql
nomad job run jobs/photo-site/photo.hcl
```

Stop the whole job before a change that moves MySQL. Two MySQL containers must never start on the same data directory.

3. Restore the dump:
```bash
nomad alloc exec -task database <new-db-alloc-id> \
  sh -c 'mysql -u root -p"$MYSQL_ROOT_PASSWORD"' < /tmp/ghost-mysql-backup.sql
```
