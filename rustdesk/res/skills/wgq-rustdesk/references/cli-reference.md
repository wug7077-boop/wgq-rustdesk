# wgq-rustdesk CLI Reference

Entrypoints (equivalent):
- `rustdesk-cli <command> [options]` (symlink `/usr/bin/rustdesk-cli -> /usr/share/rustdesk/rustdesk`)
- `rustdesk cli <command> [options]`

Global flags:
- `--json`: Print structured JSON to stdout (errors also emit JSON on stdout/stderr with non-zero exit code).
- `-h`, `--help`: Show help text.
- `-V`, `--version`: Print client version.

## Environment Variables (Secret Input)

| Variable | Used By |
|---|---|
| `RUSTDESK_PASSWORD` | `login` |
| `RUSTDESK_OLD_PASSWORD` | `password` |
| `RUSTDESK_NEW_PASSWORD` | `password`, `admin users reset-password`, `admin users create` |
| `RUSTDESK_SSH_PASSWORD` | `server inspect`, `server deploy`, `server register` |
| `RUSTDESK_SSH_PASSPHRASE` | `server inspect`, `server deploy`, `server register` (when `--auth key`) |
| `RUSTDESK_REGISTER_PASSWORD` | `server register` |
| `ALIYUN_ACCESS_KEY_ID` | `firewall profile save/inspect/sync/revoke` |
| `ALIYUN_ACCESS_KEY_SECRET` | `firewall profile save/inspect/sync/revoke` |
| `ALIYUN_SECURITY_TOKEN` | `firewall` (optional STS temporary credentials) |
| `ALIYUN_REGION_ID` | `firewall` (e.g. `cn-hangzhou`) |
| `ALIYUN_SECURITY_GROUP_ID` | `firewall` (optional; auto-resolved by `--target-ip` or `--instance-id`) |
| `ALIYUN_SOURCE_CIDR` | `firewall` (default `0.0.0.0/0`) |

## Exit Codes

- `0`: Success
- `1`: Runtime, API, network, transfer, or SSH error
- `2`: Usage / argument parsing error
- `3`: Not logged in or HTTP `401`
- `4`: Forbidden / HTTP `403` (admin role required)
- `exec`: Returns the remote command's exit code directly (or `1`/`2`/`3` on local/connection errors).

---

## Account & Session Commands

### `status` / `whoami`
Checks the shared login state synced with the desktop client. Never returns server keys.
```bash
rustdesk-cli status --json
```
Example output:
```json
{
  "ok": true,
  "logged_in": true,
  "username": "alice",
  "is_admin": true,
  "server": "http://192.168.1.10:21114",
  "device_id": "123456789"
}
```

### `login`
Logs into the account server and silently syncs rendezvous/relay ports and internal crypto key to shared client options.
Flags:
- `--server <host|host:port|url>` (required, default port `21114` when omitted)
- `--username <name>` (required)
- `--password <pw>` (optional; prefer `--password-stdin` or `RUSTDESK_PASSWORD`)
- `--password-stdin`

Example output:
```json
{
  "ok": true,
  "username": "alice",
  "is_admin": true,
  "server": "http://192.168.1.10:21114",
  "rendezvous_server": "192.168.1.10:21116",
  "relay_server": "192.168.1.10:21117",
  "device_id": "123456789"
}
```

### `logout`
Calls `POST /api/logout` and clears shared desktop + CLI login session.

### `password`
Changes the current account password via `POST /api/user/password`.
Flags:
- `--old-password <pw>` or `--old-password-stdin` (fallback `RUSTDESK_OLD_PASSWORD`)
- `--new-password <pw>` or `--new-password-stdin` (fallback `RUSTDESK_NEW_PASSWORD`)

---

## Device Discovery & GUI Launch

### `devices`
Lists devices bound to the current account (`GET /api/account/devices`).
Flags:
- `--online`: Filter to online devices only.

Example output:
```json
{
  "ok": true,
  "devices": [
    {
      "device_id": "987654321",
      "hostname": "dev-box",
      "os": "Linux",
      "last_ip": "192.168.1.25",
      "online": true,
      "is_self": false
    }
  ]
}
```

### `unbind <target>`
Unbinds a device belonging to the current account (`DELETE /api/account/devices/:device_id`).

### `connect <target>`
Launches a detached desktop GUI window for `<target>`.
Flags:
- `--mode <desktop|file|terminal|port-forward>` (default `desktop`)
- `--relay`: Force relay server (`--relay`).

---

## Headless Remote Execution & File Operations

All headless commands establish an encrypted peer session using the shared account token (same-account unattended access, no device password required).

### `exec <target> [--cwd <dir>] [--timeout <secs>] [--relay] [--raw] -- <command...>`
Opens an ephemeral terminal session (isolated from GUI persistent terminals), executes `<command>` via POSIX shell with Base64 encoding and split nonce markers, and returns captured output + exit code.
- `--cwd <dir>`: Run inside `<dir>`.
- `--timeout <secs>`: Timeout in seconds (default `60`).
- `--relay`: Force relay transport.
- `--raw`: Preserve raw `\r\n` PTY line endings.

Example JSON output:
```json
{
  "ok": true,
  "device_id": "987654321",
  "exit_code": 0,
  "output": "Linux dev-box 6.8.0 x86_64\n"
}
```

### `ls <target> [path] [--all] [--timeout <secs>] [--relay]`
Lists a remote directory (default path: `/`). Pass `--all` to include hidden files.

### `cp <src> <dst> [--no-overwrite] [--hidden] [--timeout <secs>] [--relay]`
Transfers files/directories between local host and remote `<target>`:
- Upload: `rustdesk-cli cp ./local.txt dev-box:/tmp/local.txt --json`
- Download: `rustdesk-cli cp dev-box:/tmp/local.txt ./local.txt --json`
If destination ends with `/` (or is an existing local directory for downloads), the source basename is appended automatically.

### `mkdir <target> <path> [--timeout <secs>] [--relay]`
Creates a directory on `<target>`.

### `rm <target> <path> [--recursive] [--timeout <secs>] [--relay]`
Removes a remote file or (with `--recursive`) directory tree.

---

## SSH Remote Server Deployment & Registration (`server`)

All `server` subcommands execute over system OpenSSH without exposing or returning any server keys.

Common SSH flags:
- `--host <ip-or-domain>` (required)
- `--ssh-port <port>` (default `22`)
- `--user <ssh-user>` (default `root`)
- `--auth <password|key>` (default `password`)
- `--ssh-password <pw>` / `--ssh-password-stdin` (fallback `RUSTDESK_SSH_PASSWORD`)
- `--key-path <path>` (required when `--auth key`)
- `--passphrase <pw>` (fallback `RUSTDESK_SSH_PASSPHRASE`)

### `server inspect`
Checks remote CPU architecture (`x86_64`), `systemd`, and whether `/var/lib/rustdesk-server/managed-by-client.json` already exists. Returns basic status/ports/counts with zero keys.

### `server deploy`
Idempotently deploys bundled `hbbs`/`hbbr` binaries. Skips redeployment if already managed.
Custom port flags:
- `--api-port <port>` (default `21114`)
- `--nat-port <port>` (default `21115`)
- `--rdv-port <port>` (default `21116`)
- `--relay-port <port>` (default `21117`)
- `--ws-port <port>` (default `21118`)
- `--relay-ws-port <port>` (default `21119`)
- `--extra-api-ports <p1,p2>`
- `--extra-rdv-ports <p1,p2>`
- `--extra-relay-ports <p1,p2>`
- `--always-use-relay`

### `server register`
Directly registers an account over SSH using `hbbs admin-ctl` (JSON via stdin, never in CLI args).
Flags:
- `--account <username>` (required)
- `--role <admin|user>` (optional; first account defaults to `admin`, subsequent to `user`)
- `--account-password <pw>` / `--account-password-stdin` (fallback `RUSTDESK_REGISTER_PASSWORD`)

---

## Admin Operations (`admin`)

Requires a logged-in account with `admin` role (returns exit code `4` on HTTP `403`).

- `admin overview` — Server version, uptime, service statuses, counts, ports, relay policy.
- `admin config` — Current server config (zero keys).
- `admin ports` — Update primary/extra ports and trigger restart + client endpoint re-sync:
  - `--api-port`, `--rdv-port`, `--nat-port`, `--ws-port`, `--relay-port`, `--relay-ws-port`
  - `--extra-api-ports <csv>`, `--extra-rdv-ports <csv>`, `--extra-relay-ports <csv>`
- `admin relay` — Hot-reload relay & bandwidth policy:
  - `--always-use-relay <true|false>`
  - `--single-bw <mbps>`
  - `--total-bw <mbps>`
  - `--limit-speed <mbps>`
  - `--downgrade-threshold <ratio>`
  - `--downgrade-secs <secs>`
- `admin users list`
- `admin users create --username <name> [--role user|admin] [--password <pw>|--password-stdin]`
- `admin users update <id> [--role user|admin] [--status 0|1]`
- `admin users reset-password <id> [--new-password <pw>|--new-password-stdin]`
- `admin users delete <id>`
- `admin devices`
- `admin kick <device_id>`
- `admin restart [hbbs|hbbr|all]`
- `admin logs [--service hbbs|hbbr] [--lines <n>] [--q <filter>]` (redacted server-side)

---

## Cloud Security Group Management (`firewall`)

Decoupled provider module currently supporting Alibaba Cloud ECS (`aliyun`) via native OpenAPI V3 (`ACS3-HMAC-SHA256`). Only rules whose description starts with `wgq-rustdesk-managed` are pruned or revoked.

- `firewall providers` — List supported cloud providers and required RAM actions.
- `firewall profile show [--provider aliyun]` — Print masked saved profile summary (never returns secret/token).
- `firewall profile save [--provider aliyun] [--ak <id>] [--sk <secret>|--sk-stdin] [--sts-token <tok>] [--region <id>] [--sg <id>] [--instance-id <id>] [--target-ip <ip>] [--source-cidr <cidr>]` — Save locally with `0600` permissions.
- `firewall profile clear [--provider aliyun]` — Delete saved profile.
- `firewall inspect [--use-saved] [--region <id>] [--sg <id>] [--target-ip <ip>] [--instance-id <id>] [--ak <id>] [--sk <secret>|--sk-stdin] [--sts-token <tok>] [--endpoint <url>]`
- `firewall sync [creds flags...] [--from-server] [--api-port ...] [--rdv-port ...] [--nat-port ...] [--ws-port ...] [--relay-port ...] [--relay-ws-port ...] [--extra-api-ports <csv>] [--extra-rdv-ports <csv>] [--extra-relay-ports <csv>] [--custom-tcp-ports <csv>] [--custom-udp-ports <csv>] [--prune] [--dry-run] [--save-profile]`
- `firewall revoke [creds flags...] [port flags...] [--dry-run]`

---

## Skill Management (`skill`)

- `skill show [--doc skill|reference]` — Print embedded `SKILL.md` or `references/cli-reference.md`.
- `skill status` — Show CLI alias status, shared login summary, bundled skill dir, and installed status for `antigravity`, `claude`, `codex`, and `openclaw`.
- `skill install [--target antigravity|claude|codex|openclaw|all] [--dir <custom_dir>] [--force]`
- `skill uninstall [--target antigravity|claude|codex|openclaw|all] [--dir <custom_dir>]`
