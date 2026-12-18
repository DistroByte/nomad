# Resilient Homelab Redesign

## Status (2026-11-29)

Checked against the repo and TaskNotes, not the live cluster.

| Phase | State |
| --- | --- |
| 0 - Hygiene | Done 2026-09-08 |
| 1 - Backups | Done in the repo: `jobs/backup/restic-offsite.hcl`, `docs/Disaster-Recovery.md`, Gatus heartbeats for offsite, vaultwarden, paperless and headscale |
| 2 - Terraform | Mostly done: Cloudflare records imported (`terraform/cloudflare/records-public.tf`); reconciling with the live DNS is still open |
| 3 - DNS layer | Reversed 2026-09-14; dionysus is the sole resolver, see `docs/DNS.md` |
| 4 - Ingress split | Complete 2026-10-14 (8e9280f), with a wider public set than planned; see the phase |
| 5 - Third server | Done 2026-11-30: three voters in Consul and Nomad (zeus and hermes on LAN, observability.cloud on the tailnet), failure tolerance 1; see the phase |
| 6 - Cluster security | Step 1 done 2026-11-30: Nomad gossip key on all three servers, Consul TLS files no longer copied to the workstation. Nomad TLS, Nomad ACLs and Consul ACLs remain; see the phase |
| 7 - UCG cutover | Rescoped around the ERX; decision gate resolved (home is primary ingress); UniFi controller retirement and dual Traefik remain; see the phase |
| 8 - Monitoring | Partial: backup heartbeats exist; per-server leader checks (zeus only today), per-node liveness, unpinning `gatus-heartbeat` from hermes and the external uptime check remain |

The Context below describes the estate as it was on 2026-09-08 (DS-Lite, no public IPv4); `docs/Network.md` describes it now.

## Context

The homelab (repo: `~/personal/nomad`) runs a 2-node Nomad/Consul cluster (hermes 192.168.0.4, zeus 192.168.0.3 — Optiplex 7040s, both server+client, `bootstrap_expect=2`), a Synology DS920+ (dionysus, 192.168.0.5) providing Pi-hole DNS + CSI/NFS storage, and two Oracle always-free nodes: worker.cloud (Headscale control plane) and observability.cloud (nginx L4 relay + Gatus). Home WAN is DS-Lite (no public IPv4); all public traffic enters via the Oracle relay → Traefik pinned to hermes.

**Why change** — documented SPOFs and real outages:
- Pi-hole on dionysus is the acknowledged DNS SPOF; roaming tailnet clients reach it only via hermes's subnet route, so hermes down = DNS dead remotely *and* Gatus `internal` goes blind.
- 2-node Raft tolerates zero failures. Traefik, the only subnet router, Immich PG primary, photo MySQL, and the Gatus heartbeat are all pinned to hermes.
- Every `Host()` service is internet-reachable (both websecure entrypoints are `asDefault`).
- No offsite backups; Vaultwarden (holds the Ansible vault password — circular recovery dependency) has no app-level backup; Headscale state exists only on worker.cloud.
- No Terraform; OCI security lists are hand-managed allow-all; Nomad has no ACLs/TLS; `headscale:latest` with `pull: always` runs the control plane.
- A UniFi Cloud Gateway Fibre arrives (~after 2026-09-12) on a new Blacknight line — public IPv4 suspected, unconfirmed; it obsoletes the self-hosted UniFi controller job.

**User decisions (fixed):** keep self-hosted Headscale on worker.cloud; add a 3rd Nomad+Consul server on an Oracle node over the tailnet; public services = static sites, Ghost photo site, Immich, Mumble, mediashare, Jellyseerr (everything else tailnet/LAN-only); design works under today's IPv6-only WAN with a decision gate at UCG cutover; IaC = Ansible + Terraform.

## Target architecture

- **DNS**: two Pi-holes (hermes + zeus) via `external/pihole/` docker-compose + Ansible (off-cluster, like headscale — DNS must not depend on the cluster it boots). Dionysus Pi-hole demoted then retired. UCG DHCP hands out both. Headscale `dns.extra_records_path` serves `*.dbyte.xyz` → answered locally by every tailnet client from the netmap (no subnet route, no upstream needed); global nameservers become both Pi-holes at their **tailnet** IPs.
- **Subnet routing**: zeus becomes second subnet router; headscale ≥0.29 actively probes HA subnet routers and fails over (~15–30s) — fixes the exact "connected but not forwarding" outage mode.
- **Ingress**: public/private split via Traefik entrypoints — `websecure-proxied` loses `asDefault`; public services opt in by tag; private routers get an `internal-only` ipAllowList middleware; private names lose public DNS. After UCG frees port 8443 on zeus: Traefik becomes a `system` job on hermes+zeus (per-node ACME host volumes, DNS-01 duplicates are within LE limits), relay does passive nginx `backup` failover between them.
- **Cluster**: 3rd Consul+Nomad **server (no client)** on observability.cloud (not worker — keeps headscale-down and voter-down independent). All three advertise **tailnet IPs** (mixed addressing can't work; routing cloud→home via hermes's subnet route would put quorum behind hermes). Worst case headscale-down: cloud voter drops, home pair (direct LAN WireGuard, cached state) keeps 2/3 quorum.
- **Security**: Nomad gossip key + TLS + ACLs; Consul ACLs to default-deny; CA keys stay on zeus, never on the workstation; Traefik dashboard off insecure mode.
- **Backups**: app-level backups (vaultwarden sqlite, paperless export, headscale state) + nightly restic offsite to **Backblaze B2** (not OCI object storage — Oracle already hosts the voter, exit nodes, control plane, and relay; backups must be failure-independent of Oracle account reclaim. ~pennies/month. Optional free OCI second copy via `restic copy` later). Offline escape-hatch copy of 4–5 root secrets breaks the vaultwarden↔ansible-vault circle.
- **IaC**: `terraform/oci` (VCN, security lists tightened, instances imported with `prevent_destroy`) + `terraform/cloudflare` (records imported; per-name public records). State in OCI object storage S3-compat backend.
- **Monitoring**: Gatus gains per-server raft/leader checks, per-node liveness, backup-freshness heartbeats (POST-on-success), resolver checks; the dead-man's-switch heartbeat job is unpinned from hermes (asserts "cluster can schedule + reach out", per-node checks catch single-node loss). One-time: free external uptime check on the Gatus status page (who watches the watcher).

## Execution scope — this session

Per user instruction: **implement Phases 0, 1, and 2 now**; log Phases 3–8 as TaskNotes tasks (via the `task` CLI) with due dates and a recommended Claude model per task.

What "implement" means from this machine (repo work now, operational steps logged as tasks where they need accounts/hosts I can't reach):
- **Phase 0**: all repo edits + commits (one commit per logical change, single subject line). The `vault_headplane_cookie_secret` add needs the live Consul KV value + Bitwarden vault password — attempted; if the cluster/bw is unreachable from this sandbox, logged as a task with exact commands.
- **Phase 1**: all job specs / playbook / docs written and committed, with vaulted-secret placeholders documented. Creating the B2 account+bucket, running first backups, the restore test, the offline secret copy, and the post-verification dead-job cleanup are operational → logged as tasks.
- **Phase 2**: full Terraform code written (providers, import blocks, tightened security-list resources, backend config, README with bootstrap steps) + `.gitignore` entries so state/creds can't be committed. Running the state-bucket bootstrap, `terraform plan`/import, and the apply are operational → logged as tasks.

**Model recommendations for the remaining phases** (rationale: risk × judgment needed):
- Phase 3 (DNS layer) — **Opus 5**: multi-host migration with failure-mode reasoning, but well-specified here.
- Phase 4 (ingress split) — **Sonnet 5**: mechanical tag edits from an explicit list + verification.
- Phase 5 (third voter / raft surgery) — **Fable 5**: highest-blast-radius change in the plan; live quorum migration with per-step verification.
- Phase 6 (Nomad TLS/ACLs, Consul ACLs) — **Fable 5** (or Opus 5 if supervised closely): phased security rollout where a wrong step locks you out.
- Phase 7 (UCG cutover) — **Opus 5**: mostly human-driven physical/console work; the model assists with config edits and the decision gate.
- Phase 8 (monitoring) — **Sonnet 5**: config additions from a checklist.

## Phases

Two independent tracks until the UCG phase: **Track N** (network/DNS/ingress) and **Track C** (cluster/security/backups/IaC). Phase 1 (backups) must precede Phase 5 (raft surgery). Phase 2 (terraform: open UDP 41641) must precede Phase 5.

### Phase 0 — Hygiene (no runtime risk)
- Commit the uncommitted tailscale work as-is (`ansible/group_vars/tailscale.yaml`, `host_vars/{hermes,zeus}.yaml`, untracked `host_vars/worker.cloud.yaml`, `ansible/hosts`, `docs/Headscale.md`) — clean baseline for later reverts.
- Pin `external/headscale/docker-compose.yml` → `headscale/headscale:0.29.3`, drop `pull: always` for it (control plane on unpinned `:latest` is the scariest line in the repo; minor releases have one-way DB migrations). Pin traefik image in `jobs/traefik.hcl` (currently `latest` + force_pull).
- Pin `ansible/requirements.yml`; add `community.crypto`, `community.general`.
- Add missing `vault_headplane_cookie_secret` to vaulted `all.yaml` (pull live value from Consul KV `tailscale/headplane/secret`, don't regenerate).
- Fix `ansible/playbooks/gatus.yaml` curl|sh (copy the pipefail pattern from headscale.yaml).
- Traefik dashboard: remove `insecure = true` + the :8081 static port/entrypoint; add `api@internal` router on `traefik.dbyte.xyz`, private entrypoint only. Update the Gatus traefik-ping check accordingly.
- Replace hardcoded exit-node IP `100.64.0.7` with `tailscale_exit_node_use: "observability"` (hostname resolves from netmap; verify on one host first).

### Phase 1 — Backups before topology surgery (Track C)
- **Vaultwarden** (`jobs/vaultwarden/vaultwarden.hcl`): companion task in the same group (CSI volume is single-node-writer) — daily `sqlite3 .backup` + tar of attachments/sends/config/rsa keys → `/backups/vaultwarden` bind mount, keep 7, POST Gatus heartbeat on success.
- **Paperless** (`jobs/paperless/paperless.hcl`): companion task running `document_exporter` daily → `/backups/paperless`.
- **Headscale state** (`ansible/playbooks/headscale.yaml`): restic + systemd timer ON worker itself — sqlite `.backup` of db.sqlite + noise key + config → B2, straight over public internet (never via the tailnet it serves). Secrets in ansible-vault → root-only env file; never in Consul KV.
- **Offsite shipper**: new `jobs/backup/restic-offsite.hcl` periodic batch (05:00, after the existing 03–04:00 dumps), bind-mounts host `/backups` ro, `restic backup` → B2 S3 endpoint, `forget --keep-daily 14 --keep-weekly 8 --keep-monthly 6`, Sunday prune, monthly `check --read-data-subset=5%`, heartbeat POST on success. Secrets via existing Consul-KV template pattern (see `jobs/immich/immich-backup.hcl`). Verify immich-postgres-backup dumps land under the same `/backups` export; repoint if not.
- **Escape hatch** (one-time, manual): offline copy (paper/age-encrypted) of ansible vault password, restic passwords, B2 creds. New `docs/Disaster-Recovery.md` with restore order: headscale from B2 → tailnet → vaultwarden sqlite → vault-password.sh works → rest.
- **Cleanup after verified restore test**: ~~delete~~ **archived 2026-09-23** — `headscale.hcl` (live-runnable, would split-brain the control plane), `headscale-export.hcl` and `headscale-data.csi.hcl` moved to `jobs/archive/headscale/`, which takes them out of the live jobs tree while keeping them recoverable if the restore test is still outstanding. Deleting outright, and deregistering the old CSI volume, remain to do once that test has passed.

### Phase 2 — Terraform (Track C)
- Layout: `terraform/oci/` + `terraform/cloudflare/` (two simple roots, no modules). State: OCI Object Storage S3-compat backend (manual bootstrap bucket + customer secret key, versioning on). Optional `terraform/ns1/` if the NS1 API key is handy; otherwise NS1 stays manual, noted.
- OCI: `import {}` blocks + `-generate-config-out`, hand-tidy. `prevent_destroy` on both instances. Tighten security lists (replace allow-all v4+v6): 22/tcp, 80/443/tcp, 64738 tcp+udp, **41641/udp (tailscale direct — required before Phase 5)**, ICMP/ICMPv6. Egress open. Create backup bucket (unused for now). Import reveals observability's shape → capacity gate for Phase 5 (if 1GB E2.1.Micro is too tight for consul+nomad servers, swap to always-free A1.Flex 1-OCPU/6GB — arm64 fine, it runs no workloads).
- Cloudflare: import existing records. **Verify the suspected `*.dbyte.xyz` wildcard A record**, then replace with per-name records at the relay IP for exactly the public set: `immich`, `request`, `share`, `mumble`, `headscale`, `headplane` .dbyte.xyz; the four vanity apexes + www; `photo`/`admin-photo`/apex james-hackett.ie; `pint.ing`. Private names → NXDOMAIN publicly. Keep wildcard DNS-01 certs (private hostnames stay out of CT logs).

### Phase 3 — DNS layer (Track N) — **REVERSED 2026-09-14**

> Everything in this phase shipped on 2026-09-08 and was removed six days later.
> The Pi-hole pair, `ansible/playbooks/{pihole,dns}.yaml`, `external/pihole/`,
> `group_vars/pihole.yaml`, `scripts/sync-dns.sh` and `jobs/pihole-backup.hcl`
> no longer exist; dionysus is the sole resolver again. The pair was not
> redundant in practice — both nodes received identical resolver surgery, so one
> nsswitch defect took out both at once and the Nomad cluster with them.
> **`docs/DNS.md` is the current description; the rest of this phase is kept as
> a record of what was tried and why it was undone.** Any future revisit should
> start from that write-up, not from the bullets below.
- **Two Pi-holes**: new `external/pihole/docker-compose.yml` (pinned image, 53 tcp/udp, web on 8053 — 80/8443 are Traefik's), `FTLCONF_dns_listeningMode=all`; new `ansible/playbooks/pihole.yaml` (headscale.yaml shape: docker, compose sync, firewall allowing 53 from LAN + 100.64.0.0/10, `DNSStubListener=no`), new `[pihole]` group = hermes+zeus, `group_vars/pihole.yaml` holds adlists/upstreams/static `.internal` records as data (one-time Teleporter seed from dionysus). Config-as-code, no gravity-sync/nebula-sync (UI becomes read-only by convention; nebula-sync is a drop-in later if that chafes).
- **Generator**: `scripts/sync-pihole-dns.sh` → `scripts/sync-dns.sh`, same `Host()` source of truth, three outputs: dnsmasq lines → both Pi-hole APIs; `extra-records.json` (A records → hermes/zeus **tailnet** IPs from the new `tailnet_ipv4` host_vars); static `.internal` records. Keep excluding headscale/headplane names. Wrapped in new `ansible/playbooks/dns.yaml`: generate locally, push to both Pi-holes, atomic copy of the JSON to `worker.cloud:/opt/headscale/data/extra-records.json` (headscale hot-reloads via fsnotify — write temp + rename; issue #2753).
- **Headscale config**: add `dns.extra_records_path` + change `dns.nameservers.global` to both Pi-hole tailnet IPs. NB: deployed config is seeded `force: false` (headplane edits in place) — hand-apply to `/opt/headscale/data/config.yaml` + restart container, mirror in repo copy.
- **Node resolv.conf**: each home node points at the *other* node's Pi-hole first, own second. Keep the `/etc/hosts` headscale pins.
- **Subnet router #2**: `tailscale_advertise_routes: "192.168.0.0/24"` on zeus (`accept_routes: false` already set), approve via headscale — **`approve-routes` replaces the full list**: automate in `ansible/playbooks/tailscale.yaml` post-play against `[headscale]`, always computing the union of desired routes across hosts (kills the documented footgun). Test failover from the LAN only (never restart tailscaled over the tailnet): stop tailscaled on hermes, roaming client must reach 192.168.0.5 via zeus in ~15–30s.
- **Dionysus Pi-hole**: tertiary in DHCP during 1–2 week soak → remove → shut down. Update `jobs/pihole-backup.hcl` to loop over both new instances (`:8053/api/teleporter`, now password-protected).

**Shipped 2026-09-08** (branch `phase3-redundant-pihole-split-dns`); runbook in `docs/DNS.md`. Deviations from the above, each deliberate:
- **No general host firewall.** `INPUT` policy on both home nodes is `ACCEPT` with no rules, and there is no public IPv4 — adding one is a change with its own blast radius and belongs to its own phase. What did ship is narrower and load-bearing: a port-53-only ruleset (`/opt/pihole/dns-firewall.sh` + systemd unit ordered after docker and tailscaled) because the DS-Lite line gives br0 a globally routable IPv6 address and FTL binds the wildcard, i.e. without it this is an open resolver the moment the router's inbound policy changes.
- **`tailscale_accept_dns: false` added on hermes and zeus** — not in the plan, and required. A node whose resolution comes from MagicDNS whose upstream is that node's own Pi-hole is a loop, and tailscaled would overwrite the static `/etc/resolv.conf` the playbook writes. That costs `*.ts.dbyte.xyz` resolution on those nodes, which the `observability.ts.dbyte.xyz` heartbeats in `jobs/` depend on, so the Pi-holes now carry static records for every inventory host's MagicDNS name (generated from `tailnet_ipv4`) plus `server=/ts.dbyte.xyz/100.100.100.100` for anything else.
- **`server=/consul/127.0.0.1#8600` is emitted by `sync-dns.sh`.** Disabling the resolved stub listener removes how `.consul` resolved for both the host and every container (docker daemon `dns` is 172.17.0.1). It has to live in `dnsmasq_lines` because that array is replaced wholesale on every apply.
- **Static `.internal` records stayed in `group_vars/pihole.yaml`, not in the generator.** They are not derived from `Host()` rules, and two owners for one setting is how drift starts.
- **`pihole_fallback_resolvers` keeps dionysus as each node's third resolver** through the soak, which also removes the bootstrap gap: during the first rollout the node whose Pi-hole does not exist yet still resolves.
- Nodes have 16GB, not the 8GB the risk list assumes — the headroom concern does not apply.

- **`dns.nameservers.global` stays exactly the two Pi-holes** (decision 2026-09-09, after a live outage during the build: the home link dropped and the laptop lost *all* DNS, public names included, because MagicDNS's only global nameserver was 192.168.0.5 behind hermes's subnet route). A public third entry was considered and rejected in favour of a documented break-glass in `docs/DNS.md` — `tailscale set --accept-dns=false` on the client, or a hand-added resolver on worker — so nothing standing bypasses the blocker.

- **IPv6 is the only native transit at home** (established 2026-09-09): Virgin Media runs the line as DS-Lite with the IPv4-in-IPv6 tunnel disabled on their side, so the only IPv4 egress is via a tailscale exit node. That makes the chain `native IPv6 → headscale → tailnet → exit node → IPv4` one-directional, and the IPv6 `/etc/hosts` pin for headscale load-bearing rather than belt-and-braces. Consequences: never disable IPv6 on hermes/zeus to work around a v6 fault; the router must advertise SLAAC (stateful DHCPv6 clears the autonomous flag and the nodes, which run no DHCPv6 client, lose their address while keeping the RA default route); and the hardcoded Oracle VCN AAAA in `pihole_headscale_pins` must be updated before it ever changes. Phase 7's UCG cutover is what ends this dependency.

Still to do at cutover: point DHCP at 192.168.0.4/.3, seed the Teleporter export from dionysus, hand-apply the `dns:` block to `worker.cloud:/opt/headscale/data/config.yaml` (headplane edits it in place, so the repo copy is not deployed), and put `vault_pihole_password` in the vault and Consul KV `pihole/password`.

### Phase 4 — Ingress split (Track N) — **COMPLETE 2026-10-14**

> Shipped in 8e9280f alongside the ERX cutover. `websecure-proxied` is no longer
> `asDefault`, public routers opt in with `entrypoints=websecure,websecure-proxied`,
> private routers carry `internal-only@file`, and the `dbyte.xyz` wildcard became
> per-name records in `terraform/cloudflare/records-public.tf`. `docs/Network.md`
> is the current description.
>
> Where it differs from the plan below:
>
> - **The public set is wider.** vaultwarden, home-assistant, molecule and gerry
>   opt in to `websecure-proxied` and have public records instead of taking
>   `internal-only`, and `video` (Jellyfin) and `drive` (Synology Drive) are
>   public too. Only `ha` has a recorded reason (the phone app away from home).
>   `internal-only` is on paperless, actual-budget, unifi and beszel.
> - **The allowlist gained `10.42.0.0/16`** for the ERX client LAN.
> - **The `ihatenixos.org` and `crazybitta.biz` wildcards remain**, and with
>   them the ACME `_acme-challenge` CNAME fragility. Checked 2026-12-18:
>   `_acme-challenge.ihatenixos.org` and `_acme-challenge.crazybitta.biz` both
>   follow the wildcard CNAME to the apex TXT records, while `dbyte.xyz`,
>   `james-hackett.ie` and `nicecocks.biz` have no wildcard. `terraform/README.md`
>   and `terraform/cloudflare/records.tf` document the remaining scope.
- `jobs/traefik.hcl`: remove `asDefault = true` from `websecure-proxied` (keep on `websecure`); add `internal-only` ipAllowList middleware to the file provider (`127.0.0.1/32, 192.168.0.0/24, 100.64.0.0/10, fd7a:115c:a1e0::/48`) — never attach it to relay-facing routers (PROXY protocol = real public IPs).
- Public jobs add `traefik.http.routers.<name>.entrypoints=websecure,websecure-proxied`: `jobs/web/{website,ihatenixos,crazybitta,nicecocks,pinting,mediabrowse}.hcl`, `jobs/photo-site/photo.hcl` (both routers incl. photo-analytics), `jobs/immich/immich.hcl`, `jobs/jellyseerr.hcl`. Mumble already explicit. File-provider `photo-activitypub`/`photo-wellknown` → both entrypoints; `synodrive`/`video` → `internal-only`.
- Private jobs (vaultwarden, paperless, actual-budget, home-assistant, molecule, gerry) add `middlewares=internal-only@file`. **Verify gerry receives no inbound webhooks** (nothing in-repo suggests it; check the gerry source) — if it does, it moves to the public list.
- Gatus `apps` group: private names lose public DNS; observability is a tailnet member so checks resolve via extra_records → verify the Gatus container inherits tailnet DNS, else pin those endpoints to the Traefik tailnet IP with a Host header. Deliberate improvement: checks now exercise the path real private clients use.

### Phase 5 — Third server over the tailnet (Track C; needs Phases 1+2)

**Revised 2026-11-29: mixed addressing, not all-tailnet.** The original design below put every voter on its tailnet address. That makes the home pair's own quorum depend on tailscaled having a netmap, and tailscaled keeps no netmap cache (checked 2026-11-29 on zeus and hermes, tailscaled 1.104.2: `/var/lib/tailscale` holds only state, a DERP map and a DNS cache). A power cut with the line or worker.cloud down would then leave zeus and hermes unable to reach each other at all. What shipped instead:

- zeus and hermes keep advertising their **LAN** addresses, so 2 of 3 votes form over plain LAN with no tailscale dependency. observability.cloud advertises its **tailnet** address and reaches the home pair through the subnet route. That works because both home subnet routers SNAT (`NoSNAT: false`), so replies come back via the router rather than tripping tailscale's source filter. The earlier "mixed addressing can't work" was wrong for this reason. Verified 2026-11-29: observability reached 8300 and 4647 on both home nodes, and 8301 on zeus. SNAT only covers connections observability starts. Connections the home nodes start must come from their tailnet address, because observability's tailscale accepts a 192.168.0.x source only from the primary subnet router. That is why the home nodes bind `0.0.0.0`: on its old LAN bind, Consul on zeus sourced raft from 192.168.0.3, so the cloud voter sat as a non-voter at index 0 until zeus was rolled (2026-11-30).
- One knob, `cluster_advertise_addr` (group default `ansible_host`, observability overrides it to `tailnet_ipv4`), feeds Consul `advertise_addr`, Nomad `advertise{}` and every `retry_join`.
- New inventory group `[cluster_servers]` (zeus, hermes, observability.cloud). `[nomad]` still means clients, so bluetooth, hosts-records and Docker stay off the voter. The CA host is named (`consul_ca_host: zeus`), not taken from group order.
- observability.cloud binds both agents to its tailnet address only (public IP, no ACLs yet). It gets a 2GB swapfile and a systemd drop-in with a tailscale0 wait, `GOMEMLIMIT`, `MemoryHigh`, and `OOMScoreAdjust=0` for Nomad, so the voter is squeezed before Gatus or the relay are OOM-killed. It's a 1GB E2.1.Micro with about 590MB free before the voter. The home nodes get no drop-in and never wait on tailscaled.
- The home nodes now listen on `0.0.0.0` (Nomad already did), so the later 192.168.0.x renumber can move one node's advertise address while its old one keeps answering. That renumber now touches raft, one node at a time with three voters.
- Consul and Nomad are installed by `configure-nomad-consul.yaml`, pinned (`consul_package_version`, `nomad_package_version`) and apt-held. Upgrades are deliberate from now on: `apt-update.yaml` no longer moves them.
- The play runs `serial: 1`, restarts on config change (bind and advertise aren't reloadable), and gates each host on the raft configuration API showing it as a voter at its advertise address under a leader.
- Cost accepted: if the primary subnet router dies, the cloud voter is cut off until headscale fails the route over (about 13s in the phase 3 test).
- The Consul or Nomad leader can land on observability.cloud (Consul did on 2026-11-30). The free editions have no leader preference, so home writes then round-trip to Oracle and the 1GB box does leader work. Move it with `consul operator raft transfer-leader` if that hurts.

Original design, kept for the record:

- Voter on **observability.cloud**, Consul server AND Nomad server, **no Nomad client** (`nomad_client_enabled: false` host var gates client config/docker/host-volume tasks in `configure-nomad-consul.yaml`). `non_voting_server` is Enterprise-only and unwanted anyway.
- Addressing: new `tailnet_ipv4` host_var per node = single source of truth. Consul `bind_addr` → `GetInterfaceIP "tailscale0"`; Nomad `advertise{}` → `{{ tailnet_ipv4 }}`; `retry_join` lists built from host_vars (IPs, not names — no DNS dependency at daemon start). Nomad client `network_interface` pinned to the LAN interface so allocation/service addresses stay LAN (Traefik/consul catalog unaffected; node-level `.node.consul` answers become 100.64/10 — nothing may depend on those).
- Harden the new coupling: `Wants/After=tailscaled.service` + wait-for-tailscale-IP `ExecStartPre` in both service units; doc + comment: tailscaled restarts on cluster members are one-node-at-a-time over LAN/public SSH only (management paths already avoid the tailnet).
- Migration (each step verified via `consul operator raft list-peers` / `nomad operator raft list-peers`): add observability to `[nomad]` (keep zeus first / set explicit `consul_ca_host: zeus`); `bootstrap_expect: 3` in the same rollout (inert for nodes with existing raft state, prevents fresh split-brain); make repo/playbooks arch-aware (cloud node may be arm64); roll zeus → verify → roll hermes → verify → join observability as third voter; confirm `nomad node status` still shows only hermes+zeus as clients.
- Rollback: revert to LAN advertise + expect 2, restart home pair one at a time, stop cloud daemons, `raft remove-peer` if autopilot doesn't reap.
- Circular-dependency reasoning (documented in docs/): headscale down → cloud voter may drop (DERP decay per the August outage) → home pair keeps 2/3 quorum on direct LAN WireGuard with cached state. Voter on worker would correlate headscale-down with voter-down — that's why it's on observability.

### Phase 6 — Cluster security (Track C)
Order: gossip key → TLS → Nomad ACLs → Consul ACLs. Each step independently revertible.

**Progress 2026-11-30.** Nomad gossip encryption is on (`vault_nomad_encrypt_key`, one key on 3/3 servers, autopilot healthy with failure tolerance 1). The Consul TLS step now uses `slurp`, so the server key never lands on the controller, and `/tmp/consul-tls` was shredded. Consul already had gossip encryption and TLS before this phase. `retry_join` now renders in inventory order (`reject`, not the set-based `difference`), which had been flipping between runs and restarting Consul for nothing.

**Lesson for the TLS step:** roll a cluster-wide secret to all three servers in one short window, not one playbook run per host. A server can only name the leader if the leader is in its gossip pool, so servers with the new key reported "No cluster leader" and failed the playbook's raft check. hermes sat like that for 9 minutes, the leader saw its client as gone, and every allocation on hermes restarted once (immich's workers then needed a forced reschedule). Disabling autopilot `cleanup-dead-servers` for the window did keep raft intact. The procedure is in `docs/Disaster-Recovery.md` under "Changing a cluster-wide secret".
- Nomad gossip `encrypt` key (verified absent): one-shot all-three-servers restart window.
- Fix CA handling both stacks: stop fetching the Consul CA **private key** to the workstation (`configure-nomad-consul.yaml` fetch loop); play-scoped tempfile + `always:` cleanup; shred `/tmp/consul-tls` once. New Nomad CA via `nomad tls ca create` on zeus; CA keys live root-only on zeus.
- Nomad TLS rollout via `rpc_upgrade_mode` (servers accept mixed → clients TLS → servers strict + HTTPS); update `NOMAD_ADDR`/`NOMAD_CACERT`, scripts, Gatus checks.
- Nomad ACLs: enable, bootstrap, management token → vaultwarden + offline copy; **no anonymous policy (default deny)**; one operator token vaulted for automation.
- Consul ACLs: enable with `default_policy=allow` → bootstrap → node-identity agent tokens → `nomad-agent` token (service/node write, **key_prefix read** — keeps every existing `{{ key }}` template working) → Traefik consulCatalog read token via KV → anonymous policy gets node/service read (keeps `.consul` DNS + Pi-hole forwarding working) → flip to `default_policy=deny` → verify DNS, Traefik, a KV-templated alloc restart, backups.

### Phase 7 — UCG cutover (external dependency: install after 2026-09-12) — **RESCOPED 2026-11-29**

> An EdgeRouter X replaced the router on 2026-10-14 instead of the UCG, on a
> Blacknight line with a static public IPv4 (`docs/Network.md`). Against the
> steps below:
>
> - **Step 4 (decision gate): resolved.** Home is the primary ingress and the
>   Oracle relay is warm standby serving every public router. Public names
>   resolve to the home IP with TTL 300, not the 120 planned. The manual
>   `scripts/failover-ingress.sh` does not exist yet (its own task).
> - **Step 5 (exit-node revert): done in the repo.** hermes has
>   `tailscale_exit_node: true` and hermes and zeus have empty
>   `tailscale_exit_node_use`. Whether a `tailscale.yaml` run has applied it is
>   not recorded (see the comment in `ansible/host_vars/hermes.yaml`).
> - **Steps 1-2 (UniFi controller): still open.** `jobs/unifi/` still runs; it
>   retires only if a UCG replaces the self-hosted controller.
> - **Step 3 (dual Traefik): still open.** It needs 8443 freed on zeus (step 2,
>   or moving the UniFi controller's port) and is best done after Phase 5.
1. Export self-hosted controller backup FIRST; adopt/import into the UCG. DHCP: DNS = 192.168.0.4 + .3 (+ .5 during soak), static leases, disable UCG DNS interception/ad-block (Pi-hole is the resolver of record).
2. Retire `jobs/unifi/unifi.hcl` → `jobs/archive/`; deregister `unifi`/`unifi-mongo` CSI volumes after UCG confirmed; remove `unifi.dbyte.xyz` records; `insecure@file` serversTransport loses its consumer (keep only if proxying the UCG UI).
3. **Port 8443 on zeus now free → dual Traefik**: `jobs/traefik.hcl` → `type = "system"` + constraint `${attr.unique.hostname}` regexp `hermes|zeus` (belt-and-braces vs future cloud clients); ACME moves from ephemeral_disk to a per-node host volume (per-node stores — Traefik CE can't share ACME; two DNS-01 issuers of the same wildcards is within LE duplicate limits); relay `stream.conf.j2` gets `upstream` blocks: hermes primary, `zeus backup` (`max_fails=2 fail_timeout=10s`; verified supported in stream module). `sync-dns.sh` emits both node IPs for internal + tailnet records. No keepalived — relay covers public failover, dual A records cover internal; add keepalived later only if some LAN client handles multi-A badly.
4. **Decision gate — probe the UCG WAN address externally**:
   - **Public IPv4 → home becomes primary ingress** (firm recommendation): UCG port-forwards 80/443/64738 → hermes; direct traffic arrives on `websecure` with real source IPs (no PROXY protocol needed); public per-name records flip to home IP, TTL 120s, grey-cloud (Mumble is L4 — cannot orange-cloud). Rationale: Irish users currently detour via Oracle London (~25–35ms + WG overhead + shape bandwidth cap); the relay path chains observability ∧ tailnet ∧ home ∧ Traefik and the tailnet layer is the least reliable link per the two 2026 outages. Relay stays warm standby; failover = `scripts/failover-ingress.sh` flipping records via Cloudflare API (creds already in Consul KV; ddclient job is prior art), triggered manually off Gatus alerts; ~2–5 min budget. If the Blacknight IP proves dynamic, add a ddclient-style updater or stay relay-primary until lease stability is observed.
   - **Still CGNAT → relay stays primary**; everything else already stands alone. No second relay (Caddy owns 80/443 on worker); revisit only if single-relay availability actually hurts.
5. Revert the TEMPORARY exit-node hack once home IPv4 exists: hermes re-advertises (`tailscale_exit_node: true`, drop `exit_node_use` on hermes+zeus), re-approve hermes routes with the **full** list (`192.168.0.0/24,0.0.0.0/0,::/0`).

### Phase 8 — Monitoring consolidation
In `external/gatus/config.yaml` (+ playbook rerun):
- Per-server: `GET :8500/v1/status/leader` (unauthenticated even under deny) `[BODY] != ""` + TCP :4647, all three servers over tailnet. Per-node liveness (TCP/ICMP) for hermes+zeus.
- Unpin `jobs/gatus-heartbeat.hcl` from hermes — dead-man's-switch asserts "cluster schedules + reaches out"; per-node checks catch single-node loss; both-down still trips it.
- Backup freshness: three `external-endpoints` with `heartbeat.interval: 26h` (`backups_offsite`, `backups_vaultwarden`, `backups_headscale` — the last posted over the public internet from worker). POST-on-success only; no restic-polling from Gatus.
- DNS checks against both Pi-holes (tailnet IPs), HTTP per Traefik node once dual.
- One-time manual: free external uptime check (UptimeRobot/healthchecks.io) on the public Gatus page — observability now carries alerting *and* a voter. Document in docs/.
- Update docs: new cluster-topology section, DNS architecture, DR runbook cross-links; retire stale `br0` references.

## Key files

| Area | Files |
|---|---|
| Cluster templates | `ansible/playbooks/templates/{consul/consul.hcl.j2,consul/consul.service,nomad/nomad-base.hcl.j2,nomad/nomad-server.hcl.j2,nomad/nomad-client.hcl.j2,nomad/nomad.service}`, `ansible/playbooks/configure-nomad-consul.yaml` |
| Inventory/vars | `ansible/hosts`, `ansible/group_vars/{all,tailscale,pihole(new)}.yaml`, `ansible/host_vars/*.yaml` (new `tailnet_ipv4`, `nomad_client_enabled`) |
| DNS | `ansible/playbooks/hosts-records.yaml`, `external/headscale/config.yaml`, `docs/DNS.md` — the Phase 3 files (`external/pihole/`, `ansible/playbooks/{pihole,dns}.yaml`, `scripts/sync-dns.sh`) were deleted on 2026-09-14 |
| Ingress | `jobs/traefik.hcl`, per-job tag edits (public list above), `ansible/playbooks/templates/relay/stream.conf.j2`, `ansible/group_vars/relay.yaml` |
| Backups | `jobs/vaultwarden/vaultwarden.hcl`, `jobs/paperless/paperless.hcl`, `jobs/backup/restic-offsite.hcl` (new), `ansible/playbooks/headscale.yaml`, `docs/Disaster-Recovery.md` (new) |
| Terraform | `terraform/{oci,cloudflare}/` (new) |
| Monitoring | `external/gatus/config.yaml`, `jobs/gatus-heartbeat.hcl` |

## Verification (per phase, end-to-end)

- **Backups**: run each job once manually (`nomad job dispatch` / systemd `start`), `restic snapshots` shows all three sources, then a full test restore of vaultwarden sqlite + headscale db to a scratch dir; Gatus heartbeats green.
- **Terraform**: `terraform plan` clean after import (no-op); external port probe confirms only the intended ports answer on both Oracle IPs.
- **DNS**: `dig vault.dbyte.xyz @192.168.0.4` and `@192.168.0.3` (LAN answers); `tailscale dns query vault.dbyte.xyz` from a roaming client (extra_records answer, no subnet route); ad domain returns blocked from both; stop tailscaled on hermes (from LAN!) → roaming client still resolves + reaches 192.168.0.5 via zeus; Gatus `internal` stays green during that test.
- **Ingress split**: from an external network, private names NXDOMAIN + direct-IP requests with private Host headers get 4xx from the relay path; public list still serves; from tailnet, everything serves.
- **Quorum**: `raft list-peers` ×2 show 3 voters; stop consul+nomad on any one node → cluster still schedules a test job; restart tailscaled on observability → voter rejoins.
- **Security**: unauthenticated `nomad status` fails; with token succeeds over TLS; `dig @consul` still answers; a KV-templated alloc restarts cleanly under deny.
- **UCG gate**: external probe of home WAN; after flip, `mtr`/curl timing from an external Irish vantage vs the relay path; kill Traefik on hermes → relay serves via zeus within `fail_timeout`.

## Risks / assumptions (surfaced deliberately)

- **B2 introduces a tiny paid dependency** (~pennies/mo) — chosen over OCI object storage for failure independence from the Oracle account that now hosts the voter, relay, control plane, and exit nodes. Swap to an OCI bucket if unacceptable, accepting correlated loss.
- Observability's shape is unknown until the terraform import; if 1GB E2.1.Micro, consul+nomad servers fit but tight (`GOMEMLIMIT`); escape valve = always-free A1.Flex swap.
- `*.dbyte.xyz` wildcard A record in Cloudflare is inferred (Gatus reaches vault.dbyte.xyz publicly), not verified — confirm before Phase 4's DNS step.
- Gerry inbound-webhook question — confirm against the gerry source before leaving it private.
- Headplane edits the deployed headscale config in place; repo copy ≠ deployed copy — every dns-block change is a hands-on edit + restart on worker.
- Only the cloud voter rides tailscale0 (phase 5 revision): restarting tailscaled on observability.cloud drops one of three voters, and on hermes or zeus it can briefly cut the cloud voter off via the subnet route. Neither touches the home pair's LAN quorum.
- The two home nodes are 8GB and near capacity; this plan adds ~250MB/node (Pi-hole + second Traefik) and nothing heavier — recheck headroom after commit 07daeb2's right-sizing.
- Pi-hole UI becomes config-as-code read-only by convention; drift is possible if UI edits happen — nebula-sync is the drop-in if that workflow is wanted.
