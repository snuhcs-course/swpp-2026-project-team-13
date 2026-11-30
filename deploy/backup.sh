#!/bin/sh
# Back up the database and answer files of the running server stack.
# Usage: deploy/backup.sh [output directory, default /srv/team/backups]
# The team server is not backed up and is deleted after the semester: copy the files off the server.
set -eu
cd "$(dirname "$0")/.."
out="${1:-/srv/team/backups}"
stamp="$(date -u +%Y%m%dT%H%M%SZ)"
mkdir -p "$out"
compose() {
    docker compose --env-file backend/.env -f compose.yaml -f compose.prod.yaml "$@"
}

# Write to .partial first so a failed run never leaves a file that looks complete.
compose exec -T db sh -c 'pg_dump -U "$POSTGRES_USER" -d "$POSTGRES_DB" -Fc' > "$out/db-$stamp.dump.partial"
mv "$out/db-$stamp.dump.partial" "$out/db-$stamp.dump"
compose exec -T api tar czf - -C /app/media . > "$out/answers-$stamp.tgz.partial"
mv "$out/answers-$stamp.tgz.partial" "$out/answers-$stamp.tgz"

ls -lh "$out/db-$stamp.dump" "$out/answers-$stamp.tgz"
