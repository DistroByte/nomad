---
title: Vaultwarden
tags: [services, infrastructure]
---

[Vaultwarden](https://github.com/dani-garcia/vaultwarden) is an unofficial Bitwarden compatible server written in Rust. It has many capabilities that mimic [Bitwarden](https://bitwarden.com/) premium.

Vaultwarden is deployed and configured with the [vaultwarden](../jobs/vaultwarden/vaultwarden.hcl) job. Its data lives on the `vaultwarden` Synology CSI volume, and its secrets (admin token, SMTP, Yubico) are pulled from Consul KV.

## Backups

Vaultwarden's `/data` sits on the `vaultwarden` CSI volume, an iSCSI LUN on the [Synology DS920+](Synology%20DS920+.md).

The `backup` task in the same job runs once at start and then every 24 hours. It writes `db.<stamp>.sqlite3` (a copy made with the SQLite backup API) and `files.<stamp>.tar.gz` (attachments, sends, `config.json` and the RSA keys) to `/backups/vaultwarden`, and keeps the 7 newest of each. `restic-offsite` ships them to B2. See [Disaster Recovery](Disaster-Recovery.md) for the restore.

Before an upgrade, take a named copy from the `backup` task:

```sh
nomad alloc exec -task backup <alloc-id> \
  sh -c 'sqlite3 /data/db.sqlite3 ".backup /backup/db.pre-<version>.sqlite3"'
```

A named copy also matches `db.*.sqlite3`, so the rotation deletes it after 7 days.

## Configuration

Settings saved in the admin panel are written to `/data/config.json`, and that file overrides the environment from the job. At startup Vaultwarden logs which variables `config.json` overrides. Today that is every variable the job sets, so change these settings in the admin panel, or remove them from `config.json`.

## Security Concerns

Fail2ban is used to prevent brute forcing passwords. See [this guide](https://github.com/dani-garcia/vaultwarden/wiki/Fail2Ban-Setup) for more.
