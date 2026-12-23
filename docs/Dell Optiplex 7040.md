---
title: Dell Optiplex 7040
tags: [hardware]
---

I have two Dell Optiplex 7040 Micros in my homelab, zeus and hermes. They both run Debian 13 (trixie) and both have 16GB of RAM. As they're x86 hosts, they perform the bulk of my compute heavy tasks.

## Specifications

| Hardware | Specification            |
| -------- | ------------------------ |
| CPU      | Intel i5-6500T           |
| RAM      | 16GB (2x 8GB), no ECC    |
| Storage  | 240GB SSD                |

## Notes

Press `F2` to enter the BIOS.

The nodes have no remote power control: Intel AMT is not set up. If a node stops responding, only its power button or the power socket can restart it.

The RAM has no ECC, so a memory fault is silent.

Both nodes have `btrfs-progs` installed by `ansible/playbooks/bootstrap.yaml`. The Synology CSI volumes are btrfs, so use it to grow a volume after its LUN is grown (`btrfs filesystem resize max <mount>`) and to scrub a volume (`btrfs scrub start -B -r <mount>`).
