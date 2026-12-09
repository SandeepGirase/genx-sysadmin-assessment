# Operational Decisions

## Q1 — Firewall and Docker
`ufw default deny incoming` is not sufficient for Docker-published ports because Docker writes DNAT rules and may insert them ahead of host filter chains. Docker bypass is not a UFW bug; it is an ordering and ownership issue. Keep UFW enabled and set Docker host policies explicitly.

Recommended baseline:

```bash
sudo ufw default deny incoming
sudo ufw default allow outgoing
sudo ufw allow from <your-admin-subnet> to any port 22 proto tcp
sudo ufw enable
sudo iptables -I DOCKER-USER -i eth0 -m conntrack --ctstate ESTABLISHED,RELATED -j ACCEPT
sudo iptables -I DOCKER-USER -i eth0 -p tcp --dport 5432 -j DROP
sudo iptables -I DOCKER-USER -i eth0 -p tcp --dport 9090 -j DROP
sudo iptables -I DOCKER-USER -i eth0 -p tcp --dport 3100 -j DROP
```

The compose constraint should be the first line of defense: publish only Nginx on `127.0.0.1:8080` and attach Prometheus/Loki only to the internal metrics bridge. Persist host rules with `iptables-persistent` or a systemd/Netfilter-managed script. Test both allowed internal container traffic and denied external published-port attempts.

## Q2 — Tiered offboarding
At 17:00, revoke centrally and locally in this order:

- **Operations:** disable/deactivate the Authentik account and all active sessions/tokens; rotate shared API keys, webhook secrets, n8n credentials, deploy tokens, VPN certificates, SSH keys, cloud-console sessions, database/application sessions, and CI/CD credentials owned or usable by the developer. Remove tunnel and reverse-proxy access and Cloudflare access sessions.
- **Technical Support:** close support portal/ticketing sessions, revoke Plane/Seafile/Collabora sessions and app passwords, remove group memberships, rotate personal/impersonation credentials, disable email forwarding and mailbox delegates, and revoke monitored helpdesk/API tokens.
- **Tech Admin:** remove Linux `sudo`, `admin`, and `developer` memberships; revoke SSH authorized keys and password/Kerberos credentials; terminate SSH processes and revoke user-specific sudo credentials; remove Git, registry, Docker, and Hostinger/hosting sessions. Archive `/home/<user>` according to retention policy before account deletion. Rotate infrastructure secrets the person knew or could retrieve, including database passwords and n8n encryption key if custody was shared.

Central Authentik disablement revokes OIDC login and newly issued sessions through the identity provider, but it does not automatically terminate existing SSH sessions, Linux accounts, application local/API keys, personal access tokens, database passwords, CI runners, deployed webhook credentials, or preexisting container/n8n credentials. Separate local accounts must be disabled and each system's sessions audited.

## Q3 — Single-server DR sequence
1. Provision a fresh Ubuntu 24.04 host on Hostinger and attach encrypted backup storage. Prefer a non-root emergency administrator plus serial/cloud-console access.
2. Update/patch Ubuntu and configure the firewall, SSH hardening, DNS/host entries, Docker Engine, Compose v2, time synchronization, and the `DOCKER-USER` policy before opening inbound ports.
3. Verify two or more admin SSH keys and test an emergency console session. Keep `PermitRootLogin no`, password auth disabled, and no account lockout during validation. Add the restored Authentik emergency break-glass account only after it is protected with MFA.
4. Restore Docker volumes and host configuration from the external archive. Restore TLS certificates and Cloudflare Tunnel credentials through a secrets process; never copy private keys into Git.
5. Restore PostgreSQL with `pg_restore`, then verify checksums, extensions, data rows, and database consistency. Restore the n8n volume and encryption key only in an isolated restore network.
6. Start identity and ingress first: Authentik, DNS/Tunnel, reverse proxy, and Grafana/SSO dependencies. Verify break-glass access before opening public traffic.
7. Start Pgvector, n8n, metrics, and Loki with internal network/port constraints. Restore secrets from the custody process, not from logs or the Compose file.
8. Run the `restore_verify.sh` health and data checks, Grafana role checks, n8n callback checks, backup checksum checks, and firewall scans.
9. Re-enable Cloudflare public routes and automated callbacks only after `/`, `/rest/*`, and interactive SSO remain protected. Monitor logs and backups for at least one successful new backup cycle.
