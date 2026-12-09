# GenX Sysadmin Practical Lab

This repository contains the implementation and verification commands for the GenX technical-administrator lab.

## Prerequisites

- Ubuntu 24.04 compatible host
- Bash 5+
- Docker Engine and Docker Compose v2
- `promtool` for Prometheus rule tests
- `ssh-keygen` and OpenSSH server tools
- Add local host entries:

```text
127.0.0.1 auth.genx.local metrics.genx.local n8n.genx.local
```

## Start the lab

```bash
cd /path/to/genx-sysadmin-assessment
docker network create internal_ops_net || true
docker compose -f stack/compose.ops.yml -f stack/compose.metrics.yml -f stack/compose.ai.yml up -d
```

Verify configuration and routing:

```bash
docker compose -f stack/compose.ops.yml -f stack/compose.metrics.yml -f stack/compose.ai.yml config
docker ps --format 'table {{.Names}}\t{{.Status}}\t{{.Ports}}'
ss -lntp
```

## Module 1 — network and authorization

`pgvector` and Prometheus/Loki expose no host ports. Loki and Prometheus use only the internal `metrics_net`; Grafana bridges metrics and ingress. Grafana maps the `Grafana Admins` entitlement to the `Admin` role and maps others to `None` with strict authorization enabled.

Test the proxy:

```bash
curl -i -H 'Host: n8n.genx.local' http://127.0.0.1:8080/
curl -i -H 'Host: n8n.genx.local' -X POST http://127.0.0.1:8080/webhook/ingest -d '{}'
curl -i -H 'Host: n8n.genx.local' -X POST http://127.0.0.1:8080/form/intake -d '{}'

curl -i -H 'Host: auth.genx.local' 'http://127.0.0.1:8080/userinfo?user=admin@genxleadership.de'
curl -i -H 'Host: auth.genx.local' 'http://127.0.0.1:8080/userinfo?user=staff@genxleadership.de'
```

For Grafana OIDC, sign in as the mock admin and staff identities and verify that only the admin receives Grafana Admin organization access. Ordinary users must receive a denied login, not a Viewer fallback or gateway 502.

## Module 2 — resource containment and alerts

```bash
docker inspect n8n-payload-worker --format 'OOMKilled={{.State.OOMKilled}} ExitCode={{.State.ExitCode}}'
docker logs --timestamps n8n-payload-worker
docker logs --timestamps pgvector
docker logs --timestamps edge-proxy

cd stack/monitoring
promtool check rules alerts.yml
promtool test rules alerts_test.yml
cd ../..
```

Save command output to `evidence/` as described in the evidence section. The incident analysis is in [RCA.md](RCA.md).

## Module 3 — backup and isolated restore

Create an external/off-host archive:

```bash
./scripts/backup_stack.sh "$PWD/offhost_backups"
```

After confirming that the latest archive directory exists and contains `SHA256SUMS`, simulate the destructive step:

```bash
docker compose -f stack/compose.ai.yml down -v
```

Restore and verify in a network-isolated verification project:

```bash
./scripts/restore_verify.sh
```

The restore stack has no published host ports and uses an `internal: true` network. Pass an archive explicitly if needed:

```bash
./scripts/restore_verify.sh "$PWD/offhost_backups/20260101T000000Z"
```

The script verifies SHA-256 checksums, lists the custom PostgreSQL dump, restores it, checks the `vector` extension and seed row, restores n8n data, and checks `/health` for `credentials_decrypted=true`.

## Module 4 — Linux account utility and SSH

```bash
# Syntax-only account previews
sudo ./scripts/user_manager.sh --dry-run add alice admin
sudo ./scripts/user_manager.sh --dry-run delete alice admin

# Add only with a valid OpenSSH public key
sudo ./scripts/user_manager.sh add alice developer "ssh-ed25519 AAAA..."

# Deletion creates /var/backups/offboarded-users/<user>-<timestamp>.tar.gz first
sudo ./scripts/user_manager.sh delete alice developer

# Syntax test on Ubuntu
sudo sshd -t -f hardening/sshd_config
```

An invalid key is rejected before account creation. Deletion requires an existing account and refuses to remove the final effective administrator. A real `userdel` failure is returned as a non-zero exit code.

## Evidence collection

Capture the following files before submission:

- `evidence/ports_check.txt`: `docker ps`, `docker inspect`, and `ss -lntp`
- `evidence/auth_tests.txt`: OIDC admin/staff and n8n callback/root transcripts
- `evidence/promtool_output.txt`: both promtool commands
- `evidence/backup_restore_proof.txt` and `evidence/SHA256SUMS`: restore/checksum proof and the source archive manifest
- `evidence/user_manager_test.txt`: invalid-key, dry-run/archive, and failed-deletion exit evidence

Do not record secret values in evidence. Use redacted environment names and key fingerprints only.

Operational governance answers are in [DECISIONS.md](DECISIONS.md); SSH policy details are in [hardening/sshd_config](hardening/sshd_config).
