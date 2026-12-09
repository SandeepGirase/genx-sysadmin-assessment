#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
BACKUP_ROOT=${1:-"$ROOT_DIR/offhost_backups"}
TIMESTAMP=$(date -u +%Y%m%dT%H%M%SZ)
OUT="$BACKUP_ROOT/$TIMESTAMP"
mkdir -p "$OUT"
chmod 700 "$OUT"

for required in pgvector n8n-mock; do
    docker inspect "$required" >/dev/null 2>&1 || { echo "Required container '$required' is not running" >&2; exit 1; }
done

echo "Creating PostgreSQL custom-format dump and globals"
docker exec pgvector pg_dump -U genx -d genx_vectors -Fc > "$OUT/pgvector.custom"
docker exec pgvector pg_dumpall -U genx --globals-only > "$OUT/globals.sql"

echo "Capturing n8n persistent data"
docker exec n8n-mock sh -c 'tar -czf - -C /home/node/.n8n .' > "$OUT/n8n-home.tar.gz"

key=$(docker inspect -f '{{range .Config.Env}}{{println .}}{{end}}' n8n-mock | awk -F= '$1=="N8N_ENCRYPTION_KEY" {sub(/^[^=]*=/,""); print; exit}')
[[ -n "$key" ]] || { echo "N8N_ENCRYPTION_KEY is unavailable" >&2; exit 2; }
printf '%s\n' "$key" > "$OUT/N8N_ENCRYPTION_KEY.custody"
chmod 600 "$OUT/N8N_ENCRYPTION_KEY.custody"

{
    echo "BACKUP_TIMESTAMP=$TIMESTAMP"
    for container in pgvector n8n-mock n8n-payload-worker; do
        if docker inspect "$container" >/dev/null 2>&1; then
            digest=$(docker inspect -f '{{if .Image}}{{println .Image}}{{end}}' "$container")
            echo "IMAGE_DIGEST_${container}=$digest"
        fi
    done
    echo "DATASET_SIZE_PGVECTOR_BYTES=$(stat -c %s "$OUT/pgvector.custom")"
    echo "DATASET_SIZE_N8N_BYTES=$(stat -c %s "$OUT/n8n-home.tar.gz")"
    echo "DATASET_SIZE_GLOBALS_BYTES=$(stat -c %s "$OUT/globals.sql")"
    for file in pgvector.custom globals.sql n8n-home.tar.gz N8N_ENCRYPTION_KEY.custody; do
        sha256sum "$OUT/$file" | awk '{print $1 "  " $2}' | sed "s#$OUT/##"
    done
} > "$OUT/SHA256SUMS"

chmod 644 "$OUT/SHA256SUMS"
echo "Backup archive created at $OUT"
echo "Secret custody file permissions: 0600 (value not printed)"
