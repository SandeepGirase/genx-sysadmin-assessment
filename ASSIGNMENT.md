# GenX Practical Assessment — Technical Administrator (Tier-3 Infrastructure & Operations)

- **Role:** Technical Administrator (Linux, Docker, Identity, Ingress & Operations)
- **Target Effort:** ~6–8 hours of focused engineering work (isolated local environment; zero paid accounts or live company credentials required)
- **Submission Format:** Private Git repository (retaining incremental commit history) or `.zip` archive containing your modified configurations/scripts, verification evidence (`evidence/`), `RCA.md`, and `DECISIONS.md`

---

## 1. Context & Environment Overview
GenX operates a consolidated single-server Linux/Docker production stack behind Cloudflare Tunnel and Authentik SSO. Because central identity (`Authentik`), internal collaboration tools (`Plane`, `Seafile`, `Collabora`), workflow automation (`n8n`), vector databases (`pgvector`), and observability (`Grafana` / `Prometheus` / `Loki`) share one Ubuntu 24.04 host, configuration mistakes carry an immediate multi-service blast radius.

You are inheriting a local Docker Compose simulation (`genx-sysadmin-lab`) representing a stripped-down snapshot of this single-host architecture, along with an administrative shell utility (`scripts/user_manager.sh`) and a sample `hardening/sshd_config`.

---

## 2. AI Tooling & Verification Policy
You may use AI tools or official documentation as reference aids just as you would on the job. However, you are strictly accountable for every line of configuration, script logic, and evidence submitted:
- **Retain Git history:** Commit your changes incrementally as you build, test, and troubleshoot each module.
- **No fabricated outputs:** Any submission containing simulated/unexecuted `evidence/` outputs, non-working scripts, or configurations you cannot modify and debug live during the technical review will be disqualified.

---

## 3. Required Tasks (4 Modules)

### Module 1 — Docker Network Isolation, Reverse-Proxy Routing & OIDC Strict Authorization
Inspect the starter stack under `stack/` (`compose.ops.yml`, `compose.metrics.yml`, `compose.ai.yml`, `proxy/nginx.conf`, and `monitoring/`). Currently:
1. `pgvector` exposes PostgreSQL directly on `0.0.0.0:5432`, and `prometheus` is attached to the shared ingress network (`internal_ops_net`).
2. `grafana` (`http://metrics.genx.local`) allows *any* authenticated OIDC user to sign in with default `Viewer` permissions rather than restricting access strictly to members of `GenX Super Admins` mapped to the `Admin` organization role.
3. `n8n` (`http://n8n.genx.local`) requires interactive SSO login for the web UI, which currently blocks automated external HTTP `POST` callbacks to `/webhook/ingest` and `/form/intake` with `401`/`302`.

**Your objectives:**
- Remove all unapproved host port bindings (`0.0.0.0`) on backend databases and monitoring backends; keep `prometheus` and `loki` strictly on an internal-only Docker bridge network (`metrics_net` with `internal: true`), with only `grafana` bridging `metrics_net` and `internal_ops_net`.
- Enforce strict OIDC role mapping in Grafana (`GF_AUTH_GENERIC_OAUTH_ROLE_ATTRIBUTE_STRICT=true`) so only users carrying the `Grafana Admins` entitlement (bound to `GenX Super Admins`) gain access, while ordinary authenticated users are explicitly denied (not given `Viewer` fallback, and not failing with a `502` gateway error).
- Configure narrow path exceptions (`^/webhook/.*$` and `^/form/.*$`) on the `n8n` auth-proxy layer (`stack/proxy/nginx.conf`) so webhook/form callbacks pass through to `n8n-mock:5678` without bypassing interactive SSO on `/` or `/rest/*`.

---

### Module 2 — Root-Cause Incident Triage & Single-Host Resource Containment
Developers reported that an `n8n` data-ingestion workflow (`Data Injection for PG DB`) stalls after ~5 minutes and fails with a task-runner timeout, and requested that you *"increase reverse-proxy timeouts and remove container memory limits."*

**Your objectives:**
- Start and inspect the failing worker (`n8n-payload-worker`) in `stack/compose.ai.yml` and correlate container state (`docker inspect`), timestamps, and logs across the proxy, worker, and vector DB.
- Write `RCA.md` distinguishing the **primary root cause** from secondary timeout symptoms, citing exact log lines, timestamps, and `OOMKilled` / exit-code evidence.
- Apply bounded container memory limits (`mem_limit` / `deploy.resources.limits`) across the Compose stacks so a runaway automation job cannot trigger a host-level OOM kill against identity (`authentik-mock`) or database containers.
- Complete and validate the Prometheus alert rule in `stack/monitoring/alerts.yml` (and add a unit test file `stack/monitoring/alerts_test.yml`) that distinguishes a genuine target down condition from a scrape failure, passing `promtool check rules` and `promtool test rules`.

---

### Module 3 — Consistent Off-Host Backup, Encryption Key Custody & Isolated Restore Drill
Currently, backups consist of ad-hoc local copies on the same filesystem, with no checksum verification or restore validation.

**Your objectives:**
- Write `scripts/backup_stack.sh` to capture an application-consistent backup into an external backup directory (`./offhost_backups/<timestamp>/`) containing:
  1. The `pgvector` PostgreSQL database (using `pg_dump` custom format `-Fc` plus cluster globals via `pg_dumpall --globals-only`, *not* a raw file copy of a live `PGDATA` directory).
  2. The `n8n` persistent data volume (`/home/node/.n8n`) and a separately recorded `N8N_ENCRYPTION_KEY` custody file (with secret values redacted from logs and manifests).
  3. A `SHA256SUMS` manifest recording backup timestamp, container image digests, dataset sizes, and SHA-256 checksums.
- Simulate a catastrophic host loss (`docker compose -f stack/compose.ai.yml down -v` *after* verifying your off-host archive directory).
- Write and execute `scripts/restore_verify.sh` to restore the backup into an **isolated verification stack** (with outbound triggers disabled), verify `sha256sum -c SHA256SUMS` and `pg_restore --list`, confirm the `vector` extension and seeded rows exist, and verify the restored `n8n` container decrypts its test credential (`GET /health` returning `{"status":"ok","credentials_decrypted":true}`) using the preserved `N8N_ENCRYPTION_KEY`.

---

### Module 4 — Linux Account Utility Bug-Fix, SSH Hardening & Tiered Governance
Review `scripts/user_manager.sh` and `hardening/sshd_config`:
1. **Fix `scripts/user_manager.sh`:**
   - The deletion pipeline currently ends with `|| true`, causing failed `userdel` executions to print `"User deleted successfully"` and exit `0`.
   - Deletion lacks a pre-removal home-directory retention archive check and fails to verify whether an authorized `admin` retains effective `sudo` privileges.
   - Account creation does not validate SSH public-key syntax (`ssh-keygen -l -f`) before writing `authorized_keys`.
   - Patch the script with `set -euo pipefail`, proper exit codes, retention archiving to `/var/backups/offboarded-users/`, public-key validation, and a `--dry-run` mode.
2. **Audit `hardening/sshd_config`:** Identify why password login is still accepted for a subset of connections despite global `PasswordAuthentication no` and `PermitRootLogin no`, and submit a patched `sshd_config` passing `sshd -t`.
3. **Operational Governance (`DECISIONS.md`):** Answer three operational questions:
   - **Q1 (Firewall & Docker):** Why does `ufw default deny incoming` fail to block ports published via Docker (`-p 5432:5432`), and how do you enforce host-level filtering without breaking container bridge networking (`DOCKER-USER`)?
   - **Q2 (Tiered Offboarding):** A developer leaves today at 17:00. Separating **Operations**, **Technical Support**, and **Tech Admin** responsibilities, list every system where access/sessions must be revoked and explain what stays active if only their central Authentik user is disabled.
   - **Q3 (Single-Server DR Sequence):** Our consolidated Hostinger server suffers unrecoverable root disk failure. In what exact order do you rebuild and restore services on a fresh Ubuntu 24.04 host, and how do you prevent locking yourself out of SSH or Authentik?

---

## 4. Constraints & Safety Rules
- **Do not** expose backend databases (`5432`), Prometheus (`9090`), or Loki (`3100`) to `0.0.0.0`.
- **Do not** use `docker system prune -a` or `docker compose down -v` as a troubleshooting step (only use `down -v` in Module 3 *after* verifying your off-host backup).
- **Never** commit real passwords, private keys, or unredacted secrets into your repository or `DECISIONS.md`.
- All scripts must run cleanly on Ubuntu 24.04 (`bash` 5.x) and include clear reproduction steps in `README.md`.

---

## 5. Required Submission Deliverables (Definition of Done)
1. **`README.md`:** Step-by-step setup, execution, and verification commands so an evaluator can reproduce every test from a clean clone.
2. **Modified Configurations & Scripts:**
   - `stack/` Compose files, reverse-proxy/OIDC configs, and Prometheus alert/test rules.
   - `scripts/backup_stack.sh`, `scripts/restore_verify.sh`, and patched `scripts/user_manager.sh`.
   - Patched `hardening/sshd_config`.
3. **`evidence/` Directory:**
   - `ports_check.txt`: Output of `docker ps` and `ss -lntp` proving zero unapproved host ports.
   - `auth_tests.txt`: `curl` / test transcripts showing: (a) `GenX Super Admins` OIDC login -> `Admin` access; (b) normal user OIDC login -> explicit `403`/denied (not `502`); (c) `POST /webhook/ingest` -> `200 OK` without interactive SSO; (d) `GET /` on `n8n` -> `302`/`401` SSO challenge.
   - `promtool_output.txt`: Output of `promtool check rules` and `promtool test rules`.
   - `backup_restore_proof.txt` + `SHA256SUMS`: Checksum verification, `pg_restore --list`, SQL query output confirming `pgvector` data, and `n8n` decrypted credential check.
   - `user_manager_test.txt`: Test run showing invalid SSH key rejection, retention archive creation, and proper non-zero exit when deletion fails.
4. **`RCA.md` & `DECISIONS.md`:** Incident root-cause analysis and answers to the three operational governance prompts.
