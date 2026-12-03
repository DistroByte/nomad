# Agents: Nomad Homelab

## Structure

| Directory | Purpose |
|-----------|---------|
| `jobs/` | HashiCorp Nomad job specifications (`.hcl`) |
| `ansible/` | Ansible playbooks, roles, and templates for node provisioning |
| `terraform/` | Infrastructure-as-code (OCI, Cloudflare, NS1) |
| `docs/` | Homelab documentation (Markdown, Obsidian-based) |
| `external/` | Standalone services managed outside Nomad (Docker Compose, etc.) |

## Ansible

- **Only `--check` runs.** Never execute `ansible-playbook` without `--check` unless explicitly asked.
- Vault-encrypted files use `ansible/vault-password.sh` (see `ansible.cfg`).
- Templates go in `ansible/playbooks/templates/`, organized by service.
- Avoid `notify`/handlers; prefer directly declared idempotent tasks.

## Terraform

- Uses OpenTofu (`.tf` files, not `.tofu`).
- **Never `apply` or `destroy`.** Run `plan`, `validate`, and `fmt` only unless explicitly asked to proceed.
- State files and credentials are stored externally and never committed (see `.gitignore`).
- Variable files ending in `.tfvars` are gitignored; use `.tfvars.example` for templates.

## Nomad Jobs

- Job specs are plain HCL in `jobs/`, grouped by service.
- Jobs that depend on storage (CSI volumes) have separate volume and job files (e.g. `actual-budget.hcl` + `actual-budget-data.csi.hcl`).
- Examples live in `jobs/examples/`.
- Job names in `register` blocks must match the directory/filename convention.

## Documentation

- Written in Markdown for Obsidian (`docs/`).
- Architecture Decision Records in `docs/adr/` using [ADR-0001](docs/adr/0001-resolve-homelab-host-names-with-split-horizon-internal-dns.md) as a template.
- Deprecated content moves to `docs/archive/` rather than being deleted.

## General

- Keep changes minimal and focused.
- Say plainly when assumptions are made or data is missing.
- Ask before deleting files, branches, or stashes.
- Never push changes; give the user the push command to run themselves.
