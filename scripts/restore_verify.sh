#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
if [[ -n "${1:-}" ]]; then
    BACKUP_DIR=$1
else
    BACKUP_DIR=$(find "$ROOT_DIR/offhost_backups" -mindepth 1 -maxdepth 1 -type d | sort | tail -1)
fi
[[ -n "${BACKUP_DIR:-}" && -d "$BACKUP_DIR" ]] || { echo "No backup directory found" >&2; exit 1; }
cd "$BACKUP_DIR"
sha256sum -c SHA256SUMS

key=$(cat N8N_ENCRYPTION_KEY.custody)
export N8N_ENCRYPTION_KEY="$key"

cd "$ROOT_DIR"
echo "Starting isolated restore verification stack (outbound network disabled)"
docker compose -f stack/compose.restore.yml up -d pgvector n8n-mock

for attempt in $(seq 1 30); do
    if docker exec genx-restore-pgvector pg_isready -U genx -d genx_vectors >/dev/null 2>&1; then break; fi
    sleep 2
done
docker exec genx-restore-pgvector pg_isready -U genx -d genx_vectors

docker exec genx-restore-pgvector pg_restore --list /tmp/pgvector.custom >/dev/null 2>&1 || {
    docker cp "$BACKUP_DIR/pgvector.custom" genx-restore-pgvector:/tmp/pgvector.custom
}
echo "pg_restore contents:" 
docker exec genx-restore-pgvector pg_restore --list /tmp/pgvector.custom

docker exec -i genx-restore-pgvector psql -U genx -d genx_vectors < "$BACKUP_DIR/globals.sql" >/dev/null
docker exec -i genx-restore-pgvector pg_restore -U genx -d genx_vectors --clean --if-exists /tmp/pgvector.custom

echo "Post-restore PostgreSQL verification:"
docker exec genx-restore-pgvector psql -U genx -d genx_vectors -v ON_ERROR_STOP=1 -c 'SELECT extname FROM pg_extension WHERE extname = '\''vector'\'';' -c 'SELECT id, message FROM genx_restore_check ORDER BY id;'

docker exec -i genx-restore-n8n sh -c 'tar -xzf - -C /home/node/.n8n' < "$BACKUP_DIR/n8n-home.tar.gz"
docker restart genx-restore-n8n >/dev/null

for attempt in $(seq 1 20); do
    if health=$(docker exec genx-restore-n8n python3 -c "import urllib.request; print(urllib.request.urlopen('http://127.0.0.1:5678/health').read().decode())" 2>/dev/null); then
        break
    fi
    sleep 1
done
printf 'n8n /health: %s\n' "${health:-no-response}"
printf '%s' "$health" | grep -F '"credentials_decrypted":true' >/dev/null

unset N8N_ENCRYPTION_KEY
key=''
echo "Restore verification completed from $BACKUP_DIR"
