#!/bin/sh
set -eu
umask 077

backup_dir=${BACKUP_DIR:-/var/backups/tusumba/postgres}
mkdir -p "$backup_dir"

timestamp=$(date -u +%Y%m%dT%H%M%SZ)
temporary=$(mktemp "$backup_dir/.tusumba-$timestamp.XXXXXX")
trap 'rm -f "$temporary"' EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

docker compose exec -T postgres pg_dump --username=postgres --format=custom --dbname=tusumba \
    < /dev/null > "$temporary"
test -s "$temporary"
docker compose exec -T postgres pg_restore --list < "$temporary" > /dev/null

name=${temporary##*/}
archive="$backup_dir/${name#.}.dump"
mv "$temporary" "$archive"
printf 'Backup saved: %s\n' "$archive"

find "$backup_dir" -maxdepth 1 -type f -name 'tusumba-*.dump' -mtime +13 -delete
