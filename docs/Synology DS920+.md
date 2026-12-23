---
title: Synology DS920+
tags: [hardware]
---

Storage for my homelab is provided by a [Synology](https://www.synology.com/en-global) NAS with 16TB (4x4TB) of raw storage, configured in a RAID5 to allow for ~10.5TB of usable storage.

## Specifications

Detailed information on the [Synology DS920+ documents page](https://www.synology.com/en-global/support/download/DS920+?version=7.2#docs).

The NAS runs DSM 7.3. It has the 4 GB Synology RAM module plus a third-party 16 GB module (Crucial `CT16G4SFD8266`), with no ECC. The volume has an NVMe read-write (write-back) SSD cache. There is no UPS.

## iSCSI LUNs for Nomad

The Synology CSI driver creates one thin LUN per Nomad volume. All LUNs have the same target settings:

| Setting | Value | Effect |
|---|---|---|
| Backend | file, `Buffered-WCE` | The NAS acknowledges a write from RAM, before it is on disk |
| `emulate_sync_cache` | 0 | Probably makes a flush from the node a no-op (not proven) |
| Space reclamation (`emulate_tpu`) | 0 | A discard frees no space, so a LUN grows to the size of its filesystem |
| LUN file attribute | NOCOW | The NAS's own btrfs keeps no checksums for LUN data |

Two consequences:

- **An unclean NAS reboot can lose writes that a node was told were saved.** The node's iSCSI sessions recover inside `replacement_timeout` (120 s), so btrfs on the node sees no error. The damage shows later as checksum errors (`Errno 5`). This happened on 2026-12-19. After any unclean NAS reboot, run `btrfs scrub start -B -r` on every CSI mount.
- **Discards are useless writes.** The CSI volumes mount with `nodiscard`, and `fstrim` must not run on them. To get space back, turn space reclamation on in a planned window with the jobs stopped, then trim once.

LUN snapshots can be listed and deleted as root with `/usr/syno/bin/synowebapi --exec api=SYNO.Core.ISCSI.LUN method=list_snapshot version=1 src_lun_uuid='"<uuid>"'` (and `method=delete_snapshot ... snapshot_uuid='"<uuid>"'`). The 2025 snapshots were deleted on 2026-12-23, and the scheduled snapshot tasks are disabled.

## Changing a Nomad CSI volume

`nomad volume register` replaces the volume's `context` block completely. The repo's `.csi.hcl` files have no `context`, but the live Synology volumes carry `dsm`, `protocol` and four empty keys. Before a register, read the live context with `curl $NOMAD_ADDR/v1/volume/csi/<id>` and add it to the file. gerry and scrapbook have an empty context.

Mount options change only while the volume has no claims:

1. `nomad job stop -detach <job>`
2. Wait until the volume's `WriteAllocs` is empty.
3. `nomad volume register <file with context>`
4. `nomad job start <job>`

If a node dies, its lost allocations keep their volume claims, and `nomad volume detach` fails with `Unknown allocation`. Purge the dead node (`curl -X PUT $NOMAD_ADDR/v1/node/<full node id>/purge`), then run `nomad system gc`. Do this only when the node is really down. The node registers again when it boots.
