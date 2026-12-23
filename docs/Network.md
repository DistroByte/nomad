# Home network

The house sits behind an EdgeRouter X (since 2026-10-14) on Blacknight Home
Fibre 500, with a static IPv4 (`185.152.73.180`) and a static IPv6 that is not
yet enabled. The ERX config itself is the source of truth for the router; this
page covers why it is shaped the way it is and what is left to do.

## Layout

| | |
|---|---|
| WAN | `eth0` VLAN 10, PPPoE (`pppoe0`), MTU 1492, MSS clamp 1452 |
| LAN | `switch0` (`eth1`–`eth4`) carries `10.42.0.1/24` **and** `192.168.0.1/24` |
| Clients | `10.42.0.0/24`, ERX DHCP `.100`–`.200`, search domain `internal`, DNS `192.168.0.5` |
| Infrastructure | still `192.168.0.0/24`: zeus `.3`, hermes `.4`, dionysus `.5` (static on the hosts) |
| Reservations | usw-lite `10.42.0.2`, uap6 `10.42.0.8`, archdesktop `10.42.0.12` |
| Resolver | Pi-hole on dionysus. The ERX does no DNS forwarding and resolves via `9.9.9.9` itself |
| Tailnet routes | `10.42.0.0/16` and `192.168.0.0/24` via zeus (primary) and hermes (standby, also the exit node). Approve the *full* list per node — `approve-routes` replaces it (`docs/Headscale.md`). Neither node accepts routes |
| IPv6 | off on the ERX. `WANv6_IN`/`WANv6_LOCAL` exist, default drop |
| Management | `ssh ubnt@10.42.0.1` (also answers on `192.168.0.1`) |

The two subnets share one L2 and the ERX routes between them, so a client on
`10.42.0.x` reaches the infrastructure on `192.168.0.x` without anything
special. That is what lets the infrastructure renumber happen later, in one
window (below).

## Addressing

`10.42.0.0/16` is reserved for the homelab; `10.42.0.0/24` is what is
configured. Growth means more segments, not a wider mask: VLAN *N* becomes
`10.42.N.0/24` on `switch0.N`. Putting `/16` on `switch0` itself would make the
first VLAN another renumber. The tailnet route is advertised as the `/16` once,
so a new VLAN never touches route approval.

**Nothing inside `10.0.0.0/16`.** The Oracle VCN is `10.0.0.0/16` (subnet
`10.0.0.0/24`, observability `10.0.0.59`, worker `10.0.0.97`, gateway
`10.0.0.1`), and observability runs `accept_routes: true` because Gatus checks
LAN addresses. An overlapping tailnet route lands in table 52, ahead of
observability's own subnet and default route. OCI subnets are immutable and the
Micro instances have a single VNIC, so moving the VCN would mean new public
IPs everywhere they are pinned. **Never advertise `10.0.0.0/8`** either: a
roaming client that accepts it loses every other `10.x` network it touches.

## Ingress

The ERX forwards 80, 443 and 64738 (TCP+UDP) to hermes `192.168.0.4`, with
hairpin NAT. Public names resolve to the home IP; the Oracle relay
(`132.226.210.138`) is warm standby and serves every public router too.

Traefik decides what is public, not DNS:

- **Public** routers opt in with
  `traefik.http.routers.<name>.entrypoints=websecure,websecure-proxied`, and
  their name goes in `terraform/cloudflare/records-public.tf`.
- **Private** routers carry `traefik.http.routers.<name>.middlewares=internal-only@file`
  (LAN, `10.42.0.0/16`, tailnet). They have no public DNS record and answer 403
  from the internet even to a hand-written `Host` header.
- `websecure-proxied` (the relay's PROXY-protocol entrypoint) is not
  `asDefault`, so a router with neither tag is reachable from the LAN and
  the home IP but not through the relay. New services start that way.

Failover to the relay is pointing the public records at `132.226.210.138`
(`var.ingress_ipv4` in both terraform roots; `pint.ing` lives on NS1).

## Pi-hole overrides

Each `address=/<name>/192.168.0.4` for a **leaf** name has a matching
`local=/<name>/`. Without it dnsmasq forwards AAAA and HTTPS queries upstream,
caches Cloudflare's answer, and starts answering A lookups from that cache —
about a third of answers used to go to the relay. **Never `local=` a zone
apex**: it answers every type for the whole zone locally, so SOA/MX/TXT vanish
on the LAN, which broke Traefik's ACME zone lookup on 2026-10-14 and got
`*.james-hackett.ie` rate-limited. Traefik's DNS challenge now uses public
resolvers regardless.

The pairs are needed for TCP and UDP routers too, not just `Host()` rules.
Hairpin NAT to the home IP times out from `192.168.0.0/24`, because hermes
answers on the same subnet and the reply bypasses the ERX, so a job that
reaches a service by its public name fails without one. `mumble.dbyte.xyz` was
missing until 2026-10-23, and gerry crash-looped on
`failed to create mumble session` until it was added.

## Traps

- **A static config file doesn't prove a static address.** hermes and zeus had
  `inet static` in `/etc/network/interfaces` and a `dhclient` still running from
  boot. At the first renewal after the ERX went in, zeus swapped `192.168.0.3`
  for a `10.42` lease, Consul and Nomad (two voters, no tolerance) lost quorum,
  and Nomad rescheduled half the cluster. Check `pgrep -a dhclient` is empty and
  `ip -4 addr` shows `valid_lft forever`. To retire a stray client keep the
  address: `kill -9` it (a clean stop runs the release script), then
  `ip addr change <addr>/24 dev <if> valid_lft forever preferred_lft forever`.
- **A lost Traefik allocation loses its certificates.** `ephemeral_disk`
  migrates on a normal update, not when the allocation is marked lost.
- **Nomad does not restart a dead device plugin.** If home-assistant won't place
  after an outage, check zeus reports the ConBee (`1cf1/0030`) under
  `nomad node status -self -verbose`; `systemctl restart nomad` on zeus brings
  the USB plugin back.
- **eth1 negotiating 100 Mb/s means a bad cable or seating**, and the flapping
  that comes with it drops large packets — which looks like an MTU or `hwnat`
  fault and is neither. Check `show interfaces ethernet eth1 physical`.
- **ERX config hygiene:** `commit-confirm 5` for anything touching interfaces,
  firewall or NAT; `commit` and `save` as separate steps (a failed commit still
  saves the previous config). On EdgeOS v3.0.0, `commit-confirm 5` restarts the
  router if it gets no `confirm` within 5 minutes, so run `confirm` in the same
  session. Exactly one PPPoE unit 0, and `port-forward
  wan-interface` must be `pppoe0`. `hwnat` is the only offload engine on this
  platform.

## Remaining: the infrastructure renumber

dionysus, zeus and hermes move to `10.42.0.5/.3/.4` together, in one window,
**after Phase 5**. Once every Consul and Nomad server advertises its tailnet IP,
the LAN renumber no longer touches Raft: no `peers.json` recovery, and the
third voter keeps 2/3 quorum while one home node is moved at a time. Doing it
the other way round changes every voter's address twice.

dionysus cannot go first. It is the block storage under most of the cluster.

### Inventory (2026-11-29, read-only)

| What | Holds `192.168.0.x` | Change |
|---|---|---|
| Synology iSCSI volumes with `"dsm": "192.168.0.5"` in their context: actual-budget, beszel, homeassistant, mqtt, paperless, photo, unifi, unifi-mongo, vaultwarden, z2m | volume context (immutable) | `nomad volume deregister` + `register` with the job stopped; the LUN is untouched |
| Synology volumes gerry, scrapbook | empty context, but their sessions still go to `192.168.0.5` | hypothesis: the node plugin finds DSM through `--client-info`, so they follow the controller change. Confirm by restarting gerry in the window and checking `iscsiadm -m session` |
| NFS CSI volumes (immich-data, immich-homes, immich-postgres-backup, photo-mysql-backup) | nothing: they use `dionysus.internal` | follows `hosts-records.yaml` |
| iSCSI sessions | zeus: z2m, unifi-mongo, homeassistant, unifi, mqtt, paperless. hermes: gerry, vaultwarden, beszel, actual-budget, photo, scrapbook | stop the jobs first. Afterwards check `/etc/iscsi/nodes` for leftover `192.168.0.5` records, which would retry at boot |
| `/etc/fstab` on zeus and hermes (not in the repo) | `/backups`, `/data`, `/media/nas`, `/media/college` from `192.168.0.5` | switch to `dionysus.internal` before the window |
| DSM NFS exports | `data`, `media`, `personal`, `homes`, `backups` allow `192.168.0.0/24` only | add `10.42.0.0/16` before the window |
| `jobs/csi/synology-csi-controller.hcl` | `--client-info` host `192.168.0.5:5000` | in the window |
| Beszel hub systems (PocketBase, not the repo) | hermes, zeus, dionysus registered by LAN IP | `PATCH /api/collections/systems/records/<id>` after the move |
| Home Assistant `.storage` | `http` trusted proxy `192.168.0.4/32` (Traefik on hermes); `synology_dsm` and `jellyfin` integrations at `192.168.0.5` | add `10.42.0.4/32` as a second trusted proxy before the window, or HA answers 400 to every proxied request; repoint the integrations after |
| ERX | port forwards 80, 443, 64738 and hairpin NAT to `192.168.0.4`; DHCP `dns-server 192.168.0.5` | in the window, with `commit-confirm` |
| UniFi devices | inform URL on zeus | `set-inform http://10.42.0.3:8080/inform` before and after zeus moves |

Consul KV holds no `192.168.0.x` values. The unmanaged OpenVPN server on zeus
was removed on 2026-11-29.

### Before the window (additive, safe any time)

1. Done 2026-11-29: `10.42.0.0/16` added to the five DSM NFS exports
   (`synowebapi` `SYNO.Core.FileServ.NFS.SharePrivilege` `save` replaces the
   whole rule list, so load, append, save).
2. Done 2026-11-29: the `/etc/fstab` NFS lines on zeus and hermes use
   `dionysus.internal` (old copies at `/etc/fstab.bak.20261129`).
3. Done 2026-11-29: Home Assistant trusts `10.42.0.4/32` as well. HA keeps
   HTTP settings in `.storage/http`; change them with the websocket
   `http/config/configure` (restarts HA, auto-reverts) then
   `http/config/promote`.
4. Done 2026-11-29: the orphaned `headscale` CSI volume and its LUN deleted.
5. Write the repo sweep (below) on a branch, after Phase 5 has merged.

### The window

1. Snapshot Consul and Nomad. Confirm `operator raft list-peers` shows three
   voters on tailnet addresses.
2. Stop the CSI-backed jobs; dump the ten volume specs for re-registration.
3. dionysus: DSM static `10.42.0.5/24`, gateway `10.42.0.1`, DNS `127.0.0.1`;
   update the `address=` lines and Pi-hole's `dns.hosts`; ERX DHCP
   `dns-server 10.42.0.5`.
4. zeus, then hermes, one at a time: static `10.42.0.3/.4`, gateway
   `10.42.0.1`; check `pgrep -a dhclient` is empty and `valid_lft forever`.
   Move the ERX port forwards and hairpin NAT with hermes.
5. Merge the repo sweep; re-run `hosts-records.yaml`, `dns.yaml`,
   `configure-nomad-consul.yaml`, `gatus.yaml`, `beszel-agent.yaml`; deploy the
   CSI controller; re-register the ten volumes; start the jobs.
6. Fix the state outside the repo: Beszel systems, HA integrations, UniFi
   inform.
7. Verify: Gatus all green; `consul`/`nomad operator raft list-peers`; CSI
   plugins healthy and a volume job places; gerry restages against
   `10.42.0.5`; `docker run --rm alpine getent hosts deb.debian.org` on a node
   (the container DNS path breaks quietly).
8. After a quiet week: `delete interfaces switch switch0 address
   192.168.0.1/24`, drop `192.168.0.0/24` from the tailnet routes and the NFS
   exports, raise the DHCP lease from 600s.

Rollback before step 3 costs nothing. After step 4, put the hosts back on
their old addresses; Raft is unaffected because it runs over the tailnet.

### Repo sweep

`10.42.0.0/24` where it means this segment, `10.42.0.0/16` where it means the
homelab:

| Where | What |
|---|---|
| `ansible/hosts` | `ansible_host` for zeus, hermes |
| `ansible/group_vars/nomad.yaml` | `hosts_internal_records` |
| `ansible/host_vars/{hermes,zeus}.yaml` | `tailscale_advertise_routes` (`/16`) |
| `ansible/playbooks/dns.yaml` | `pihole_api`, the `dig` target |
| `ansible/playbooks/templates/consul/consul.hcl.j2` | `recursors`, and `bind_addr` filter (`/24`), or `bind_addr` if Phase 5 left it on the LAN |
| `external/headscale/config.yaml` | `nameservers.global` — and hand-apply on worker (headplane owns the live file) |
| `external/gatus/config.yaml` | `internal` group, private-app `dns-resolver` |
| `external/dionysus/deploy.sh` | default `DIONYSUS_HOST` |
| `external/dionysus/beszel-agent/docker-compose.yaml` | `LISTEN` |
| `external/dionysus/pihole/docker-compose.yaml` | `ServerIP` |
| `jobs/traefik.hcl` | `trustedIPs`, `internal-only` (drop `192.168.0.0/24`), synodrive/video backends |
| `jobs/csi/synology-csi-controller.hcl` | DSM host |
| `jobs/paperless/paperless.hcl` | `PAPERLESS_ALLOWED_HOSTS` |
| comments | `ansible/host_vars/{hermes,observability.cloud}.yaml`, `ansible/playbooks/gatus.yaml`, `external/gatus/docker-compose.yml` |
| `docs/{DNS,Headscale,Disaster-Recovery,Redesign-Plan}.md`, `docs/adr/0001-*.md` | prose |

## Adding a segment

Third octet = VLAN ID:

```
set interfaces switch switch0 vif 20 address 10.42.20.1/24
set interfaces switch switch0 vif 20 description 'IoT'
set service dhcp-server shared-network-name IOT subnet 10.42.20.0/24 default-router 10.42.20.1
set service dhcp-server shared-network-name IOT subnet 10.42.20.0/24 dns-server 10.42.0.5
set service dhcp-server shared-network-name IOT subnet 10.42.20.0/24 start 10.42.20.100 stop 10.42.20.200
set interfaces switch switch0 vif 20 firewall in name IOT_IN
```

Tag the port on the UniFi switch and write `IOT_IN` to allow DNS to dionysus
and the internet but not the rest of `10.42.0.0/16`. The tailnet `/16` already
covers it.
