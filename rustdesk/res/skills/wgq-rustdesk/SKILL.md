---
name: wgq-rustdesk
description: Operate the account-based wgq-rustdesk Linux client via `rustdesk-cli` (or `rustdesk cli`) to manage shared login sessions, discover same-account devices, run headless remote shell commands (`exec`), transfer and manage remote files (`ls`, `cp`, `mkdir`, `rm`), launch GUI sessions (`connect`), deploy/register Linux servers over SSH (`server`), and run admin operations (`admin`). Use when the user asks to control or automate RustDesk devices, deploy a self-hosted RustDesk server over SSH, or administer accounts, ports, relay policy, devices, or logs.
---

# wgq-rustdesk CLI Skill

Use `rustdesk-cli` (preferred alias symlinked at `/usr/bin/rustdesk-cli`) or `rustdesk cli` to operate the account-based Linux client.

## Core Rules

1. Always pass `--json` when parsing results programmatically so stdout is clean machine-readable JSON.
2. **Zero-Key Model**: Never ask the user for, print, store, or configure any server Key (`id_ed25519` / public key). Keys are synced silently on `POST /api/login`.
3. **Shared Login Session**: The CLI shares the desktop client's login session. Always check status first before logging in:
   ```bash
   rustdesk-cli status --json
   ```
   When headless login is needed, avoid inline passwords in shell arguments—prefer `--password-stdin` or `RUSTDESK_PASSWORD`:
   ```bash
   printf '%s\n' "$RUSTDESK_PASSWORD" | rustdesk-cli login --server 192.168.1.10:21114 --username alice --password-stdin --json
   ```
4. **Target Resolution**: `<target>` accepts either a `device_id` or a bound device `hostname`. If a hostname matches multiple devices, use the exact `device_id` from `devices --json`.
5. **Safety Confirmations**: Ask the user for confirmation before executing destructive or disruptive actions:
   - `rm` (especially `--recursive`)
   - `unbind`
   - `admin kick`
   - `admin users delete`
   - `admin ports` (restarts server and switches endpoints)
   - `admin restart`

## Common Workflows

### 1. Discover Same-Account Devices
```bash
rustdesk-cli devices --json
rustdesk-cli devices --online --json
```

### 2. Run Headless Remote Commands (`exec`)
Execute a shell command over the encrypted same-account RustDesk terminal channel without opening a GUI window or disturbing persistent GUI terminal sessions:
```bash
rustdesk-cli exec <target> --cwd /var/log --timeout 60 --json -- "uname -a && ls -la"
```
Use `--relay` if peer-to-peer NAT traversal fails. The CLI exits with the remote command's exit code on completion.

### 3. Transfer & Manage Remote Files
```bash
rustdesk-cli ls <target> /tmp --all --json
rustdesk-cli cp ./local.tar.gz <target>:/tmp/local.tar.gz --json
rustdesk-cli cp <target>:/etc/hostname ./hostname.txt --json
rustdesk-cli mkdir <target> /tmp/demo --json
rustdesk-cli rm <target> /tmp/demo --recursive --json
```
Add `--no-overwrite` to `cp` to skip overwriting existing destination files.

### 4. Launch a GUI Session
```bash
rustdesk-cli connect <target> --mode desktop --json
rustdesk-cli connect <target> --mode file --json
rustdesk-cli connect <target> --mode terminal --json
rustdesk-cli connect <target> --mode port-forward --relay --json
```

### 5. Deploy or Register a Remote Server via SSH
Supports Linux `x86_64` + `systemd` targets. Deployment is idempotent: if `/var/lib/rustdesk-server/managed-by-client.json` already exists, it skips redeployment and returns basic info with zero keys.
```bash
rustdesk-cli server inspect --host 192.168.1.10 --ssh-port 22 --user root --json
rustdesk-cli server deploy --host 192.168.1.10 --user root --api-port 21114 --rdv-port 21116 --relay-port 21117 --json
rustdesk-cli server register --host 192.168.1.10 --user root --account admin --role admin --json
```
Provide SSH/registration secrets via env vars (`RUSTDESK_SSH_PASSWORD`, `RUSTDESK_SSH_PASSPHRASE`, `RUSTDESK_REGISTER_PASSWORD`) or stdin flags (`--ssh-password-stdin`, `--account-password-stdin`).

### 6. Admin Console Operations (Requires `admin` Role)
```bash
rustdesk-cli admin overview --json
rustdesk-cli admin ports --api-port 21114 --extra-api-ports 21124 --rdv-port 21116 --relay-port 21117 --json
rustdesk-cli admin relay --always-use-relay true --single-bw 64 --json
rustdesk-cli admin users list --json
rustdesk-cli admin users create --username bob --role user --password-stdin --json
rustdesk-cli admin devices --json
rustdesk-cli admin kick <device_id> --json
rustdesk-cli admin restart all --json
rustdesk-cli admin logs --service hbbs --lines 100 --q error --json
```

### 7. Cloud Security Group Management (Alibaba Cloud ECS)
Decoupled module using RAM sub-account credentials (`ALIYUN_ACCESS_KEY_ID`, `ALIYUN_ACCESS_KEY_SECRET`, optional `ALIYUN_SECURITY_TOKEN`, `ALIYUN_REGION_ID`, `ALIYUN_SECURITY_GROUP_ID`). Only rules tagged `wgq-rustdesk-managed` are ever pruned or revoked—existing user rules are untouched.
```bash
rustdesk-cli firewall inspect --region cn-hangzhou --target-ip 1.2.3.4 --json
rustdesk-cli firewall sync --use-saved --from-server --dry-run --json
rustdesk-cli firewall sync --use-saved --from-server --prune --json
rustdesk-cli firewall revoke --use-saved --dry-run --json
```
Ask for user confirmation before running `firewall sync --prune` or `firewall revoke` without `--dry-run`.

### 8. Skill Package Management
```bash
rustdesk-cli skill status --json
rustdesk-cli skill install --target all --json
rustdesk-cli skill show --doc reference
```

## Exit Codes

| Code | Meaning |
|---:|---|
| `0` | Success |
| `1` | Runtime, network, SSH, or API error |
| `2` | Invalid command or argument usage |
| `3` | Not logged in or authentication rejected (`401`) |
| `4` | Forbidden (`403`, admin role required) |
| `*` | `exec` forwards the remote command exit code |

## Full Reference

See [references/cli-reference.md](references/cli-reference.md) for all flags, environment variables, and sample JSON responses.
