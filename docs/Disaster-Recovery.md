# Disaster Recovery

How to rebuild from offsite state, in dependency order. The design goal: every
step here must work with the home LAN, the Nomad cluster, and the tailnet all
dead.

## The circular dependency, and its escape hatch

The Ansible vault password lives in Bitwarden — which is Vaultwarden, hosted on
the cluster. Restoring Vaultwarden needs Ansible, which needs the vault
password, which is in Vaultwarden. The circle is broken by an **offline copy**
(paper, or an age-encrypted file kept off this infrastructure) of exactly
these secrets:

1. Ansible vault password (Bitwarden item "Nomad Ansible Vault Key")
2. `restic` repository password for the homelab repo (`restic/password` in Consul KV)
3. `restic` repository password for the headscale repo (`vault_headscale_restic_password`)
4. Backblaze B2 key id + application key
5. Bitwarden **master password** (nothing restores your ability to read the vault if this is gone)
6. Paperless export passphrase (`paperless/export/passphrase` in Consul KV) - the
   encrypted manifest cannot be imported without it

Keep the copy current: when any of these rotate, rotate the offline copy the
same day.

## Reaching the estate

| From | To | How |
|---|---|---|
| Home LAN | anything | direct: zeus `192.168.0.3`, hermes `192.168.0.4`, dionysus `192.168.0.5` |
| Anywhere | observability.cloud | `ssh ubuntu@132.226.210.138` (public IP) |
| Anywhere | worker.cloud | `ssh ubuntu@141.147.74.4` (public IP) |
| Off the LAN | zeus, hermes | `ssh -J ubuntu@132.226.210.138 distro@192.168.0.3`, through observability's subnet route |
| Off the LAN | Ansible | `ansible-playbook -i ansible/hosts -i ansible/inventory-away.yaml ...` |
| Off the LAN | Nomad and Consul CLIs | ssh to observability.cloud, then `NOMAD_ADDR=http://100.64.0.7:4646` (Nomad binds only the tailnet address there); `consul` works as-is |

The homelab key is in the Bitwarden SSH agent, and `~/.ssh/config` pins the
1Password agent, so add `-o IdentityAgent=~/.bitwarden-ssh-agent.sock` to any ssh
that gets `Permission denied (publickey)`. Check `tailscale switch --list`
before trusting a `100.64.0.x` result: the Mac client drifts back to the work
tailnet, whose addresses overlap.

Ansible runs need Bitwarden unlocked, because `vault-password.sh` reads the
vault password from it. If Vaultwarden itself is down, use the offline copy
below.

## Cluster secrets

| Secret | Lives in | Notes |
|---|---|---|
| Consul gossip key | ansible-vault `vault_consul_encrypt_key` (`ansible/group_vars/all.yaml`) | |
| Nomad gossip key | ansible-vault `vault_nomad_encrypt_key` (same file), since 2026-11-30 | |
| Consul CA and server cert | zeus `/etc/consul.d/tls/`, root and consul only | **Not backed up.** If zeus's disk is lost, a new CA has to be minted and redeployed to all three servers |

Both gossip keys sit in the repo encrypted, so the offline vault password is
enough to recover them. A running server also reports its gossip key with
`nomad operator gossip keyring list` and `consul keyring -list`.

The `encrypt` setting is read only on a server's first start with a key. After
that, the keyring file in its data dir wins (`/opt/nomad/server/serf.keyring`,
`/opt/consul/serf/local.keyring`). A server rebuilt with an empty data dir
picks the key up from the config the playbook writes. Rotate with the keyring
commands, not by editing the vault value.

### Cluster settings that live only in Raft

Memory oversubscription is on, set on 2026-12-22 with:

```sh
nomad operator scheduler set-config -memory-oversubscription=true
```

The photo, paperless, immich and synology-csi-controller jobs reserve their real memory use and set `memory_max` as the hard limit. If the Nomad state is rebuilt, run the command again before you deploy them. Without it, Nomad ignores `memory_max` and each task gets only its reservation.

### Changing a cluster-wide secret (gossip key, TLS)

Restart **all three servers inside one short window**, not one per playbook run.
A server can only name the leader if the leader is one of its gossip members.
While some servers have the new key and some don't, the servers with the key
answer "No cluster leader", and so does the playbook's raft check. On
2026-11-30 hermes sat like that for 9 minutes. The leader then saw hermes's
client as gone and moved its allocations, so every service on hermes restarted
once.

Turn off autopilot dead-server cleanup for the duration, so a server that
drops out of gossip isn't removed from raft:

```sh
nomad operator autopilot set-config -cleanup-dead-servers=false
# ... roll the change ...
nomad operator autopilot set-config -cleanup-dead-servers=true
```

### After any mass restart

Check `nomad job status` for allocations with desired `run` but status
`failed`. Immich's workers render `DB_URL` from the Consul service
`immich-postgres`. If they start while the primary is down, the variable comes
out empty, they fail on the hostname `database`, and they stay dead after
postgres returns. Fix:

```sh
nomad job eval -force-reschedule immich
```

This holds until the immich job waits for its database itself (open task).

After a cold boot, also check the Synology CSI node plugin on each node with
`nomad alloc logs -stderr <plugin alloc>`. A plugin that started before DSM
stays broken, and every mount on that node fails with `Volume[<uuid>] is not
found`. Restart that plugin alloc, then `nomad job eval -force-reschedule` the
jobs that failed to mount.

### After an unclean NAS reboot

dionysus acknowledges iSCSI writes from RAM. After an unclean reboot, the nodes can carry on with no error while blocks on their volumes are zeros or stale. Run a read-only scrub on every CSI mount on both nodes:

```sh
sudo btrfs scrub start -B -r <staging mount>
```

`btrfs device stats` is not enough, because it counts only errors that a read has already hit. See [Synology DS920+](Synology%20DS920+.md) for the LUN settings behind this.

### If a node dies

The lost allocations keep their CSI volume claims, so their jobs can't move to the other node. Purge the dead node and run a GC, as described in [Synology DS920+](Synology%20DS920+.md). Jobs pinned to the dead node stay down: home-assistant and unifi to zeus (the ConBee stick and port 8443), and the immich replica to zeus.

## What is backed up, where

| Data | Produced by | Lands in | Shipped offsite by |
|---|---|---|---|
| Headscale db.sqlite + noise key + config | systemd timer on worker (`headscale-backup.timer`) | B2 `<bucket>/headscale` | itself (direct, never via tailnet) |
| Vaultwarden sqlite + attachments/keys | `backup` task in `jobs/vaultwarden/vaultwarden.hcl` | `/backups/vaultwarden` | `jobs/backup/restic-offsite.hcl` |
| Paperless full export | `exporter` task in `jobs/paperless/paperless.hcl` | `/backups/paperless` | restic-offsite |
| Immich Postgres dumps | `jobs/immich/immich-backup.hcl` (03:00) | CSI `immich-postgres-backup` | restic-offsite |
| Ghost/photo MySQL dumps | `jobs/photo-site/photo-backup.hcl` (04:00) | CSI `photo-mysql-backup` | restic-offsite |
| Home Assistant / z2m backups | the apps themselves | `/backups/{home-assistant,zigbee2mqtt}` | restic-offsite |

Home Assistant keeps 3 automatic backups, and it counts a failed backup's partial tar as one of them. After a run of failures, a good backup can push the last good ones out. Check `last_completed_automatic_backup` in `/config/.storage/backup`, not the file list. If the recorder database was moved aside as `home-assistant_v2.db.corrupt.*`, every backup fails with `Errno 5` until that file leaves `/config`.

The Pi-hole pair on hermes/zeus was decommissioned on 2026-09-14 and its
Teleporter backup job removed with it. **dionysus (192.168.0.5) is now the only
resolver and nothing backs it up** — it is a Synology package outside this
repo's reach, so its blocklists, groups and local records exist in exactly one
place. Export it by hand from the UI, or give it a job, before treating the
table above as complete. The final snapshot of the decommissioned pair's data
in `/backups/decommissioned` was deleted on 2026-12-23.

`restic-offsite` runs at 05:00 and ships everything above (plus anything else
under `/backups`) to B2. Every producer POSTs a Gatus heartbeat on success —
group `backups` on the external monitor; a silent day pages via ntfy.

## Restore order

1. **Headscale first** — nothing else is reachable remotely without the tailnet.
   On a fresh VM (or the rebuilt worker):

   ```sh
   export RESTIC_REPOSITORY='s3:https://s3.<region>.backblazeb2.com/<bucket>/headscale'
   export RESTIC_PASSWORD='<from the offline copy>'
   export AWS_ACCESS_KEY_ID='<b2 key id>' AWS_SECRET_ACCESS_KEY='<b2 app key>'
   restic restore latest --target /tmp/hs-restore
   mkdir -p /opt/headscale/data
   cp /tmp/hs-restore/**/db.sqlite /tmp/hs-restore/**/noise_private.key \
      /tmp/hs-restore/**/config.yaml /opt/headscale/data/
   ```

   Point public DNS `headscale.dbyte.xyz` + `headplane.dbyte.xyz` at the host,
   then run `ansible-playbook -i ansible/hosts ansible/playbooks/headscale.yaml`.
   Nodes reconnect on their own — the noise key and DB are their identity.

2. **Tailnet nodes** come back as headscale returns; verify with
   `headscale nodes list` (alias `hs` on worker).

3. **Vaultwarden** — restore the newest dump onto the volume:

   ```sh
   restic restore latest --target /tmp/lab-restore --include '/data/backups/vaultwarden'
   # newest db.<stamp>.sqlite3 is a ready-to-use database file:
   cp '/tmp/lab-restore/.../db.<stamp>.sqlite3' <vaultwarden volume>/db.sqlite3
   tar xzf '/tmp/lab-restore/.../files.<stamp>.tar.gz' -C <vaultwarden volume>/
   ```

   Once Vaultwarden serves again, `ansible/vault-password.sh` works and the
   rest of the estate can be driven by Ansible + Nomad normally.

4. **Databases** — Immich: `gunzip -c backup.<stamp>.sql.gz | psql -U <user>`
   against a fresh primary before starting the server task. Photo MySQL: same
   shape with `mysql`. Paperless: run `document_importer --passphrase
   '<paperless/export/passphrase>'` against the restored export directory;
   the import fails without it because the manifest holds encrypted fields.

## Rules that keep this recoverable

- Never restart `tailscaled` over a tailnet-routed connection (docs/Headscale.md).
- The headscale backup never touches the tailnet or Consul KV; its secrets live
  only in `/etc/headscale-backup.env` on worker and in ansible-vault.
- Test a restore (at minimum: `restic restore latest` of the vaultwarden dump
  and the headscale db to a scratch directory) after first setup, then
  quarterly.
